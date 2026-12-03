#---------------+-----------------------------------------------------------------------------------+
# Script Name   | main.tf                                                                           |
# Updated       | 2026-11-21                                                                        |
# Version       | 1.8                                                                               |
# VCF Version   | 9.1.1                                                                             |
# Description   | Discover infrastructure, save the payload and enable the NSX VPC Supervisor.      |
#---------------+-----------------------------------------------------------------------------------+

#---------------+-----------------------------------------------------------------------------------+
# Requirement   | Details                                                                           |
#---------------+-----------------------------------------------------------------------------------+
# Runtime       | Terraform >= 1.11, < 2.0; macOS, Linux or Windows; Python 3 on PATH.              |
# Provider      | vmware/vsphere 2.17.2; magodo/restful 0.25.2; hashicorp/external 2.3.5.           |
# Access        | vCenter HTTPS 443; System.Read and Supervisor enablement permissions.             |
# Inputs        | terraform.tfvars; write access for providers, plans, state and payloads.          |
# Prerequisites | Existing cluster, management network and storage policy.                          |
# Networking    | Existing NSX project and centralized VPC profile with N/S services and IP blocks. |
# Scope         | Enable Supervisor on cluster; delete Supervisor on destroy; no readiness polling. |
#---------------+-----------------------------------------------------------------------------------+

# Enable the Supervisor directly on the discovered compute cluster.

# Resolve the configured datacenter by name.
data "vsphere_datacenter" "management" {
  name = var.datacenter_name
}

# Resolve the cluster within the selected datacenter.
data "vsphere_compute_cluster" "management" {
  name          = var.cluster_name
  datacenter_id = data.vsphere_datacenter.management.id
}

# Resolve the management network within the selected datacenter.
data "vsphere_network" "management" {
  name          = var.management_network_name
  datacenter_id = data.vsphere_datacenter.management.id
}

# Resolve the storage policy by name.
data "vsphere_storage_policy" "supervisor" {
  name = var.storage_policy_name
}

# Open a temporary vCenter session and revoke it when Terraform closes the scope.
ephemeral "restful_resource" "session" {
  provider = restful.login
  path     = "/session"
  method   = "POST"
  open_header = {
    Authorization = "Basic ${base64encode("${var.username}:${var.password}")}"
  }
  use_sensitive_output = true
  close_method         = "DELETE"
  close_path           = "/session"
  close_header = {
    "vmware-api-session-id" = "$unescape(body)"
  }
}

# Discover NSX projects and their connectivity profiles through vCenter.
data "restful_resource" "nsx_projects" {
  id = "/vcenter/namespace-management/networks/nsx/projects"

  lifecycle {
    postcondition {
      condition = length([
        for project in self.output.projects : project
        if project.name == var.nsx_project_name
      ]) == 1
      error_message = "Expected exactly one NSX project matching nsx_project_name."
    }
  }
}

# Select the project and its profiles without assuming that names are API IDs.
locals {
  nsx_project = one([
    for project in data.restful_resource.nsx_projects.output.projects : project
    if project.name == var.nsx_project_name
  ])
  vpc_profiles = [
    for profile in local.nsx_project.vpc_connectivity_profiles : profile
    if profile.name == var.vpc_profile_name
  ]
  nsx_project_path = local.nsx_project.nsx_path
  vpc_profile_path = try(one(local.vpc_profiles).nsx_path, null)

  # Build the cluster enablement payload using discovered infrastructure paths.
  supervisor_payload = {
    name = var.supervisor_name
    control_plane = {
      size_v2        = var.control_plane_size
      count          = var.control_plane_count
      storage_policy = data.vsphere_storage_policy.supervisor.id
      network = {
        backing = {
          backing         = "NETWORK_SEGMENT"
          network_segment = { networks = [data.vsphere_network.management.id] }
        }
        services = {
          dns = { servers = var.mgmt_dns_servers, search_domains = var.search_domains }
          ntp = { servers = var.mgmt_ntp_servers }
        }
        ip_management = {
          dhcp_enabled    = false
          gateway_address = var.management_gateway
          ip_assignments = [{
            assignee = "NODE"
            ranges   = [{ address = var.management_first_ip, count = var.management_ip_count }]
          }]
        }
      }
    }
    workloads = {
      network = {
        network_type = "NSX_VPC"
        nsx_vpc = {
          nsx_project              = local.nsx_project_path
          vpc_connectivity_profile = local.vpc_profile_path
          default_private_cidrs    = var.private_cidrs
        }
        services = {
          dns = { servers = var.wkld_dns_servers, search_domains = var.search_domains }
          ntp = { servers = var.wkld_ntp_servers }
        }
        ip_management = {
          dhcp_enabled = false
          ip_assignments = [{
            assignee = "SERVICE"
            ranges   = [{ address = var.service_first_ip, count = var.service_ip_count }]
          }]
        }
      }
      edge                    = { provider = "NSX_VPC" }
      kube_api_server_options = { security = { certificate_dns_names = var.api_dns_names } }
      storage = {
        ephemeral_storage_policy = data.vsphere_storage_policy.supervisor.id
        image_storage_policy     = data.vsphere_storage_policy.supervisor.id
      }
    }
  }
}

# Enablement is a one-time POST; changed configuration must replace, not re-enable.
resource "terraform_data" "configuration" {
  input = {
    cluster = data.vsphere_compute_cluster.management.id
    payload = local.supervisor_payload
  }
}

# Resolve the local-date capture directory without contacting infrastructure.
data "external" "payload_output" {
  program = ["python3", "${path.module}/discover-output.py"]
  query   = { root = abspath(path.module) }
}

# Save the exact enablement body before the Supervisor POST can run.
resource "terraform_data" "capture_supervisor" {
  triggers_replace = [data.external.payload_output.result.capture_timestamp]
  input = {
    data      = jsonencode(local.supervisor_payload)
    directory = data.external.payload_output.result.output_directory
  }

  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = self.input.directory
        files     = { "supervisor-enable.json" = self.input.data }
      })
    }
  }
}

# Completion means API acceptance, not Kubernetes readiness.
# This operation preserves the returned Supervisor ID but does not detect remote drift.
resource "restful_operation" "supervisor" {
  depends_on = [terraform_data.capture_supervisor]

  path            = "/vcenter/namespace-management/supervisors/${data.vsphere_compute_cluster.management.id}"
  method          = "POST"
  operation_query = { action = ["enable_on_compute_cluster"] }
  body            = jsondecode(terraform_data.capture_supervisor.input.data)
  id_builder      = "$(body)"

  # Delete the recorded Supervisor and wait for its removal.
  delete_method = "DELETE"
  delete_path   = "/vcenter/namespace-management/supervisors/$(body)"
  poll_delete = {
    url_locator    = "exact./vcenter/namespace-management/supervisors/$(body)/summary"
    status_locator = "code"
    status         = { success = "404", pending = ["200"] }
  }
  lifecycle {
    replace_triggered_by = [terraform_data.configuration]

    precondition {
      condition     = length(local.vpc_profiles) == 1
      error_message = "Expected exactly one VPC connectivity profile matching vpc_profile_name in the selected NSX project."
    }
    precondition {
      condition = alltrue([
        try(length(trimspace(local.nsx_project_path)) > 0, false),
        try(length(trimspace(local.vpc_profile_path)) > 0, false)
      ])
      error_message = "vCenter must return nonempty NSX paths for the project and connectivity profile."
    }
  }
}
