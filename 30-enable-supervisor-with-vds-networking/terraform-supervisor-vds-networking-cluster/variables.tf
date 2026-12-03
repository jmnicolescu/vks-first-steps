#---------------+------------------------------------------------------------------------------+
# Script Name   | variables.tf                                                                 |
# Updated       | 2026-11-29                                                                   |
# Version       | 1.1                                                                          |
# VCF Version   | 9.1.1                                                                        |
# Description   | Declare lowercase Supervisor, zone and load-balancer inputs.                 |
#---------------+------------------------------------------------------------------------------+

variable "vcenter" {
  description = "Vcenter."
  type        = string
}

variable "vc_user" {
  description = "Vc user."
  type        = string
}

variable "vc_pass" {
  description = "vCenter password."
  type        = string
  sensitive   = true
}

variable "datacenter_name" {
  description = "Datacenter name."
  type        = string
}

variable "cluster_name" {
  description = "Cluster name."
  type        = string
}

variable "zone_name" {
  description = "Zone name; used only by main-on-zones.tf."
  type        = string
}

variable "supervisor_name" {
  description = "Supervisor name."
  type        = string
}

variable "control_plane_size" {
  description = "Control-plane size; the native provider sends size, not size_v2."
  type        = string
}

variable "control_plane_count" {
  description = "Control plane count."
  type        = number
}

variable "management_network_name" {
  description = "Management network name."
  type        = string
}

variable "storage_policy_name" {
  description = "Storage policy name."
  type        = string
}

variable "management_first_ip" {
  description = "Management first ip."
  type        = string
}

variable "management_ip_count" {
  description = "Management ip count."
  type        = number
}

variable "management_gateway" {
  description = "Management gateway."
  type        = string
}

variable "mgmt_dns_servers" {
  description = "Mgmt dns servers."
  type        = list(string)
}

variable "mgmt_ntp_servers" {
  description = "Mgmt ntp servers."
  type        = list(string)
}

variable "search_domains" {
  description = "Search domains."
  type        = list(string)
}

variable "api_dns_names" {
  description = "Api dns names."
  type        = list(string)
}

variable "wkld_dns_servers" {
  description = "Wkld dns servers."
  type        = list(string)
}

variable "wkld_ntp_servers" {
  description = "Wkld ntp servers."
  type        = list(string)
}

variable "workload_network_name" {
  description = "Workload network name."
  type        = string
}

variable "workload_first_ip" {
  description = "Workload first ip."
  type        = string
}

variable "workload_ip_count" {
  description = "Workload ip count."
  type        = number
}

variable "workload_gateway" {
  description = "Workload gateway."
  type        = string
}

variable "flb_name" {
  description = "Flb name."
  type        = string
}

variable "flb_size" {
  description = "Flb size."
  type        = string
}

variable "flb_availability" {
  description = "Flb availability."
  type        = string
}

variable "flb_management_portgroup_name" {
  description = "Flb management portgroup name."
  type        = string
}

variable "flb_management_network_name" {
  description = "Flb management network name."
  type        = string
}

variable "flb_management_first_ip" {
  description = "Flb management first ip."
  type        = string
}

variable "flb_management_ip_count" {
  description = "Flb management ip count."
  type        = number
}

variable "flb_management_gateway" {
  description = "Flb management gateway."
  type        = string
}

variable "flb_frontend_portgroup_name" {
  description = "Flb frontend portgroup name."
  type        = string
}

variable "flb_frontend_network_name" {
  description = "Flb frontend network name."
  type        = string
}

variable "flb_frontend_first_ip" {
  description = "Flb frontend first ip."
  type        = string
}

variable "flb_frontend_ip_count" {
  description = "Flb frontend ip count."
  type        = number
}

variable "flb_frontend_gateway" {
  description = "Flb frontend gateway."
  type        = string
}

variable "flb_vip_first_ip" {
  description = "Flb vip first ip."
  type        = string
}

variable "flb_vip_ip_count" {
  description = "Flb vip ip count."
  type        = number
}

variable "flb_dns_servers" {
  description = "Flb dns servers."
  type        = list(string)
}

variable "flb_ntp_servers" {
  description = "Flb ntp servers."
  type        = list(string)
}

variable "service_cidr" {
  description = "Service cidr."
  type        = string
}

variable "zone_description" {
  description = "Zone description; used only by main-on-zones.tf."
  type        = string
}

variable "api_insecure_tls" {
  description = "Accept the lab vCenter certificate without verification."
  type        = bool
}

