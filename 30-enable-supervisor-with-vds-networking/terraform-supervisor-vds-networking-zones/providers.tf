#---------------+------------------------------------------------------------------------------+
# Script Name   | providers.tf                                                                 |
# Updated       | 2026-11-29                                                                   |
# Version       | 1.0                                                                          |
# VCF Version   | 9.1.1                                                                        |
# Description   | Configure the native vSphere provider and vCenter authentication.            |
#---------------+------------------------------------------------------------------------------+

terraform {
  required_version = ">= 1.11.0, < 2.0.0"
  required_providers {
    vsphere = {
      source  = "vmware/vsphere"
      version = "2.17.2"
    }
  }
}

provider "vsphere" {
  vsphere_server       = var.vcenter
  user                 = var.vc_user
  password             = var.vc_pass
  allow_unverified_ssl = var.api_insecure_tls
}
