#---------------+------------------------------------------------------------------------------+
# Script Name   | variables.tf                                                                 |
# Updated       | 2026-11-29                                                                   |
# Version       | 1.1                                                                          |
# VCF Version   | 9.1.1                                                                        |
# Description   | Declare lowercase vCenter, VDS and VLAN port-group inputs.                   |
#---------------+------------------------------------------------------------------------------+

variable "vcenter" {
  description = "Hostname or IP address of vCenter Server."
  type        = string
}

variable "vc_user" {
  description = "Account used to authenticate to vCenter."
  type        = string
}

variable "vc_pass" {
  description = "Password for the vCenter account."
  type        = string
  sensitive   = true
}

variable "vc_insecure" {
  description = "Accept the lab vCenter certificate without verification."
  type        = bool
}

variable "vds_name" {
  description = "Name of the existing distributed switch in the selected datacenter."
  type        = string
}

variable "initial_ports" {
  description = "Initial number of ports per new port group; automatic expansion is enabled."
  type        = number
}

variable "datacenter_name" {
  description = "Datacenter containing the existing VDS; scopes name discovery."
  type        = string
}

variable "flb_management_portgroup_name" {
  description = "Name of the distributed port group for FLB management traffic."
  type        = string
}

variable "flb_management_vlan_id" {
  description = "VLAN ID assigned to the FLB management port group."
  type        = number
}

variable "flb_workload_portgroup_name" {
  description = "Name of the distributed port group for workload traffic."
  type        = string
}

variable "flb_workload_vlan_id" {
  description = "VLAN ID assigned to the workload port group."
  type        = number
}

variable "flb_frontend_portgroup_name" {
  description = "Name of the distributed port group for FLB virtual server traffic."
  type        = string
}

variable "flb_frontend_vlan_id" {
  description = "VLAN ID assigned to the FLB frontend port group."
  type        = number
}

