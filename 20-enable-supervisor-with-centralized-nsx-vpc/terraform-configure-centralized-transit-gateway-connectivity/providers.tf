#---------------+--------------------------------------------------------------------------------+
# Script Name   | providers.tf                                                                   |
# Updated       | 2026-11-09                                                                     |
# Version       | 1.4                                                                            |
# VCF Version   | 9.1.1                                                                          |
# Description   | Pin providers and configure vCenter and NSX authentication.                    |
#---------------+--------------------------------------------------------------------------------+

terraform {
  required_version = ">= 1.7.0, < 2.0.0"
  required_providers {
    external = {
      source  = "hashicorp/external"
      version = "2.3.5"
    }
    vsphere = {
      source  = "vmware/vsphere"
      version = "2.17.1"
    }
    nsxt = {
      source  = "vmware/nsxt"
      version = "3.12.1"
    }
    restapi = {
      source  = "Mastercard/restapi"
      version = "2.0.1"
    }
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

# PATCH creates; PUT reads the latest revision first for revision-aware updates.
provider "restapi" {
  uri                  = "https://${var.nsx.server}/policy/api/v1"
  username             = var.nsx.username
  password             = var.nsx_password
  insecure             = var.allow_unverified_ssl
  create_method        = "PATCH"
  update_method        = "PUT"
  write_returns_object = false
  copy_keys            = ["_revision"]
  headers = {
    "Content-Type"             = "application/json"
    "nsx-enable-partial-patch" = "true"
  }
}

# Edge cluster creation uses a complete payload.
# Keep partial PATCH for the shared profile updates on the default provider.
provider "restapi" {
  alias                = "cluster"
  uri                  = "https://${var.nsx.server}/policy/api/v1"
  username             = var.nsx.username
  password             = var.nsx_password
  insecure             = var.allow_unverified_ssl
  create_method        = "PATCH"
  update_method        = "PUT"
  write_returns_object = false
  copy_keys            = ["_revision"]
  headers = {
    "Content-Type"             = "application/json"
    "nsx-enable-partial-patch" = "false"
  }
}
