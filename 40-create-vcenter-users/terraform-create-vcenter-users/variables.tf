#---------------+------------------------------------------------------------------------------------+
# Script Name   | variables.tf                                                                       |
# Updated       | 2026-11-30                                                                         |
# Version       | 1.5                                                                                |
# VCF Version   | 9.1.1                                                                              |
# Description   | Declare vCenter user and access settings.                                          |
#---------------+------------------------------------------------------------------------------------+

#---------------+------------------------------------------------------------------------------------+
# Requirement   | Details                                                                            |
#---------------+------------------------------------------------------------------------------------+
# Runtime       | Terraform >= 1.10.0 on macOS, Linux or Windows.                                    |
# Providers     | vmware/vsphere 2.17.1; magodo/restful 0.25.2.                                      |
# Inputs        | terraform.tfvars and companion .tf files in this directory.                        |
# Access        | HTTPS access to vCenter 9.1.1 with SSO administrator credentials.                  |
# Targets       | Existing Supervisor folder, roles and built-in SSO groups.                         |
# Local files   | Write access for Terraform data and state; protect credentials and state.          |
# Configuration | Supply all declared inputs through terraform.tfvars.                               |
#---------------+------------------------------------------------------------------------------------+

variable "vcenter" {
  type        = string
  description = "vCenter hostname."
}

variable "vcenter_user" {
  type        = string
  description = "SSO administrator used to create users and assign Supervisor permissions."
}

variable "vcenter_password" {
  type        = string
  description = "SSO administrator password."
  sensitive   = true
}

variable "insecure_tls" {
  type        = bool
  description = "Allow the lab vCenter certificate without verification."
}

variable "sso_domain" {
  type        = string
  description = "Local vCenter SSO domain."
}

variable "lab_namespace_users" {
  type        = set(string)
  description = "Names of all local SSO accounts Terraform manages, including the lab administrator."
}

variable "lab_user_group" {
  type        = string
  description = "Group for the regular lab users; existing members are retained."
}

variable "lab_admin" {
  type        = string
  description = "Account in lab_namespace_users that receives administrator group memberships."

  validation {
    condition     = contains(var.lab_namespace_users, var.lab_admin)
    error_message = "The lab_admin account must be listed in lab_namespace_users."
  }
}

variable "lab_admin_group" {
  type        = string
  description = "Group for the lab administrator; existing members are retained."
}

variable "lab_admin_role" {
  type        = string
  description = "Existing role display label for root inventory access."
}

variable "supervisor_role" {
  type        = string
  description = "Existing role display label for Supervisor folder access."
}

variable "sso_admin_group" {
  type        = string
  description = "Existing SSO administrator group; other members are retained."
}

variable "sso_provider_group" {
  type        = string
  description = "Existing group already assigned SupervisorProviderAdministrator."
}

variable "supervisor_folder" {
  type        = string
  description = "Existing Supervisor inventory folder path."
}

