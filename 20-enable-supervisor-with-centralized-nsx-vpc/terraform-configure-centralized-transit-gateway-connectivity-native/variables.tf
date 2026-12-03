#-------------+----------------------------------------------------------------------------+
# Script Name | variables.tf                                                               |
# Updated     | 2026-11-21                                                                 |
# Version     | 1.12                                                                       |
# VCF Version | 9.1.1                                                                      |
# Description | Declare editable deployment settings and native discovery selectors.       |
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

variable "vcenter" {
  type        = object({ server = string, username = string })
  description = "vCenter connection."
}

variable "nsx" {
  type        = object({ server = string, username = string })
  description = "NSX connection; the vCenter registration is resolved by server name."
}

variable "vcenter_password" {
  type        = string
  description = "vCenter password."
  sensitive   = true
}

variable "nsx_password" {
  type        = string
  description = "NSX password."
  sensitive   = true
}

variable "edge_password" {
  type        = string
  description = "Initial Edge root, admin and audit password; changes require CLI rotation."
  sensitive   = true
}

variable "allow_unverified_ssl" {
  type        = bool
  description = "Allow the existing lab self-signed certificates."
}

variable "placement" {
  type        = object({ datacenter = string, cluster = string, datastore = string, vds = string, management_network = string })
  description = "Existing vSphere inventory names; discovered IDs feed Edge deployment."
}

variable "network" {
  type        = object({ tep_vlan = number, mtu = number, external_vlan = number, port_count = number, management_prefix = number, management_gateway = string, uplink_prefix = number, dns_servers = list(string) })
  description = "Host TEP reuse and Edge management/external networking."
}

variable "uplink_port_groups" {
  type        = map(object({ name = string, active = string, standby = string }))
  description = "Two trunk port groups; keys uplink1 and uplink2 map to fp-eth0 and fp-eth1."
}

variable "edges" {
  type        = map(object({ fqdn = string, management_ip = string, uplink_ip = string, member_id = string, interface_id = string }))
  description = "Stable node names and explicit Edge cluster member IDs."
}

variable "names" {
  type        = object({ edge_cluster = string, edge_size = string, switch = string, tier0 = string, segment = string, profile = string, transit_gateway = string, transit_gateway_id = string })
  description = "Desired names for new resources and the stable transit gateway resource ID."
}

variable "ip_blocks" {
  type        = map(object({ name = string, cidr = string, visibility = string }))
  description = "External and private transit IP blocks, keyed external and private."
}

variable "routing" {
  type        = object({ local_asn = string, peer_asn = string, peer_ip = string, neighbor_id = string, ha_mode = string, bfd = bool, transit_gateway_ha_mode = string })
  description = "BGP external connectivity; no user-managed static routes."
}

variable "bgp_password" {
  type        = string
  description = "Shared password for the upstream BGP peer. Takes precedence when set to a nonempty value."
  sensitive   = true
}

variable "local_password" {
  type        = string
  description = "Tier-0 BGP neighbor password used when bgp_password is empty or null."
  default     = ""
  sensitive   = true
  nullable    = false
}

variable "realization_timeout" {
  type        = number
  description = "Seconds to wait for each Edge transport node or external uplink router port to realize."
}

variable "discovery" {
  type        = object({ edge_ha_profile_name = string, compute_manager_name = string, project_name = string, tep_pool_name = string, overlay_zone_name = string, vlan_zone_name = string })
  description = "Exact display names of existing resources; never copied IDs or API paths."
}
variable "default_outbound_nat_enabled" {
  type        = bool
  description = "Enable provider-supported default SNAT; explicit auto_snat_ip_block is not exposed."
}
