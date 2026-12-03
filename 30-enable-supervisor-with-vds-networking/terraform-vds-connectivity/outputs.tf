#---------------+------------------------------------------------------------------------------+
# Script Name   | outputs.tf                                                                   |
# Updated       | 2026-11-29                                                                   |
# Version       | 1.0                                                                          |
# VCF Version   | 9.1.1                                                                        |
# Description   | Display the existing VDS UUID and managed port-group IDs.                    |
#---------------+------------------------------------------------------------------------------+

output "vds_id" {
  value = data.vsphere_distributed_virtual_switch.management.id
}

output "port_group_ids" {
  value = { for name, group in vsphere_distributed_port_group.port_groups : name => group.id }
}
