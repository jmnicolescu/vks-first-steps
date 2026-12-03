#-------------+--------------------------------------------------------------------------------+
# Script Name | variables.tf                                                                   |
# Updated     | 2026-11-21                                                                     |
# Version     | 1.5                                                                            |
# VCF Version | 9.1.1                                                                          |
# Description | Declare connection inputs, resource selectors and desired Supervisor settings. |
#-------------+--------------------------------------------------------------------------------+

variable "vcenter" {
  type        = string
  description = "vCenter hostname."
}

variable "username" {
  type        = string
  description = "vCenter user."
}

variable "password" {
  type        = string
  description = "vCenter password."
  sensitive   = true
}

variable "allow_unverified_ssl" {
  type        = bool
  description = "Accept the lab certificate."
}

variable "datacenter_name" {
  type        = string
  description = "Existing datacenter."
}

variable "cluster_name" {
  type        = string
  description = "Existing cluster to associate with the managed zone."
}

variable "zone_name" {
  type        = string
  description = "Name of the Supervisor zone to create and manage."
}

variable "supervisor_name" {
  type        = string
  description = "New Supervisor name."
}

variable "control_plane_size" {
  type        = string
  description = "Desired control-plane size preset."
}

variable "control_plane_count" {
  type        = number
  description = "Number of control-plane VMs."
}

variable "management_network_name" {
  type        = string
  description = "Existing management distributed port group."
}

variable "storage_policy_name" {
  type        = string
  description = "Existing policy for all three storage roles."
}

variable "management_first_ip" {
  type        = string
  description = "First management address."
}

variable "management_ip_count" {
  type        = number
  description = "Management range size including upgrade capacity."
}

variable "management_gateway" {
  type        = string
  description = "Gateway address with CIDR prefix."
}

variable "mgmt_dns_servers" {
  type        = list(string)
  description = "DNS server addresses for the Supervisor control-plane management network."
}

variable "mgmt_ntp_servers" {
  type        = list(string)
  description = "NTP server addresses for the Supervisor control-plane management network."
}

variable "wkld_dns_servers" {
  type        = list(string)
  description = "DNS server addresses for the Supervisor workload network."
}

variable "wkld_ntp_servers" {
  type        = list(string)
  description = "NTP server addresses for the Supervisor workload network."
}

variable "search_domains" {
  type        = list(string)
  description = "Management and workload DNS search domains."
}

variable "api_dns_names" {
  type        = list(string)
  description = "Supervisor API certificate DNS names."
}

variable "nsx_project_name" {
  type        = string
  description = "Existing NSX project display name; its policy path is discovered through vCenter."
}

variable "vpc_profile_name" {
  type        = string
  description = "Existing centralized VPC connectivity profile display name within the selected project."
}

variable "private_cidrs" {
  type        = list(object({ address = string, prefix = number }))
  description = "Private VPC CIDRs."
}

variable "service_first_ip" {
  type        = string
  description = "First Kubernetes service address."
}

variable "service_ip_count" {
  type        = number
  description = "Kubernetes service range size."
}
