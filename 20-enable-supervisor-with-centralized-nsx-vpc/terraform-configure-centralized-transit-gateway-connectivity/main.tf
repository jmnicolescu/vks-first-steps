#-------------+---------------------------------------------------------------------------+
# Script Name | main.tf                                                                   |
# Updated     | 2026-11-21                                                                |
# Version     | 1.16                                                                      |
# VCF Version | 9.1.1                                                                     |
# Description | Manage IP blocks, uplinks, Edges, BGP and centralized VPC connectivity.   |
#-------------+---------------------------------------------------------------------------+

#-------------+---------------------------------------------------------------------------+
# Requirement | Details                                                                   |
#-------------+---------------------------------------------------------------------------+
# Runtime     | Terraform >= 1.7, < 2.0; Python 3 on PATH.                                |
# Providers   | vsphere 2.17.1; nsxt 3.12.1; restapi 2.0.1; external 2.3.5.               |
# Access      | HTTPS to vCenter and NSX; network and Edge administration rights.         |
# Inputs      | terraform.tfvars; greenfield deployment; no resource imports.             |
# Foundation  | Existing cluster, datastore, VDS, management PG, host TEP pool and TZs.   |
# Local files | Private JSON under output-YYYY-MM-DD/terraform-centralized-connectivity/. |
#-------------+---------------------------------------------------------------------------+

locals {
  transit_gateway_path = "${local.project_path}/transit-gateways/${restapi_object.transit_gateway.id}"
  tier0_path           = "/infra/tier-0s/${restapi_object.tier0.id}"
  enforcement_path     = data.external.nsx.result.enforcement_path
  project_path         = data.external.nsx.result.project_path
  cluster_path         = "${local.enforcement_path}/edge-clusters/${restapi_object.edge_cluster.id}"
  locale_path          = "${local.tier0_path}/locale-services/${restapi_object.locale.id}"
  bgp_path             = "${local.locale_path}/${restapi_object.bgp.id}"
}

# Discover shared inventory; Terraform does not own these foundation resources.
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
# Deploy each Edge transport node with its management, TEP and uplink settings.
resource "restapi_object" "edge" {
  for_each          = var.edges
  path              = "${local.enforcement_path}/edge-transport-nodes"
  create_path       = "${local.enforcement_path}/edge-transport-nodes/{id}"
  object_id         = each.key
  ignore_changes_to = ["credentials"]
  data              = terraform_data.capture_edge[each.key].input.data
}
# Wait for Edge transport nodes to realize before creating the Edge cluster.
# Poll NSX for up to var.realization_timeout seconds per node.
data "nsxt_policy_edge_transport_node_realization" "edge" {
  for_each   = var.edges
  path       = "${local.enforcement_path}/edge-transport-nodes/${restapi_object.edge[each.key].id}"
  timeout    = var.realization_timeout
  depends_on = [restapi_object.edge]
}

# Resolve the named HA profile within the discovered NSX enforcement point.
data "nsxt_policy_edge_high_availability_profile" "edge" {
  display_name = var.edge_ha_profile_name
  site_path    = split("/enforcement-points/", local.enforcement_path)[0]
  lifecycle {
    postcondition {
      condition     = self.display_name == var.edge_ha_profile_name && startswith(self.path, "${local.enforcement_path}/edge-cluster-high-availability-profiles/")
      error_message = "Require the exact HA profile in the selected enforcement point."
    }
  }
}

# Create the Edge cluster from the realized Edge transport nodes.
resource "restapi_object" "edge_cluster" {
  provider    = restapi.cluster
  path        = "${local.enforcement_path}/edge-clusters"
  create_path = "${local.enforcement_path}/edge-clusters/{id}"
  object_id   = var.names.edge_cluster
  data        = terraform_data.capture_edge_cluster.input.data
  depends_on  = [data.nsxt_policy_edge_transport_node_realization.edge]
}
# Create the external VLAN segment connecting the Tier-0 uplinks to the upstream router.
resource "nsxt_policy_vlan_segment" "external" {
  nsx_id              = var.names.segment
  display_name        = var.names.segment
  transport_zone_path = data.external.nsx.result.vlan_zone_path
  vlan_ids            = [tostring(var.network.external_vlan)]
}

# Locale/BGP are separate REST objects so TGW_STATIC is not lost to provider validation.
# Keep Tier-0 child ownership with REST; the native Tier-0 resource also manages
# locale/BGP fields and would overlap with the TGW_STATIC-compatible locale object.
# Create the Tier-0 gateway with the configured high-availability mode.
resource "restapi_object" "tier0" {
  path          = "/infra/tier-0s"
  create_path   = "/infra/tier-0s/{id}"
  object_id     = var.names.tier0
  update_method = "PATCH"
  data          = terraform_data.capture_tier0.input.data
}
# Assign the Edge cluster to the Tier-0 locale service and redistribute transit gateway static routes.
resource "restapi_object" "locale" {
  path        = "${local.tier0_path}/locale-services"
  create_path = "${local.tier0_path}/locale-services/{id}"
  object_id   = var.names.locale_service
  data        = terraform_data.capture_locale.input.data
}
# Create one Tier-0 external uplink interface on each Edge node.
resource "nsxt_policy_tier0_gateway_interface" "edge" {
  for_each       = var.edges
  nsx_id         = each.value.interface_id
  display_name   = each.value.interface_id
  type           = "EXTERNAL"
  gateway_path   = local.tier0_path
  segment_path   = nsxt_policy_vlan_segment.external.path
  edge_node_path = "${local.cluster_path}/edge-nodes/${each.value.member_id}"
  subnets        = ["${each.value.uplink_ip}/${var.network.uplink_prefix}"]
  mtu            = var.network.mtu
  depends_on     = [restapi_object.locale]
}
# Wait for both uplink router ports to reach REALIZED before creating the BGP neighbor.
# Poll NSX for up to var.realization_timeout seconds per port to avoid invalid BGP source addresses.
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
# Enable Tier-0 BGP with the configured local autonomous system number.
resource "restapi_object" "bgp" {
  path        = local.locale_path
  create_path = "${local.locale_path}/bgp"
  object_id   = "bgp"
  # NSX rejects standalone BGP DELETE. Disable it; parent locale deletion removes it.
  destroy_method = "PATCH"
  destroy_data   = terraform_data.capture_bgp.input.destroy_data
  data           = terraform_data.capture_bgp.input.data
}
# Configure the upstream BGP peer using the realized uplink IPs as source addresses.
resource "nsxt_policy_bgp_neighbor" "upstream" {
  nsx_id           = var.routing.neighbor_id
  display_name     = var.routing.neighbor_id
  bgp_path         = local.bgp_path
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
  tier0_path   = local.tier0_path
  advertise_outbound_networks {
    allow_external_blocks = [nsxt_policy_ip_block.vpc["external"].path]
    allow_private         = false
  }
  depends_on = [nsxt_policy_bgp_neighbor.upstream]
}

# Own a dedicated gateway; keep the shared default gateway outside this state.
# Create the dedicated transit gateway for centralized VPC connectivity.
resource "restapi_object" "transit_gateway" {
  path          = "${local.project_path}/transit-gateways"
  create_path   = "${local.project_path}/transit-gateways/{id}"
  object_id     = var.names.transit_gateway_id
  update_method = "PATCH"
  data = jsonencode({
    resource_type = "TransitGateway"
    id            = var.names.transit_gateway_id
    display_name  = var.names.transit_gateway
  })
}

# Assign the Edge cluster and high-availability mode to the transit gateway.
resource "restapi_object" "centralized_config" {
  path          = "${local.transit_gateway_path}/centralized-configs"
  create_path   = "${local.transit_gateway_path}/centralized-configs/{id}"
  object_id     = var.names.centralized_config
  update_method = "PATCH"
  data          = terraform_data.capture_centralized_config.input.data
  # Remove the centralized child before Terraform deletes its owned parent gateway.
  # This avoids the stale TGW-to-Edge reference seen with a standalone child DELETE.
  destroy_method = "PATCH"
  destroy_path   = "/org-root"
  destroy_data   = terraform_data.capture_centralized_config.input.destroy_data
}
# Attach the transit gateway to the Tier-0 gateway connection.
resource "nsxt_policy_transit_gateway_attachment" "external" {
  nsx_id          = var.names.tier0
  display_name    = var.names.tier0
  parent_path     = local.transit_gateway_path
  connection_path = nsxt_policy_gateway_connection.external.path
  depends_on      = [restapi_object.centralized_config]
}

# Leave the shared default connectivity profile unchanged.
# Configure the VPC connectivity profile with the transit gateway, IP blocks and default SNAT.
resource "restapi_object" "centralized_profile" {
  path          = "${local.project_path}/vpc-connectivity-profiles"
  create_path   = "${local.project_path}/vpc-connectivity-profiles/{id}"
  object_id     = var.names.profile
  update_method = "PATCH"
  data          = terraform_data.capture_centralized_profile.input.data
  depends_on    = [nsxt_policy_transit_gateway_attachment.external]
}

# Discover existing NSX references and capture request evidence locally.
# Resolve existing NSX inventory references and the local payload capture directory.
data "external" "nsx" {
  program = ["python3", "${path.module}/discover-nsx.py"]
  query = merge(var.scopes, {
    server            = var.nsx.server
    username          = var.nsx.username
    password          = var.nsx_password
    insecure          = tostring(var.allow_unverified_ssl)
    vcenter           = var.vcenter.server
    tep_pool_name     = var.network.tep_pool_name
    overlay_zone_name = var.network.overlay_zone_name
    vlan_zone_name    = var.network.vlan_zone_name
  })
}

# Build and save the VPC connectivity profile payload before submission.
resource "terraform_data" "capture_centralized_profile" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input = {
    data = jsonencode({
      id                    = var.names.profile, resource_type = "VpcConnectivityProfile", display_name = var.names.profile
      transit_gateway_path  = local.transit_gateway_path
      external_ip_blocks    = [nsxt_policy_ip_block.vpc["external"].path]
      private_tgw_ip_blocks = [nsxt_policy_ip_block.vpc["private"].path]
      service_gateway = {
        enable     = true, edge_cluster_paths = [local.cluster_path]
        nat_config = { enable_default_snat = true, auto_snat_ip_block = nsxt_policy_ip_block.vpc["external"].path }
      }
    })
  }
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files = {
          "centralized_profile-data.json" = self.input.data
        }
      })
    }
  }
}

# Build and save centralized configuration payloads and capture the transit gateway payload.
resource "terraform_data" "capture_centralized_config" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input = {
    data = jsonencode({ id = var.names.centralized_config, resource_type = "CentralizedConfig", ha_mode = var.routing.ha_mode, edge_cluster_paths = [local.cluster_path] })
    destroy_data = jsonencode({
      resource_type = "OrgRoot"
      children = [{ resource_type = "ChildResourceReference", id = data.external.nsx.result.org_id, target_type = "Org", children = [
        { resource_type = "ChildResourceReference", id = data.external.nsx.result.project_id, target_type = "Project", children = [
          { resource_type = "ChildTransitGateway", id = restapi_object.transit_gateway.id, TransitGateway = {
            resource_type = "TransitGateway", id = restapi_object.transit_gateway.id
            children = [{ resource_type = "ChildCentralizedConfig", id = var.names.centralized_config, marked_for_delete = true,
              CentralizedConfig = { resource_type = "CentralizedConfig", id = var.names.centralized_config, edge_cluster_paths = [local.cluster_path], ha_mode = var.routing.ha_mode }
            }]
          } }
        ] }
      ] }]
    })
  }
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files = {
          "transit_gateway-data.json"            = restapi_object.transit_gateway.data
          "centralized_config-data.json"         = self.input.data
          "centralized_config-destroy_data.json" = self.input.destroy_data
        }
      })
    }
  }
}

# Build and save the BGP enable and disable payloads.
resource "terraform_data" "capture_bgp" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input = {
    data         = jsonencode({ resource_type = "BgpRoutingConfig", enabled = true, local_as_num = var.routing.local_asn, ecmp = false })
    destroy_data = jsonencode({ resource_type = "BgpRoutingConfig", enabled = false })
  }
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files = {
          "bgp-data.json"         = self.input.data
          "bgp-destroy_data.json" = self.input.destroy_data
        }
      })
    }
  }
}

# Build and save the Tier-0 locale service and route redistribution payload.
resource "terraform_data" "capture_locale" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input = {
    data = jsonencode({
      id                          = var.names.locale_service, resource_type = "LocaleServices", edge_cluster_path = local.cluster_path
      route_redistribution_config = { bgp_enabled = true, redistribution_rules = [{ name = var.routing.redistribution_rule, route_redistribution_types = ["TGW_STATIC"] }] }
    })
  }
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files = {
          "locale-data.json" = self.input.data
        }
      })
    }
  }
}

# Build and save the Tier-0 gateway payload before submission.
resource "terraform_data" "capture_tier0" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input = {
    data = jsonencode({ id = var.names.tier0, display_name = var.names.tier0, resource_type = "Tier0", ha_mode = var.routing.ha_mode })
  }
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files = {
          "tier0-data.json" = self.input.data
        }
      })
    }
  }
}

# Build and save the Edge cluster membership payload before submission.
resource "terraform_data" "capture_edge_cluster" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input = {
    data = jsonencode({
      resource_type        = "PolicyEdgeCluster", id = var.names.edge_cluster, display_name = var.names.edge_cluster
      edge_cluster_profile = data.nsxt_policy_edge_high_availability_profile.edge.path
      policy_edge_nodes = [for name, edge in var.edges : {
        id = edge.member_id, edge_transport_node_path = "${local.enforcement_path}/edge-transport-nodes/${restapi_object.edge[name].id}"
      }]
    })
  }
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files = {
          "edge_cluster-data.json" = self.input.data
        }
      })
    }
  }
}

# Build and save each Edge transport node deployment payload before submission.
resource "terraform_data" "capture_edge" {
  for_each         = var.edges
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input = {
    data = jsonencode({
      resource_type = "PolicyEdgeTransportNode", id = each.key, display_name = each.key
      hostname      = each.value.fqdn, node_type = "EDGE_NODE", form_factor = var.names.edge_size
      vm_deployment_config = {
        placement_type = "PolicyVsphereDeploymentConfig", vc_id = data.external.nsx.result.compute_manager_id
        compute_id     = data.vsphere_compute_cluster.management.id, storage_id = data.vsphere_datastore.management.id
      }
      appliance_config = {
        dns_servers = var.network.dns_servers, ntp_servers = var.network.ntp_servers, search_domains = var.network.search_domains
      }
      credentials = { cli_username = "admin", cli_password = var.edge_password, root_password = var.edge_password, audit_username = "audit", audit_password = var.edge_password }
      management_interface = {
        network_id = data.vsphere_network.management.id
        ip_assignment_specs = [{ ip_assignment_type = "StaticIpv4", default_gateway = [var.network.management_gateway]
          management_port_subnets = [{ ip_addresses = [each.value.management_ip], prefix_length = var.network.management_prefix }]
        }]
      }
      switch_spec = { switches = [{
        switch_name                  = var.names.switch
        overlay_transport_zone_paths = [data.external.nsx.result.overlay_zone_path], vlan_transport_zone_paths = [data.external.nsx.result.vlan_zone_path]
        profile_paths                = [{ key = "UplinkHostSwitchProfile", value = nsxt_policy_uplink_host_switch_profile.edge.path }]
        pnics = [
          { device_name = "fp-eth0", uplink_name = "uplink-1", datapath_network_id = vsphere_distributed_port_group.edge["uplink1"].id },
          { device_name = "fp-eth1", uplink_name = "uplink-2", datapath_network_id = vsphere_distributed_port_group.edge["uplink2"].id }
        ]
        tunnel_endpoints = [{ vlan = var.network.tep_vlan, ip_assignment_specs = [{ ip_assignment_type = "StaticIpv4Pool", ip_pool = data.external.nsx.result.tep_pool_path }] }]
      }] }
    })
  }
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files = {
          "edge-${each.key}-data.json" = self.input.data
        }
      })
    }
  }
}

# Encode complete provider objects so apply-time defaults do not alter a planned object shape.
# Save the IP block provider values as local JSON evidence.
resource "terraform_data" "capture_nsxt_policy_ip_block_vpc" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input            = jsonencode(nsxt_policy_ip_block.vpc)
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files     = { "nsxt_policy_ip_block-vpc-provider-values.json" = self.input }
      })
    }
  }
}

# Save the Edge uplink port group provider values as local JSON evidence.
resource "terraform_data" "capture_vsphere_distributed_port_group_edge" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input            = jsonencode(vsphere_distributed_port_group.edge)
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files     = { "vsphere_distributed_port_group-edge-provider-values.json" = self.input }
      })
    }
  }
}

# Save the Edge uplink profile provider values as local JSON evidence.
resource "terraform_data" "capture_nsxt_policy_uplink_host_switch_profile_edge" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input            = jsonencode(nsxt_policy_uplink_host_switch_profile.edge)
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files     = { "nsxt_policy_uplink_host_switch_profile-edge-provider-values.json" = self.input }
      })
    }
  }
}

# Save the external VLAN segment provider values as local JSON evidence.
resource "terraform_data" "capture_nsxt_policy_vlan_segment_external" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input            = jsonencode(nsxt_policy_vlan_segment.external)
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files     = { "nsxt_policy_vlan_segment-external-provider-values.json" = self.input }
      })
    }
  }
}

# Save supported Tier-0 uplink interface fields as local JSON evidence.
resource "terraform_data" "capture_nsxt_policy_tier0_gateway_interface_edge" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  # Export supported interface fields without deprecated provider attributes.
  input = jsonencode({
    for name, interface in nsxt_policy_tier0_gateway_interface.edge : name => {
      id             = interface.id
      path           = interface.path
      display_name   = interface.display_name
      type           = interface.type
      gateway_path   = interface.gateway_path
      segment_path   = interface.segment_path
      edge_node_path = interface.edge_node_path
      subnets        = interface.subnets
      ip_addresses   = interface.ip_addresses
      mtu            = interface.mtu
    }
  })
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files     = { "nsxt_policy_tier0_gateway_interface-edge-provider-values.json" = self.input }
      })
    }
  }
}

# Save the upstream BGP neighbor provider values as local JSON evidence.
resource "terraform_data" "capture_nsxt_policy_bgp_neighbor_upstream" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input            = jsonencode(nsxt_policy_bgp_neighbor.upstream)
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files     = { "nsxt_policy_bgp_neighbor-upstream-provider-values.json" = self.input }
      })
    }
  }
}

# Save the Tier-0 gateway connection provider values as local JSON evidence.
resource "terraform_data" "capture_nsxt_policy_gateway_connection_external" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input            = jsonencode(nsxt_policy_gateway_connection.external)
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files     = { "nsxt_policy_gateway_connection-external-provider-values.json" = self.input }
      })
    }
  }
}

# Save the transit gateway attachment provider values as local JSON evidence.
resource "terraform_data" "capture_nsxt_policy_transit_gateway_attachment_external" {
  triggers_replace = [data.external.nsx.result.capture_timestamp]
  input            = jsonencode(nsxt_policy_transit_gateway_attachment.external)
  provisioner "local-exec" {
    command = "python3 \"${path.module}/save-payloads.py\""
    environment = {
      PAYLOAD_CAPTURE = jsonencode({
        directory = data.external.nsx.result.output_directory
        files     = { "nsxt_policy_transit_gateway_attachment-external-provider-values.json" = self.input }
      })
    }
  }
}

