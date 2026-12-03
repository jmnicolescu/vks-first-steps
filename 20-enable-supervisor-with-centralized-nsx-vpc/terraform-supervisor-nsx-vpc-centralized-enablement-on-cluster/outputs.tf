#-------------+--------------------------------------------------------------+
# Script Name | outputs.tf                                                   |
# Updated     | 2026-11-09                                                   |
# Version     | 1.5                                                          |
# VCF Version | 9.1.1                                                        |
# Description | Display the Supervisor ID and the payload capture directory. |
#-------------+--------------------------------------------------------------+

output "supervisor_id" {
  value = restful_operation.supervisor.id
}

output "payload_output_directory" {
  description = "Local-date directory for the payload captured during apply; retained after destroy."
  value       = terraform_data.capture_supervisor.input.directory
}
