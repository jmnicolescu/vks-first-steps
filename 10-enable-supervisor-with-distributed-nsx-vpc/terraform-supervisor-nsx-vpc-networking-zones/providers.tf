#---------------+--------------------------------------------------------------------------------------+
# Script Name   | providers.tf                                                                         |
# Updated       | 2026-11-24                                                                           |
# Version       | 1.1                                                                                  |
# VCF Version   | 9.1.1                                                                                |
# Description   | Pin providers and configure vCenter authentication for Supervisor operations.        |
#---------------+--------------------------------------------------------------------------------------+

terraform {
  required_version = ">= 1.11.0, < 2.0.0"
  required_providers {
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
  user                 = var.vc_user
  password             = var.vc_pass
  allow_unverified_ssl = var.api_insecure_tls
}

# An ephemeral session is opened and closed for each Terraform operation.
provider "restful" {
  alias    = "login"
  base_url = "https://${var.vcenter}/api"
  client   = { tls_insecure_skip_verify = var.api_insecure_tls }
}

provider "restful" {
  base_url = "https://${var.vcenter}/api"
  client   = { tls_insecure_skip_verify = var.api_insecure_tls }
  header = {
    "Content-Type"          = "application/json"
    "vmware-api-session-id" = ephemeral.restful_resource.session.sensitive_output
  }
}
