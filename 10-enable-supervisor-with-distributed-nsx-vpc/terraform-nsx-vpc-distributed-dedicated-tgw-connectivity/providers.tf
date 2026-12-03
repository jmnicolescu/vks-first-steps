#-------------+-------------------------------------------------------------------------+
# Script Name | providers.tf                                                            |
# Updated     | 2026-11-24                                                              |
# Version     | 1.1                                                                     |
# VCF Version | 9.1.1                                                                   |
# Description | Configure vSphere, NSX and the NSX Policy REST endpoint.                |
#-------------+-------------------------------------------------------------------------+

terraform {
  required_version = ">= 1.7, < 2.0"
  required_providers {
    restapi = { source = "Mastercard/restapi", version = "2.0.1" }
    nsxt    = { source = "vmware/nsxt", version = "3.12.1" }
    vsphere = { source = "vmware/vsphere", version = "2.17.1" }
  }
}

provider "nsxt" {
  host                 = var.nsx_manager
  username             = var.nsx_user
  password             = var.nsx_pass
  allow_unverified_ssl = var.allow_unverified_ssl
}

provider "vsphere" {
  vsphere_server       = var.vcenter
  user                 = var.vc_user
  password             = var.vc_pass
  allow_unverified_ssl = var.allow_unverified_ssl
}

provider "restapi" {
  uri                  = "https://${var.nsx_manager}/policy/api/v1"
  username             = var.nsx_user
  password             = var.nsx_pass
  insecure             = var.allow_unverified_ssl
  write_returns_object = false
  headers              = { "Content-Type" = "application/json" }
}
