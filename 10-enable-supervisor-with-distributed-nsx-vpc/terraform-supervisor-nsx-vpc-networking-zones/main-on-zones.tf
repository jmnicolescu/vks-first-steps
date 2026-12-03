#---------------+-----------------------------------------------------------------------------------+
# Script Name   | main-on-zones.tf                                                                  |
# Updated       | 2026-11-24                                                                        |
# Version       | 1.4                                                                               |
# VCF Version   | 9.1.1                                                                             |
# Description   | Create a zone and enable the distributed NSX VPC Supervisor on it.                |
#---------------+-----------------------------------------------------------------------------------+

#---------------+-----------------------------------------------------------------------------------+
# Requirement   | Details                                                                           |
#---------------+-----------------------------------------------------------------------------------+
# Runtime       | Terraform >= 1.11, < 2.0; macOS, Linux or Windows; Python 3 on PATH.              |
# Provider      | vmware/vsphere 2.17.2; magodo/restful 0.25.2.                                     |
# Access        | vCenter HTTPS 443; System.Read and Supervisor enablement permissions.             |
# Inputs        | terraform.tfvars; write access for providers, plans, state and payloads.          |
# Prerequisites | Existing cluster, management network and storage policy.                          |
# Networking    | Existing NSX project and distributed VPC profile from the dedicated TGW workflow. |
# Scope         | Create zone and Supervisor; delete both on destroy; no readiness polling.         |
#---------------+-----------------------------------------------------------------------------------+

# Supervisor enablement on distributed NSX VPC networking
#+----------------+-------------------------------------------------+------------------------------------------------------------+
#| Placement      | main-on-zones.tf                                | main-on-cluster.tf                                         |
#+----------------+-------------------------------------------------+------------------------------------------------------------+
#| Target         | Create zone_name with zone_description.         | Use the existing cluster_name.                             |
#| Cluster lookup | Associate the cluster with the new zone.        | Use the cluster ID in the request URL.                     |
#| POST path      | /api/vcenter/namespace-management/supervisors   | /api/vcenter/namespace-management/supervisors/{cluster_id} |
#| Action         | enable_on_zones                                 | enable_on_compute_cluster                                  |
#| Request body   | Include the zone ID in the zones list.          | Omit the zones list.                                       |
#| Outputs        | Supervisor ID, payload directory, zone ID.      | Supervisor ID and payload directory.                       |
#| Destroy        | Delete Supervisor, detach cluster, delete zone. | Delete Supervisor. Terraform owns no zone.                 |
#+----------------+-------------------------------------------------+------------------------------------------------------------+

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
  name = var.management_network_name
  filter {
    network_type = "DistributedVirtualPortgroup"
  }
  datacenter_id = data.vsphere_datacenter.management.id
}

# Resolve the storage policy by name.
data "vsphere_storage_policy" "supervisor" {
  name = var.storage_policy_name
}

# Create the Supervisor zone and associate it with the discovered compute cluster.
resource "vsphere_zone" "supervisor" {
  name        = var.zone_name
  description = var.zone_description
  cluster_ids = [data.vsphere_compute_cluster.management.id]
}

# Open a temporary vCenter session and revoke it when Terraform closes the scope.
ephemeral "restful_resource" "session" {
  provider = restful.login
  path     = "/session"
  method   = "POST"
  open_header = {
    Authorization = "Basic ${base64encode("${var.vc_user}:${var.vc_pass}")}"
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
        if project.name == var.project_name
      ]) == 1
      error_message = "Expected exactly one NSX project matching project_name."
    }
  }
}

# Select the project and its profiles without assuming that names are API IDs.
locals {
  nsx_project = one([
    for project in data.restful_resource.nsx_projects.output.projects : project
    if project.name == var.project_name
  ])
  vpc_profiles = [
    for profile in local.nsx_project.vpc_connectivity_profiles : profile
    if profile.name == var.profile_name
  ]
  nsx_project_path = local.nsx_project.nsx_path
  vpc_profile_path = try(one(local.vpc_profiles).nsx_path, null)

  # Preserve the enable_on_zones payload using discovered infrastructure paths.
  supervisor_payload = {
    zones = [vsphere_zone.supervisor.id]
    name  = var.supervisor_name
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
          gateway_address = var.management_gateway_cidr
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
            ranges   = [{ address = cidrhost(var.service_cidr, 0), count = pow(2, 32 - tonumber(split("/", var.service_cidr)[1])) }]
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
  input = local.supervisor_payload
}

# Resolve the UTC capture date once during planning using native Terraform functions.
locals {
  capture_timestamp = plantimestamp()
  output_date       = formatdate("YYYY-MM-DD", local.capture_timestamp)
  output_directory  = "${abspath(path.module)}/output-${local.output_date}/terraform-enable-supervisor"
}

# Save the exact enablement body before the Supervisor POST can run.
resource "terraform_data" "capture_supervisor" {
  triggers_replace = [local.capture_timestamp]
  input = {
    data      = jsonencode(local.supervisor_payload)
    directory = local.output_directory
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

  path            = "/vcenter/namespace-management/supervisors"
  method          = "POST"
  operation_query = { action = ["enable_on_zones"] }
  body            = local.supervisor_payload
  id_builder      = "$(body)"

  # Delete the Supervisor before Terraform removes its managed zone.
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
      error_message = "Expected exactly one VPC connectivity profile matching profile_name in the selected NSX project."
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

output "zone_id" {
  value = vsphere_zone.supervisor.id
}
