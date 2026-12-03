#---------------+--------------------------------------------------------------------------------+
# Script Name   | outputs.tf                                                                     |
# Updated       | 2026-11-09                                                                     |
# Version       | 1.5                                                                            |
# VCF Version   | 9.1.1                                                                          |
# Description   | Display deployed IDs and policy paths without credentials.                     |
#---------------+--------------------------------------------------------------------------------+

output "edge_uplink_network_ids" {
  value = { for key, pg in vsphere_distributed_port_group.edge : key => pg.id }
}
output "edge_cluster_path" { value = local.cluster_path }
output "tier0_path" { value = local.tier0_path }
output "transit_gateway_path" { value = local.transit_gateway_path }
output "connectivity_profile_path" {
  value = "${local.project_path}/vpc-connectivity-profiles/${restapi_object.centralized_profile.id}"
}

output "payload_output_directory" {
  value     = data.external.nsx.result.output_directory
  sensitive = true
}
