# Deployment Inputs: NSX VPC Networking with the Default Transit Gateway

## Management access

| Variable | Lab example | Description |
|---|---|---|
| `NSX_MANAGER` | `mgmt-nsx.platformlab.vcf` | Hostname or IP address of the NSX Manager. |
| `NSX_USER` | `admin` | NSX Manager account used for authentication. |
| `NSX_PASS` | `[CONFIGURED]` | Password for the NSX Manager account. |
| `VCENTER` | `mgmt-vcsa.platformlab.vcf` | Hostname or IP address of the vCenter Server. |
| `VC_USER` | `administrator@vsphere.local` | vCenter Server account used for authentication. |
| `VC_PASS` | `[CONFIGURED]` | Password for the vCenter Server account. |

## Inventory and placement

| Variable | Lab example | Description |
|---|---|---|
| `DATACENTER_NAME` | `platformlab-dc01` | Existing vCenter datacenter selected for Edge placement. |
| `CLUSTER_NAME` | `platformlab-cl01` | Existing compute cluster selected for Edge placement. |
| `DATASTORE_NAME` | `platformlab-cl01-ds-vsan01` | Existing datastore selected for Edge VM disks. |

## VPC IP blocks

| Variable | Lab example | Description |
|---|---|---|
| `EXTERNAL_BLOCK_NAME` | `mgmt-vpc-external` | Name of the external VPC address block. |
| `EXTERNAL_BLOCK_CIDR` | `10.55.16.0/20` | IPv4 address range of the external VPC address block, in CIDR notation. |
| `PRIVATE_BLOCK_NAME` | `mgmt-vpc-private-trgw` | Name of the private transit-gateway address block. |
| `PRIVATE_BLOCK_CIDR` | `172.21.0.0/16` | IPv4 address range of the private transit-gateway address block, in CIDR notation. |

## Edge uplink port groups

| Variable | Lab example | Description |
|---|---|---|
| `VDS_INVENTORY_PATH` | `platformlab-dc01/network/platformlab-cl01-vds01` | Inventory path of the vSphere Distributed Switch for Edge uplinks. |
| `PORTGROUP1_NAME` | `platformlab-cl01-vds01-pg-edge-uplink1` | First trunk port group, used by Edge fp-eth0. |
| `PORTGROUP2_NAME` | `platformlab-cl01-vds01-pg-edge-uplink2` | Second trunk port group, used by Edge fp-eth1. |
| `UPLINK1` | `uplink0` | VDS uplink active on Edge uplink port group 1 and standby on port group 2. |
| `UPLINK2` | `uplink1` | VDS uplink active on Edge uplink port group 2 and standby on port group 1. |
| `TEP_VLAN` | `204` | VLAN for Edge tunnel endpoints, using the existing host TEP pool. |
| `EXTERNAL_VLAN` | `206` | External routing VLAN allowed on both trunk port groups. |
| `PORT_COUNT` | `8` | Initial number of ports in each Edge uplink port group; automatic expansion is enabled. |

## Edge appliances and management network

| Variable | Lab example | Description |
|---|---|---|
| `EDGE_ROOT_PASSWORD` | `[CONFIGURED]` | Password for the root account on the Edge appliances. |
| `EDGE_ADMIN_PASSWORD` | `[CONFIGURED]` | Password for the admin account on the Edge appliances. |
| `EDGE_AUDIT_PASSWORD` | `[CONFIGURED]` | Password for the audit account on the Edge appliances. |
| `MANAGEMENT_NETWORK_NAME` | `SDDC-DPortGroup-VM-Mgmt` | Existing network for Edge management interfaces. |
| `EDGE_CLUSTER_NAME` | `mgmt-nsx-eg-cl01` | NSX Edge cluster name used by centralized connectivity. |
| `EDGE1_NAME` | `mgmt-nsx-eg01` | First Edge transport-node name. |
| `EDGE2_NAME` | `mgmt-nsx-eg02` | Second Edge transport-node name. |
| `EDGE1_FQDN` | `mgmt-nsx-eg01.platformlab.vcf` | Fully qualified domain name of the first Edge appliance. |
| `EDGE2_FQDN` | `mgmt-nsx-eg02.platformlab.vcf` | Fully qualified domain name of the second Edge appliance. |
| `EDGE1_MANAGEMENT_IP` | `192.168.200.45` | Static management IPv4 address of Edge 1. |
| `EDGE2_MANAGEMENT_IP` | `192.168.200.46` | Static management IPv4 address of Edge 2. |
| `MANAGEMENT_PREFIX` | `24` | Management subnet prefix length; 24 means /24. |
| `MANAGEMENT_GATEWAY` | `192.168.200.1` | Default IPv4 gateway for Edge management. |
| `EDGE_FORM_FACTOR` | `LARGE` | Edge VM deployment size. |
| `DNS_SERVERS` | `["192.168.200.7","192.168.200.8"]` | DNS server IPv4 addresses configured on both Edge appliances. |
| `NTP_SERVERS` | `["192.168.200.7","192.168.200.8"]` | Time server IPv4 addresses configured on both Edge appliances. |
| `SEARCH_DOMAINS` | `["platformlab.vcf"]` | DNS search domains configured on both Edge appliances. |

## Edge transport networking

| Variable | Lab example | Description |
|---|---|---|
| `EDGE_UPLINK1_NETWORK_NAME` | `platformlab-cl01-vds01-pg-edge-uplink1` | Port group selected for Edge fp-eth0. |
| `EDGE_UPLINK2_NETWORK_NAME` | `platformlab-cl01-vds01-pg-edge-uplink2` | Port group selected for Edge fp-eth1. |
| `TEP_POOL_NAME` | `platformlab-cl01-tep01` | Existing host TEP IP pool selected for Edge tunnel addresses. |
| `OVERLAY_TZ_NAME` | `LAB-TZ-OVERLAY` | Existing overlay transport zone selected by display name. |
| `VLAN_TZ_NAME` | `nsx-vlan-transportzone` | Existing VLAN transport zone selected by display name. |
| `MTU` | `9000` | Configured maximum transmission unit in bytes for uplink profile and Tier-0 external interfaces. |
| `UPLINK_PROFILE_NAME` | `${EDGE_CLUSTER_NAME}-uplinks` | Name of the NSX uplink profile for the Edge transport nodes. |

## Tier-0 uplinks and BGP routing

| Variable | Lab example | Description |
|---|---|---|
| `TIER0_NAME` | `T0-MGMT` | Name of the Tier-0 gateway connecting the transit gateway to the upstream network. |
| `LOCALE_SERVICE_ID` | `default` | Identifier of the Tier-0 locale service associated with the Edge cluster. |
| `UPLINK_SEGMENT_NAME` | `mgmt-nsx-eg-uplink-vlan206` | NSX VLAN segment carrying Tier-0 external uplink traffic. |
| `UPLINK_VLAN` | `206` | External routing VLAN on the NSX uplink segment. |
| `UPLINK_PREFIX` | `24` | External interface subnet prefix length. |
| `EDGE1_INTERFACE_ID` | `edge1-uplink` | Identifier of the Tier-0 external uplink interface on Edge 1. |
| `EDGE1_UPLINK_IP` | `192.168.206.11` | Tier-0 external interface IPv4 address on Edge 1. |
| `EDGE2_INTERFACE_ID` | `edge2-uplink` | Identifier of the Tier-0 external uplink interface on Edge 2. |
| `EDGE2_UPLINK_IP` | `192.168.206.12` | Tier-0 external interface IPv4 address on Edge 2. |
| `LOCAL_ASN` | `65033` | Local BGP autonomous system number for Tier-0. |
| `LOCAL_PASSWORD` | `"" (empty)` | Tier-0 BGP password used when BGP_PEER_PASSWORD is empty. |
| `BGP_NEIGHBOR_ID` | `upstream-vlan${UPLINK_VLAN}` | Identifier of the upstream BGP neighbor on the Tier-0 gateway. |
| `BGP_PEER_IP` | `192.168.206.1` | Upstream BGP neighbor IPv4 address. |
| `BGP_PEER_ASN` | `65035` | Upstream BGP autonomous system number. |
| `BGP_PEER_PASSWORD` | `"" (empty)` | Shared BGP authentication password. Authentication is disabled when both password inputs are empty. |

## NSX scope and transit gateway

| Variable | Lab example | Description |
|---|---|---|
| `ORG_NAME` | `"" (empty)` | Name of the NSX organization. Empty uses the default or only organization. |
| `PROJECT_NAME` | `"" (empty)` | Name of the NSX project within the organization. Empty uses the default or only project. |
| `SITE_NAME` | `"" (empty)` | Name of the NSX site. Empty uses the default or only site. |
| `ENFORCEMENT_POINT_NAME` | `"" (empty)` | Name of the NSX enforcement point within the site. Empty uses the default or only enforcement point. |
| `TRANSIT_GATEWAY_NAME` | `"" (empty)` | Name of the existing transit gateway. Empty uses the default or only transit gateway. |
| `CENTRALIZED_CONFIG_ID` | `default` | Identifier of the centralized networking configuration for the default transit gateway. |

## VPC connectivity profile

| Variable | Lab example | Description |
|---|---|---|
| `VPC_PROFILE_NAME` | `"" (empty)` | Name of the existing shared VPC connectivity profile that defines the transit gateway and IP address blocks available to VPCs. Empty uses the default or only profile. |
| `PROFILE_NAME` | `mgmt-vpc-centralized` | Name of the VPC connectivity profile for centralized connectivity, including its transit gateway, IP address blocks and service gateway settings. |
| `NS_SERVICES_ENABLED` | `true` | Whether the VPC service gateway is enabled. |
| `DEFAULT_OUTBOUND_NAT_ENABLED` | `true` | Whether default outbound source NAT is enabled for the VPC service gateway. |
| `DEFAULT_OUTBOUND_NAT_BLOCK_NAME` | `mgmt-vpc-external` | Name of the external IP address block used for automatic outbound source NAT addresses. |

