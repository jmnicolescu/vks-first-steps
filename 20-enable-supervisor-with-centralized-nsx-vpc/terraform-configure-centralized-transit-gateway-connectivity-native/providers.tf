#-------------+----------------------------------------------------------------------------+
# Script Name | providers.tf                                                               |
# Updated     | 2026-11-09                                                                 |
# Version     | 1.6                                                                        |
# VCF Version | 9.1.1                                                                      |
# Description | Configure native providers and a separate local state file.                |
#-------------+----------------------------------------------------------------------------+

#-------------+----------------------------------------------------------------------------+
# Requirement | Details                                                                    |
#-------------+----------------------------------------------------------------------------+
# Runtime     | Terraform >= 1.7, < 2.0; only vmware/nsxt and vmware/vsphere.              |
# Providers   | nsxt 3.12.1; vsphere 2.17.1.                                               |
# State       | Separate terraform-native.tfstate; old REST state is not migrated.         |
# Gateway     | Create and own a dedicated centralized transit gateway.                    |
# Discovery   | Exact display names; IDs and paths come from native data sources.          |
# Limits      | TGW_STATIC, Edge NTP/search domains and explicit SNAT block are unmanaged. |
#-------------+----------------------------------------------------------------------------+

terraform {
  required_version = ">= 1.7.0, < 2.0.0"
  required_providers {
    vsphere = { source = "vmware/vsphere", version = "2.17.1" }
    nsxt    = { source = "vmware/nsxt", version = "3.12.1" }
  }
}
provider "vsphere" {
  vsphere_server       = var.vcenter.server
  user                 = var.vcenter.username
  password             = var.vcenter_password
  allow_unverified_ssl = var.allow_unverified_ssl
}
provider "nsxt" {
  host                 = var.nsx.server
  username             = var.nsx.username
  password             = var.nsx_password
  allow_unverified_ssl = var.allow_unverified_ssl
}
