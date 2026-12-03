#---------------+--------------------------------------------------------------------------------------+
# Script Name   | providers.tf                                                                         |
# Updated       | 2026-11-09                                                                           |
# Version       | 1.2                                                                                  |
# VCF Version   | 9.1.1                                                                                |
# Description   | Pin providers and configure vCenter authentication and local output discovery.       |
#---------------+--------------------------------------------------------------------------------------+

terraform {
  required_version = ">= 1.11.0, < 2.0.0"
  required_providers {
    external = {
      source  = "hashicorp/external"
      version = "2.3.5"
    }
    vsphere = {
      source  = "vmware/vsphere"
      version = "2.17.2"
    }
    restful = {
      source  = "magodo/restful"
      version = "0.25.2"
    }
  }
}

provider "vsphere" {
  vsphere_server       = var.vcenter
  user                 = var.username
  password             = var.password
  allow_unverified_ssl = var.allow_unverified_ssl
}

# An ephemeral session is opened and closed for each Terraform operation.
provider "restful" {
  alias    = "login"
  base_url = "https://${var.vcenter}/api"
  client   = { tls_insecure_skip_verify = var.allow_unverified_ssl }
}

provider "restful" {
  base_url = "https://${var.vcenter}/api"
  client   = { tls_insecure_skip_verify = var.allow_unverified_ssl }
  header = {
    "Content-Type"          = "application/json"
    "vmware-api-session-id" = ephemeral.restful_resource.session.sensitive_output
  }
}
