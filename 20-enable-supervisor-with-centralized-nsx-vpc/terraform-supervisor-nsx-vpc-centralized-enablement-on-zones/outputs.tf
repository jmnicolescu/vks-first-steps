#-------------+--------------------------------------------------------------------+
# Script Name | outputs.tf                                                         |
# Updated     | 2026-11-09                                                         |
# Version     | 1.5                                                                |
# VCF Version | 9.1.1                                                              |
# Description | Display zone and Supervisor IDs and the payload capture directory. |
#-------------+--------------------------------------------------------------------+

output "zone_id" {
  value = vsphere_zone.supervisor.id
}

output "supervisor_id" {
  value = restful_operation.supervisor.id
}

output "payload_output_directory" {
  description = "UTC-date directory for the payload captured during apply; retained after destroy."
  value       = terraform_data.capture_supervisor.input.directory
}
