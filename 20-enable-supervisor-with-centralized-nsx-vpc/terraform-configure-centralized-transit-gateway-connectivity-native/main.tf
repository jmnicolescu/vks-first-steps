#-------------+-----------------------------------------------------------------------------+
# Script Name | main.tf                                                                     |
# Updated     | 2026-11-21                                                                  |
# Version     | 1.17                                                                        |
# VCF Version | 9.1.1                                                                       |
# Description | Manage centralized connectivity exclusively with native provider resources. |
#-------------+-----------------------------------------------------------------------------+

#-------------+-----------------------------------------------------------------------------+
# Requirement | Details                                                                     |
#-------------+-----------------------------------------------------------------------------+
# Runtime     | Terraform >= 1.7, < 2.0; only vmware/nsxt and vmware/vsphere.               |
# Providers   | nsxt 3.12.1; vsphere 2.17.1.                                                |
# State       | Separate terraform-native.tfstate; old REST state is not migrated.          |
# Gateway     | Create and own a dedicated centralized transit gateway.                     |
# Discovery   | Exact display names; IDs and paths come from native data sources.           |
# Limits      | TGW_STATIC, Edge NTP/search domains and explicit SNAT block are unmanaged.  |
#-------------+-----------------------------------------------------------------------------+

# Resolve existing placement resources with native vSphere data sources.
# Look up the existing management datacenter.
data "vsphere_datacenter" "management" { name = var.placement.datacenter }
# Look up the existing compute cluster that will host the Edge VMs.
data "vsphere_compute_cluster" "management" {
  name          = var.placement.cluster
  datacenter_id = data.vsphere_datacenter.management.id
}
# Look up the existing datastore for the Edge VMs.
data "vsphere_datastore" "management" {
  name          = var.placement.datastore
  datacenter_id = data.vsphere_datacenter.management.id
}
# Look up the existing distributed switch for the Edge uplink port groups.
data "vsphere_distributed_virtual_switch" "management" {
  name          = var.placement.vds
  datacenter_id = data.vsphere_datacenter.management.id
}
# Look up the existing management network for the Edge VMs.
data "vsphere_network" "management" {
  name          = var.placement.management_network
  datacenter_id = data.vsphere_datacenter.management.id
}

# Reject prefix-only compute-manager matches and confirm the registered vCenter.
# Look up the NSX compute manager and verify its name and registered vCenter.
data "nsxt_compute_manager" "vcenter" {
  display_name = var.discovery.compute_manager_name
  lifecycle {
    postcondition {
      condition     = self.display_name == var.discovery.compute_manager_name && lower(self.server) == lower(var.vcenter.server)
      error_message = "The compute-manager name and server must match the configured vCenter."
    }
  }
}
# Look up the NSX project by its exact display name.
data "nsxt_policy_project" "project" {
  display_name = var.discovery.project_name
  lifecycle {
    postcondition {
      condition     = self.display_name == var.discovery.project_name
      error_message = "Require an exact project_name match."
    }
  }
}
# Look up the existing TEP IP pool by its exact display name.
data "nsxt_policy_ip_pool" "tep" {
  display_name = var.discovery.tep_pool_name
  lifecycle {
    postcondition {
      condition     = self.display_name == var.discovery.tep_pool_name
      error_message = "Require an exact tep_pool_name match."
    }
  }
}
# Look up the named transport zone and verify that it supports overlay networking.
data "nsxt_policy_transport_zone" "overlay" {
  display_name = var.discovery.overlay_zone_name
  lifecycle {
    postcondition {
      condition     = self.display_name == var.discovery.overlay_zone_name && startswith(self.transport_type, "OVERLAY_")
      error_message = "Require the exact named overlay transport zone."
    }
  }
}
# Look up the named transport zone and verify that it supports VLAN networking.
data "nsxt_policy_transport_zone" "vlan" {
  display_name = var.discovery.vlan_zone_name
  lifecycle {
    postcondition {
      condition     = self.display_name == var.discovery.vlan_zone_name && self.transport_type == "VLAN_BACKED"
      error_message = "Require the exact named vlan transport zone."
    }
  }
}

# Derive the enforcement point from the discovered transport-zone relationship.
locals {
  site_path        = regex("^(.*)/enforcement-points/[^/]+/transport-zones/[^/]+$", data.nsxt_policy_transport_zone.overlay.path)[0]
  enforcement_path = regex("^(.*)/transport-zones/[^/]+$", data.nsxt_policy_transport_zone.overlay.path)[0]
  enforcement_id   = reverse(split("/", local.enforcement_path))[0]
}

# Release legacy shared-gateway ownership without deleting the Default Transit Gateway.
removed {
  from = nsxt_policy_transit_gateway.existing
  lifecycle { destroy = false }
}

# Create the external and private IP blocks for VPC connectivity.
resource "nsxt_policy_ip_block" "vpc" {
  for_each     = var.ip_blocks
  nsx_id       = each.value.name
  display_name = each.value.name
  cidrs        = [each.value.cidr]
  visibility   = each.value.visibility
}

# Create Edge uplink port groups with the configured VLANs and uplink failover order.
resource "vsphere_distributed_port_group" "edge" {
  for_each                        = var.uplink_port_groups
  name                            = each.value.name
  distributed_virtual_switch_uuid = data.vsphere_distributed_virtual_switch.management.id
  type                            = "earlyBinding"
  number_of_ports                 = var.network.port_count
  auto_expand                     = true
  teaming_policy                  = "failover_explicit"
  active_uplinks                  = [each.value.active]
  standby_uplinks                 = [each.value.standby]
  notify_switches                 = true
  failback                        = true
  vlan_range {
    min_vlan = var.network.tep_vlan
    max_vlan = var.network.tep_vlan
  }
  vlan_range {
    min_vlan = var.network.external_vlan
    max_vlan = var.network.external_vlan
  }
}

# Create the Edge uplink profile with the configured TEP VLAN, MTU and teaming policy.
resource "nsxt_policy_uplink_host_switch_profile" "edge" {
  nsx_id         = "${var.names.edge_cluster}-uplinks"
  display_name   = "${var.names.edge_cluster}-uplinks"
  mtu            = var.network.mtu
  transport_vlan = var.network.tep_vlan
  teaming {
    policy = "LOADBALANCE_SRCID"
    active {
      uplink_name = "uplink-1"
      uplink_type = "PNIC"
    }
    active {
      uplink_name = "uplink-2"
      uplink_type = "PNIC"
    }
  }
}

# Native Policy Edge deployment; NTP and search domains are not exposed by this provider.
# Deploy each Edge transport node with its management, TEP and uplink settings.
resource "nsxt_policy_edge_transport_node" "edge" {
  for_each          = var.edges
  nsx_id            = each.key
  display_name      = each.key
  hostname          = each.value.fqdn
  form_factor       = var.names.edge_size
  site_path         = local.site_path
  enforcement_point = local.enforcement_id
  vm_deployment_config {
    compute_manager_id = data.nsxt_compute_manager.vcenter.id
    compute_id         = data.vsphere_compute_cluster.management.id
    storage_id         = data.vsphere_datastore.management.id
  }
  appliance_config { dns_servers = var.network.dns_servers }
  credentials {
    cli_username   = "admin"
    cli_password   = var.edge_password
    root_password  = var.edge_password
    audit_username = "audit"
    audit_password = var.edge_password
  }
  management_interface {
    network_id = data.vsphere_network.management.id
    ip_assignment {
      static_ipv4 {
        default_gateway = var.network.management_gateway
        management_port_subnet {
          ip_addresses  = [each.value.management_ip]
          prefix_length = var.network.management_prefix
        }
      }
    }
  }
  switch {
    switch_name                     = var.names.switch
    overlay_transport_zone_path     = data.nsxt_policy_transport_zone.overlay.path
    vlan_transport_zone_paths       = [data.nsxt_policy_transport_zone.vlan.path]
    uplink_host_switch_profile_path = nsxt_policy_uplink_host_switch_profile.edge.path
    pnic {
      device_name         = "fp-eth0"
      uplink_name         = "uplink-1"
      datapath_network_id = vsphere_distributed_port_group.edge["uplink1"].id
    }
    pnic {
      device_name         = "fp-eth1"
      uplink_name         = "uplink-2"
      datapath_network_id = vsphere_distributed_port_group.edge["uplink2"].id
    }
    tunnel_endpoint {
      vlan = var.network.tep_vlan
      ip_assignment { static_ipv4_pool = data.nsxt_policy_ip_pool.tep.path }
    }
  }
  lifecycle {
    precondition {
      condition     = startswith(data.nsxt_policy_transport_zone.vlan.path, "${local.enforcement_path}/transport-zones/")
      error_message = "Overlay and VLAN zones must use the same enforcement point."
    }
  }
}

# Wait for each Edge transport node to realize before creating the Edge cluster.
data "nsxt_policy_edge_transport_node_realization" "edge" {
  for_each = var.edges
  path     = nsxt_policy_edge_transport_node.edge[each.key].path
  timeout  = var.realization_timeout
}

# Look up the named Edge HA profile and verify its enforcement point.
data "nsxt_policy_edge_high_availability_profile" "edge" {
  display_name = var.discovery.edge_ha_profile_name
  site_path    = local.site_path
  lifecycle {
    postcondition {
      condition     = self.display_name == var.discovery.edge_ha_profile_name && startswith(self.path, "${local.enforcement_path}/edge-cluster-high-availability-profiles/")
      error_message = "Require the exact HA profile in the discovered enforcement point."
    }
  }
}

# Create the Edge cluster from the realized nodes and selected HA profile.
resource "nsxt_policy_edge_cluster" "edge" {
  edge_cluster_profile_path = data.nsxt_policy_edge_high_availability_profile.edge.path
  nsx_id                    = var.names.edge_cluster
  display_name              = var.names.edge_cluster
  site_path                 = local.site_path
  enforcement_point         = local.enforcement_id
  dynamic "policy_edge_node" {
    for_each = var.edges
    content {
      id                       = policy_edge_node.value.member_id
      edge_transport_node_path = nsxt_policy_edge_transport_node.edge[policy_edge_node.key].path
    }
  }
  depends_on = [data.nsxt_policy_edge_transport_node_realization.edge]
}

# Create the Tier-0 gateway on the Edge cluster with the configured HA mode.
resource "nsxt_policy_tier0_gateway" "tier0" {
  nsx_id            = var.names.tier0
  display_name      = var.names.tier0
  ha_mode           = var.routing.ha_mode
  edge_cluster_path = nsxt_policy_edge_cluster.edge.path
  # TGW_STATIC is rejected by provider 3.12.1; redistribution is not managed here.
  lifecycle { ignore_changes = [redistribution_config] }
}

# Enable Tier-0 BGP with the configured local autonomous system number.
resource "nsxt_policy_bgp_config" "bgp" {
  gateway_path = nsxt_policy_tier0_gateway.tier0.path
  enabled      = true
  local_as_num = var.routing.local_asn
  ecmp         = false
}

# Create the external VLAN segment connecting Tier-0 uplinks to the upstream router.
resource "nsxt_policy_vlan_segment" "external" {
  nsx_id              = var.names.segment
  display_name        = var.names.segment
  transport_zone_path = data.nsxt_policy_transport_zone.vlan.path
  vlan_ids            = [tostring(var.network.external_vlan)]
}

# Create one Tier-0 external uplink interface on each Edge node.
resource "nsxt_policy_tier0_gateway_interface" "edge" {
  for_each       = var.edges
  nsx_id         = each.value.interface_id
  display_name   = each.value.interface_id
  type           = "EXTERNAL"
  gateway_path   = nsxt_policy_tier0_gateway.tier0.path
  segment_path   = nsxt_policy_vlan_segment.external.path
  edge_node_path = "${nsxt_policy_edge_cluster.edge.path}/edge-nodes/${each.value.member_id}"
  subnets        = ["${each.value.uplink_ip}/${var.network.uplink_prefix}"]
  mtu            = var.network.mtu
}

# Wait for both external router ports to realize before configuring the BGP neighbor.
data "nsxt_policy_realization_info" "edge_uplink" {
  for_each    = var.edges
  path        = nsxt_policy_tier0_gateway_interface.edge[each.key].path
  entity_type = "RealizedLogicalRouterPort"
  timeout     = var.realization_timeout
  depends_on  = [nsxt_policy_tier0_gateway_interface.edge]

  lifecycle {
    postcondition {
      condition     = self.state == "REALIZED"
      error_message = "NSX router port ${each.value.interface_id} did not realize successfully."
    }
  }
}

# Configure the upstream BGP peer using the uplink IPs as source addresses.
resource "nsxt_policy_bgp_neighbor" "upstream" {
  nsx_id           = var.routing.neighbor_id
  display_name     = var.routing.neighbor_id
  bgp_path         = nsxt_policy_bgp_config.bgp.path
  neighbor_address = var.routing.peer_ip
  remote_as_num    = var.routing.peer_asn
  source_addresses = flatten([for interface in nsxt_policy_tier0_gateway_interface.edge : interface.ip_addresses])
  password         = var.bgp_password == null || var.bgp_password == "" ? var.local_password : var.bgp_password
  bfd_config { enabled = var.routing.bfd }
  route_filtering {
    address_family = "IPV4"
    enabled        = true
  }
  depends_on = [data.nsxt_policy_realization_info.edge_uplink]
}

# Create the Tier-0 gateway connection and allow advertisement of the external IP block.
resource "nsxt_policy_gateway_connection" "external" {
  nsx_id       = var.names.tier0
  display_name = var.names.tier0
  tier0_path   = nsxt_policy_tier0_gateway.tier0.path
  advertise_outbound_networks {
    allow_external_blocks = [nsxt_policy_ip_block.vpc["external"].path]
    allow_private         = false
  }
  depends_on = [nsxt_policy_bgp_neighbor.upstream]
}

# Own the gateway and its centralized services for this deployment.
# Create the dedicated transit gateway with its Edge cluster and centralized HA settings.
resource "nsxt_policy_transit_gateway" "centralized" {
  nsx_id       = var.names.transit_gateway_id
  display_name = var.names.transit_gateway
  context { project_id = data.nsxt_policy_project.project.id }
  centralized_config {
    edge_cluster_paths = [nsxt_policy_edge_cluster.edge.path]
    ha_mode            = var.routing.transit_gateway_ha_mode
  }
}

# Attach the transit gateway to the Tier-0 gateway connection.
resource "nsxt_policy_transit_gateway_attachment" "external" {
  nsx_id          = var.names.tier0
  display_name    = var.names.tier0
  parent_path     = nsxt_policy_transit_gateway.centralized.path
  connection_path = nsxt_policy_gateway_connection.external.path
}

# Own a named profile; leave the shared system default profile outside this state.
# Configure the VPC profile with the transit gateway, IP blocks and outbound NAT setting.
resource "nsxt_vpc_connectivity_profile" "centralized" {
  nsx_id       = var.names.profile
  display_name = var.names.profile
  context { project_id = data.nsxt_policy_project.project.id }
  transit_gateway_path  = nsxt_policy_transit_gateway.centralized.path
  external_ip_blocks    = [nsxt_policy_ip_block.vpc["external"].path]
  private_tgw_ip_blocks = [nsxt_policy_ip_block.vpc["private"].path]
  service_gateway {
    enable             = true
    edge_cluster_paths = [nsxt_policy_edge_cluster.edge.path]
    nat_config { enable_default_snat = var.default_outbound_nat_enabled }
  }
  # The provider exposes enable_default_snat but not auto_snat_ip_block.
  depends_on = [nsxt_policy_transit_gateway_attachment.external]
}
