#-------------+----------------------------------------------------------------------------+
# Script Name | outputs.tf                                                                 |
# Updated     | 2026-11-09                                                                 |
# Version     | 1.8                                                                        |
# VCF Version | 9.1.1                                                                      |
# Description | Expose native resource references without credentials.                     |
#-------------+----------------------------------------------------------------------------+

#-------------+----------------------------------------------------------------------------+
# Requirement | Details                                                                    |
#-------------+----------------------------------------------------------------------------+
# Runtime     | Terraform >= 1.7, < 2.0; only vmware/nsxt and vmware/vsphere.              |
# Providers   | nsxt 3.12.1; vsphere 2.17.1.                                               |
# State       | Separate terraform-native.tfstate; old REST state is not migrated.         |
# Gateway     | Create and own a dedicated centralized transit gateway.                    |
# Discovery   | Exact display names; IDs and paths come from native data sources.          |
# Limits      | TGW_STATIC, Edge NTP/search domains and explicit SNAT block are unmanaged. |
#-------------+----------------------------------------------------------------------------+

output "edge_uplink_network_ids" {
  value = { for key, pg in vsphere_distributed_port_group.edge : key => pg.id }
}
output "edge_cluster_path" { value = nsxt_policy_edge_cluster.edge.path }
output "tier0_path" { value = nsxt_policy_tier0_gateway.tier0.path }
output "transit_gateway_path" { value = nsxt_policy_transit_gateway.centralized.path }
output "connectivity_profile_path" { value = nsxt_vpc_connectivity_profile.centralized.path }
output "discovered_references" {
  value = {
    compute_manager_id = data.nsxt_compute_manager.vcenter.id
    site_path          = local.site_path
    project_path       = data.nsxt_policy_project.project.path
    enforcement_path   = local.enforcement_path
    tep_pool_path      = data.nsxt_policy_ip_pool.tep.path
    overlay_zone_path  = data.nsxt_policy_transport_zone.overlay.path
    vlan_zone_path     = data.nsxt_policy_transport_zone.vlan.path
  }
}
