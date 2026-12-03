#-------------+-------------------------------------------------------------------------+
# Script Name | variables.tf                                                            |
# Updated     | 2026-11-24                                                              |
# Version     | 1.0                                                                     |
# VCF Version | 9.1.1                                                                   |
# Description | Declare deployment and inventory inputs.                                |
#-------------+-------------------------------------------------------------------------+

variable "nsx_manager" {
  description = "Nsx manager."
  type        = string
}

variable "nsx_user" {
  description = "Nsx user."
  type        = string
}

variable "nsx_pass" {
  description = "Nsx pass."
  type        = string
  sensitive   = true
}

variable "vcenter" {
  description = "Vcenter."
  type        = string
}

variable "vc_user" {
  description = "Vc user."
  type        = string
}

variable "vc_pass" {
  description = "Vc pass."
  type        = string
  sensitive   = true
}

variable "datacenter_name" {
  description = "Datacenter name."
  type        = string
}

variable "allow_unverified_ssl" {
  description = "Allow unverified ssl."
  type        = bool
}

variable "connection_name" {
  description = "Connection name."
  type        = string
}

variable "subnet_extension_connection" {
  description = "Subnet extension connection."
  type        = string
}

variable "vlan_id" {
  description = "Vlan id."
  type        = number
}

variable "gateway_cidr" {
  description = "Gateway cidr."
  type        = string
}

variable "external_block_name" {
  description = "External block name."
  type        = string
}

variable "external_block_cidr" {
  description = "External block cidr."
  type        = string
}

variable "private_block_name" {
  description = "Private block name."
  type        = string
}

variable "private_block_cidr" {
  description = "Private block cidr."
  type        = string
}

variable "vna_cluster_name" {
  description = "Vna cluster name."
  type        = string
}

variable "vna_form_factor" {
  description = "Vna form factor."
  type        = string
}

variable "vna_ha_profile_name" {
  description = "Vna ha profile name."
  type        = string
}

variable "vna_node_hostnames" {
  description = "Vna node hostnames."
  type        = list(string)
}

variable "vna_vsphere_cluster_name" {
  description = "Vna vsphere cluster name."
  type        = string
}

variable "vna_datastore_name" {
  description = "Vna datastore name."
  type        = string
}

variable "vna_management_ips" {
  description = "Vna management ips."
  type        = list(string)
}

variable "management_gateway_cidr" {
  description = "Management gateway cidr."
  type        = string
}

variable "management_network_name" {
  description = "Management network name."
  type        = string
}

variable "project_name" {
  description = "Project name."
  type        = string
}

variable "transit_gateway_name" {
  description = "Transit gateway name."
  type        = string
}

variable "span_name" {
  description = "Span name."
  type        = string
}

variable "default_outbound_nat" {
  description = "Default outbound nat."
  type        = bool
}

variable "profile_name" {
  description = "Profile name."
  type        = string
}
