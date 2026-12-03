#---------------+------------------------------------------------------------------------------+
# Script Name   | outputs.tf                                                                   |
# Updated       | 2026-11-29                                                                   |
# Version       | 1.1                                                                          |
# VCF Version   | 9.1.1                                                                        |
# Description   | Display the managed Supervisor identifier.                                   |
#---------------+------------------------------------------------------------------------------+

output "supervisor_id" {
  value = vsphere_supervisor_v2.supervisor.id
}
