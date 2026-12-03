#-------------+-------------------------------------------------------------------------+
# Script Name | main.tf                                                                 |
# Updated     | 2026-11-24                                                              |
# Version     | 1.4                                                                     |
# VCF Version | 9.1.1                                                                   |
# Description | Deploy dedicated distributed transit gateway connectivity.              |
#-------------+-------------------------------------------------------------------------+

#-------------+-------------------------------------------------------------------------+
# Requirement | Details                                                                 |
#-------------+-------------------------------------------------------------------------+
# Runtime     | Terraform >= 1.7 and < 2.0 with a writable working directory.           |
# Providers   | vmware/nsxt 3.12.1, vmware/vsphere 2.17.1, Mastercard/restapi 2.0.1.    |
# Access      | HTTPS to NSX with policy write and vCenter with inventory read.         |
# Inputs      | terraform.tfvars plus nsx_pass and vc_pass.                             |
# Inventory   | NSX-prepared cluster, datastore, port group, span and HA profile.       |
#-------------+-------------------------------------------------------------------------+

#-------------------------------------------------------------------------------------------------------------------
# The Terraform connectivity profile now uses the NSX Policy REST API to set auto_snat_ip_block to the external VPC IP block.
# The native NSX provider can enable default outbound SNAT and attach the external block to the profile. 
# Its schema omits auto_snat_ip_block. Terraform uses REST to manage the complete profile, 
# including the external block used for automatic SNAT.
#-------------------------------------------------------------------------------------------------------------------


# Find the vCenter datacenter for appliance placement.
data "vsphere_datacenter" "placement" {
  name = var.datacenter_name
}

# Find the compute cluster hosting the appliances.
data "vsphere_compute_cluster" "placement" {
  name          = var.vna_vsphere_cluster_name
  datacenter_id = data.vsphere_datacenter.placement.id
}

# Find the datastore for appliance disks.
data "vsphere_datastore" "placement" {
  name          = var.vna_datastore_name
  datacenter_id = data.vsphere_datacenter.placement.id
}

# Find the management port group for the appliances.
data "vsphere_network" "management" {
  name          = var.management_network_name
  datacenter_id = data.vsphere_datacenter.placement.id
}

# Find the default overlay transport zone.
data "nsxt_policy_transport_zone" "overlay" {
  is_default     = true
  transport_type = "OVERLAY_BACKED"
}

locals {
  overlay_scope      = split("/enforcement-points/", data.nsxt_policy_transport_zone.overlay.path)
  site_path          = local.overlay_scope[0]
  enforcement_point  = split("/", local.overlay_scope[1])[0]
  management_gateway = split("/", var.management_gateway_cidr)
}

# Find the vcenter by its registered name.
data "nsxt_compute_manager" "vcenter" {
  display_name = var.vcenter
  lifecycle {
    postcondition {
      condition     = self.display_name == var.vcenter && lower(self.server) == lower(var.vcenter)
      error_message = "Expected an exact inventory match for vcenter."
    }
  }
}

# Find the span by its registered name.
data "nsxt_policy_network_span" "gateway" {
  display_name = var.span_name
  lifecycle {
    postcondition {
      condition     = self.display_name == var.span_name
      error_message = "Expected an exact inventory match for span_name."
    }
  }
}

# Find the project by its registered name.
data "nsxt_policy_project" "gateway" {
  display_name = var.project_name
  lifecycle {
    postcondition {
      condition     = self.display_name == var.project_name
      error_message = "Expected an exact inventory match for project_name."
    }
  }
}

# Find the vna ha profile by its registered name.
data "nsxt_policy_edge_high_availability_profile" "vna" {
  display_name = var.vna_ha_profile_name
  site_path    = local.site_path
  lifecycle {
    postcondition {
      condition     = self.display_name == var.vna_ha_profile_name
      error_message = "Expected an exact inventory match for vna_ha_profile_name."
    }
  }
}

# Create the distributed external VLAN connection.
resource "nsxt_policy_distributed_vlan_connection" "external" {
  display_name                = var.connection_name
  vlan_id                     = var.vlan_id
  gateway_addresses           = [var.gateway_cidr]
  subnet_extension_connection = var.subnet_extension_connection
}

# Allocate the external VPC address block.
resource "nsxt_policy_ip_block" "external" {
  nsx_id       = var.external_block_name
  display_name = var.external_block_name
  visibility   = "EXTERNAL"
  cidrs        = [var.external_block_cidr]
}

# Allocate the private VPC address block.
resource "nsxt_policy_ip_block" "private" {
  nsx_id       = var.private_block_name
  display_name = var.private_block_name
  visibility   = "PRIVATE"
  cidrs        = [var.private_block_cidr]
}

# Create the VPC services cluster with VCF-managed passwords.
resource "nsxt_policy_virtual_network_appliance_cluster" "vna" {
  display_name            = var.vna_cluster_name
  site_path               = local.site_path
  enforcement_point       = local.enforcement_point
  appliance_form_factor   = var.vna_form_factor
  service_type            = "VPC_SERVICES"
  password_managed_by_vcf = true
  advanced_configuration {
    overlay_transport_zone_path = data.nsxt_policy_transport_zone.overlay.path
    high_availability_profile   = data.nsxt_policy_edge_high_availability_profile.vna.path
  }
}

#-------------------------------------------------------------------------------------------------------------------
# Work around the vmware/nsxt 3.12.1 static IPv4 gateway readback defect.
# NSX returns default_gateway as an array, but the provider copies that array into a Terraform string field.
# Source: https://github.com/vmware/terraform-provider-nsxt/blob/v3.12.1/nsxt/resource_nsxt_policy_edge_transport_node.go#L1335-L1351
# In the failed 2026-11-24 apply, both VNA objects existed in NSX but were marked tainted after readback failed.
# The connectivity profile was never created, and the same defect blocked destroy during refresh.
# Fixing the provider's array-to-string conversion or managing the VNA nodes through REST resolves this defect.
# Changing the gateway input or adding sleeps does not resolve it. REST below preserves the API's gateway array.
# Existing VNA IDs can be imported into terraform_data.node_id before importing the corresponding REST objects.
#-------------------------------------------------------------------------------------------------------------------

# Allocate and retain each appliance's identity independently of its API representation.
resource "terraform_data" "node_id" {
  for_each = zipmap(var.vna_node_hostnames, var.vna_management_ips)
}

# Manage each appliance through the NSX Policy REST API with its corresponding management IP.
resource "restapi_object" "node" {
  for_each      = zipmap(var.vna_node_hostnames, var.vna_management_ips)
  path          = "${nsxt_policy_virtual_network_appliance_cluster.vna.path}/virtual-network-appliances"
  object_id     = terraform_data.node_id[each.key].id
  create_path   = "${nsxt_policy_virtual_network_appliance_cluster.vna.path}/virtual-network-appliances/{id}"
  create_method = "PATCH"
  update_method = "PATCH"
  lifecycle {
    replace_triggered_by = [nsxt_policy_virtual_network_appliance_cluster.vna.id]
  }
  data = jsonencode({
    resource_type = "VirtualNetworkAppliance"
    id            = terraform_data.node_id[each.key].id
    hostname      = each.key
    display_name  = split(".", each.key)[0]
    vm_deployment_config = {
      compute_manager_id          = data.nsxt_compute_manager.vcenter.id
      cluster_or_resource_pool_id = data.vsphere_compute_cluster.placement.id
      datastore_id                = data.vsphere_datastore.placement.id
      reservation_info = {
        memory_reservation = { reservation_percentage = 100 }
        cpu_reservation    = { reservation_in_shares = "HIGH_PRIORITY" }
      }
    }
    management_interface = {
      network_id = data.vsphere_network.management.id
      ip_assignment_specs = [{
        ip_assignment_type = "StaticIpv4"
        default_gateway    = [local.management_gateway[0]]
        management_port_subnets = [{
          ip_addresses  = [each.value]
          prefix_length = tonumber(local.management_gateway[1])
        }]
      }]
    }
  })
}

# Wait for each deployed appliance to realize before configuring VPC services.
data "nsxt_policy_virtual_network_appliance_realization" "node" {
  for_each = zipmap(var.vna_node_hostnames, var.vna_management_ips)
  path     = "${restapi_object.node[each.key].path}/${restapi_object.node[each.key].id}"
}

# Create the dedicated distributed transit gateway in the selected span.
resource "nsxt_policy_transit_gateway" "distributed" {
  display_name = var.transit_gateway_name
  context { project_id = data.nsxt_policy_project.gateway.id }
  span {
    cluster_based_span { span_path = data.nsxt_policy_network_span.gateway.path }
  }
}

# Attach the external connection to the dedicated gateway.
resource "nsxt_policy_transit_gateway_attachment" "external" {
  display_name    = var.connection_name
  parent_path     = nsxt_policy_transit_gateway.distributed.path
  connection_path = nsxt_policy_distributed_vlan_connection.external.path
}

#-------------------------------------------------------------------------------------------------------------------
# The Terraform connectivity profile now uses the NSX Policy REST API to set auto_snat_ip_block to the external VPC IP block.
# The native NSX provider can enable default outbound SNAT and attach the external block to the profile. 
# Its schema omits auto_snat_ip_block. Terraform uses REST to manage the complete profile, 
# including the external block used for automatic SNAT.
#-------------------------------------------------------------------------------------------------------------------

# Configure the dedicated connectivity profile and select its outbound SNAT block.
resource "restapi_object" "distributed_profile" {
  path          = "${data.nsxt_policy_project.gateway.path}/vpc-connectivity-profiles"
  object_id     = var.profile_name
  create_path   = "${data.nsxt_policy_project.gateway.path}/vpc-connectivity-profiles/{id}"
  create_method = "PATCH"
  update_method = "PATCH"
  data = jsonencode({
    resource_type         = "VpcConnectivityProfile"
    id                    = var.profile_name
    display_name          = var.profile_name
    transit_gateway_path  = nsxt_policy_transit_gateway.distributed.path
    external_ip_blocks    = [nsxt_policy_ip_block.external.path]
    private_tgw_ip_blocks = [nsxt_policy_ip_block.private.path]
    service_gateway = {
      enable             = true
      edge_cluster_paths = [nsxt_policy_virtual_network_appliance_cluster.vna.path]
      nat_config = {
        enable_default_snat = var.default_outbound_nat
        auto_snat_ip_block  = nsxt_policy_ip_block.external.path
      }
    }
  })
  depends_on = [data.nsxt_policy_virtual_network_appliance_realization.node, nsxt_policy_transit_gateway_attachment.external]
}
