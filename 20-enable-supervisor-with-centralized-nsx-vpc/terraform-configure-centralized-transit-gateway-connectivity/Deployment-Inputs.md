# Terraform Deployment Inputs: NSX VPC Networking with a Dedicated Centralized Transit Gateway

## Management access

| Variable | Lab example | Description |
|---|---|---|
| `vcenter.server` | `mgmt-vcsa.platformlab.vcf` | Server hostname used for API connections. |
| `vcenter.username` | `administrator@vsphere.local` | Account used to authenticate to this server. |
| `nsx.server` | `mgmt-nsx.platformlab.vcf` | Server hostname used for API connections. |
| `nsx.username` | `admin` | Account used to authenticate to this server. |
| `vcenter_password` | `[REDACTED - configured]` | vCenter password. |
| `nsx_password` | `[REDACTED - configured]` | NSX password. |
| `allow_unverified_ssl` | `true` | Allow the existing lab self-signed certificates. |

## Inventory and placement

| Variable | Lab example | Description |
|---|---|---|
| `placement.datacenter` | `platformlab-dc01` | Existing vSphere datacenter used to scope inventory discovery. |
| `placement.cluster` | `platformlab-cl01` | Existing compute cluster selected for Edge placement. |
| `placement.datastore` | `platformlab-cl01-ds-vsan01` | Existing datastore for Edge virtual machine disks. |

## VPC IP blocks

| Variable | Lab example | Description |
|---|---|---|
| `ip_blocks.external.name` | `mgmt-vpc-external` | Display name of this VPC IP address block. |
| `ip_blocks.external.cidr` | `10.55.16.0/20` | Address range allocated to this IP block. |
| `ip_blocks.external.visibility` | `EXTERNAL` | Address-block visibility: EXTERNAL or PRIVATE. |
| `ip_blocks.private.name` | `mgmt-vpc-private-trgw` | Display name of this VPC IP address block. |
| `ip_blocks.private.cidr` | `172.21.0.0/16` | Address range allocated to this IP block. |
| `ip_blocks.private.visibility` | `PRIVATE` | Address-block visibility: EXTERNAL or PRIVATE. |

## Edge uplink port groups

| Variable | Lab example | Description |
|---|---|---|
| `placement.vds` | `platformlab-cl01-vds01` | Existing distributed switch selected for the trunk port groups. |
| `network.tep_vlan` | `204` | VLAN ID for Edge tunnel endpoint traffic. |
| `network.external_vlan` | `206` | External routing VLAN carried by the uplink port groups and segment. |
| `network.port_count` | `8` | Initial port count for each distributed port group; automatic expansion is enabled. |
| `uplink_port_groups.uplink1.name` | `platformlab-cl01-vds01-pg-edge-uplink1` | Name assigned to this Edge uplink distributed port group. |
| `uplink_port_groups.uplink1.active` | `uplink0` | Active VDS uplink for this port group. |
| `uplink_port_groups.uplink1.standby` | `uplink1` | Standby VDS uplink for this port group. |
| `uplink_port_groups.uplink2.name` | `platformlab-cl01-vds01-pg-edge-uplink2` | Name assigned to this Edge uplink distributed port group. |
| `uplink_port_groups.uplink2.active` | `uplink1` | Active VDS uplink for this port group. |
| `uplink_port_groups.uplink2.standby` | `uplink0` | Standby VDS uplink for this port group. |

## Edge appliances and management network

| Variable | Lab example | Description |
|---|---|---|
| `edge_password` | `[REDACTED - configured]` | Initial Edge root, admin and audit password; changes require CLI rotation. |
| `placement.management_network` | `SDDC-DPortGroup-VM-Mgmt` | Existing port group for Edge management interfaces. |
| `network.management_prefix` | `24` | Subnet prefix length for Edge management IPv4 addresses. |
| `network.management_gateway` | `192.168.200.1` | Default IPv4 gateway for Edge management. |
| `network.dns_servers` | `["192.168.200.7","192.168.200.8"]` | DNS server addresses configured for the Edge appliances. |
| `network.ntp_servers` | `["192.168.200.7","192.168.200.8"]` | NTP server addresses configured for the Edge appliances. |
| `network.search_domains` | `["platformlab.vcf"]` | DNS search suffixes configured for the Edge appliances. |
| `edges.mgmt-nsx-eg01.fqdn` | `mgmt-nsx-eg01.platformlab.vcf` | Fully qualified hostname of this Edge appliance. |
| `edges.mgmt-nsx-eg01.management_ip` | `192.168.200.45` | Static management IPv4 address of this Edge appliance. |
| `edges.mgmt-nsx-eg01.member_id` | `0` | Stable member identifier used in the Edge cluster. |
| `edges.mgmt-nsx-eg02.fqdn` | `mgmt-nsx-eg02.platformlab.vcf` | Fully qualified hostname of this Edge appliance. |
| `edges.mgmt-nsx-eg02.management_ip` | `192.168.200.46` | Static management IPv4 address of this Edge appliance. |
| `edges.mgmt-nsx-eg02.member_id` | `1` | Stable member identifier used in the Edge cluster. |
| `names.edge_cluster` | `mgmt-nsx-eg-cl01` | Name assigned to the Edge cluster. |
| `names.edge_size` | `LARGE` | Deployment size preset for each Edge appliance. |
| `edge_ha_profile_name` | `nsx-default-edge-high-availability-profile` | Existing Edge HA profile selected by exact name within the discovered enforcement point; defaults to this value. |

## Edge transport networking

| Variable | Lab example | Description |
|---|---|---|
| `network.tep_pool_name` | `platformlab-cl01-tep01` | Existing IP pool selected for Edge tunnel endpoint addresses. |
| `network.overlay_zone_name` | `LAB-TZ-OVERLAY` | Existing overlay transport zone selected by display name. |
| `network.vlan_zone_name` | `nsx-vlan-transportzone` | Existing VLAN transport zone selected by display name. |
| `network.mtu` | `9000` | MTU in bytes for the Edge uplink profile and Tier-0 external interfaces. |
| `names.switch` | `nsxHostSwitch` | Host switch name used by the Edge transport nodes. |

## Tier-0 uplinks and BGP routing

| Variable | Lab example | Description |
|---|---|---|
| `names.tier0` | `T0-MGMT` | Name assigned to the Tier-0 gateway. |
| `routing.ha_mode` | `ACTIVE_STANDBY` | High-availability mode of the Tier-0 gateway and centralized transit gateway. |
| `names.locale_service` | `default` | Identifier for the Tier-0 locale service. |
| `names.segment` | `mgmt-nsx-eg-uplink-vlan206` | Name assigned to the VLAN uplink segment. |
| `network.uplink_prefix` | `24` | Subnet prefix length for Tier-0 external uplink addresses. |
| `edges.mgmt-nsx-eg01.interface_id` | `edge1-uplink` | Identifier for this Edge's Tier-0 uplink interface. |
| `edges.mgmt-nsx-eg01.uplink_ip` | `192.168.206.11` | Tier-0 external interface IPv4 address on this Edge. |
| `edges.mgmt-nsx-eg02.interface_id` | `edge2-uplink` | Identifier for this Edge's Tier-0 uplink interface. |
| `edges.mgmt-nsx-eg02.uplink_ip` | `192.168.206.12` | Tier-0 external interface IPv4 address on this Edge. |
| `routing.local_asn` | `65033` | Local BGP autonomous system number for Tier-0. |
| `routing.neighbor_id` | `upstream-vlan206` | Identifier assigned to the upstream BGP neighbor. |
| `routing.peer_ip` | `192.168.206.1` | IPv4 address of the upstream BGP peer. |
| `routing.peer_asn` | `65035` | Autonomous system number of the upstream BGP peer. |
| `routing.bfd` | `true` | Enable Bidirectional Forwarding Detection for the BGP neighbor. |
| `routing.redistribution_rule` | `Advertise transit gateway routes` | Display name of the route redistribution rule for transit gateway routes. |
| `bgp_password` | `"" (empty)` | Shared password for the upstream BGP peer. Takes precedence when set to a nonempty value. |
| `local_password` | `"" (empty)` | Tier-0 BGP neighbor password used when `bgp_password` is empty. BGP authentication is disabled when both are empty. |

## NSX scope and transit gateway

| Variable | Lab example | Description |
|---|---|---|
| `names.transit_gateway` | `Centralized TGW` | Display name of the dedicated centralized transit gateway. |
| `names.transit_gateway_id` | `mgmt-vpc-centralized-tgw` | Stable ID assigned to the new dedicated transit gateway. |
| `names.centralized_config` | `default` | Identifier for the transit gateway centralized configuration. |
| `scopes.org_name` | `"" (empty)` | Existing organization display-name selector; empty selects the unique default or sole object. |
| `scopes.project_name` | `"" (empty)` | Existing NSX project display-name selector. Empty selects the unique default or sole project. |
| `scopes.site_name` | `"" (empty)` | Existing site display-name selector; empty selects the unique default or sole object. |
| `scopes.enforcement_point_name` | `"" (empty)` | Existing enforcement-point selector; empty selects the unique default or sole object. |

## VPC connectivity profile

| Variable | Lab example | Description |
|---|---|---|
| `names.profile` | `mgmt-vpc-centralized` | Name assigned to the centralized VPC connectivity profile. |

## Runtime settings

| Variable | Lab example | Description |
|---|---|---|
| `realization_timeout` | `1800` | Seconds to wait for each Edge transport node or external uplink router port to realize. |
