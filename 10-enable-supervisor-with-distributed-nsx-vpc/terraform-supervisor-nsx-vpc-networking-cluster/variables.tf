#-------------+--------------------------------------------------------------------------------+
# Script Name | variables.tf                                                                   |
# Updated     | 2026-11-24                                                                     |
# Version     | 1.2                                                                            |
# VCF Version | 9.1.1                                                                          |
# Description | Declare connection inputs, resource selectors and desired Supervisor settings. |
#-------------+--------------------------------------------------------------------------------+

variable "vcenter" {
  type        = string
  description = "vCenter hostname."
}

variable "vc_user" {
  type        = string
  description = "vCenter user."
}

variable "vc_pass" {
  type        = string
  description = "vCenter password."
  sensitive   = true
}

variable "api_insecure_tls" {
  type        = bool
  description = "Accept the lab certificate."
}

variable "datacenter_name" {
  type        = string
  description = "Existing datacenter."
}

variable "cluster_name" {
  type        = string
  description = "Existing compute cluster for Supervisor placement."
}

variable "zone_name" {
  type        = string
  description = "Name of the Supervisor zone to create and manage."
}

variable "zone_description" {
  type        = string
  description = "Description of the Supervisor zone."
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

variable "management_gateway_cidr" {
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

variable "project_name" {
  type        = string
  description = "Existing NSX project display name; its policy path is discovered through vCenter."
}

variable "profile_name" {
  type        = string
  description = "Existing distributed VPC connectivity profile display name within the selected project."
}

variable "private_cidrs" {
  type        = list(object({ address = string, prefix = number }))
  description = "Private VPC CIDRs."
}

variable "service_cidr" {
  type        = string
  description = "IPv4 network CIDR for Kubernetes ClusterIP services."

  validation {
    condition     = try(can(cidrnetmask(var.service_cidr)) && cidrhost(var.service_cidr, 0) == split("/", var.service_cidr)[0], false)
    error_message = "Supply an IPv4 CIDR beginning at its network address."
  }
}
