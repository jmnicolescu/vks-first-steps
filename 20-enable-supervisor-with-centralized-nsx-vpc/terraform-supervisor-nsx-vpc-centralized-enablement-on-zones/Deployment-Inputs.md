# Deployment Inputs: vSphere Supervisor Enablement with Centralized NSX VPC Networking - Enablement on Zones

## Management access

| Variable | Lab example | Description |
|---|---|---|
| `vcenter` | `mgmt-vcsa.platformlab.vcf` | Hostname of the vCenter Server used for infrastructure discovery and Supervisor management. |
| `username` | `administrator@vsphere.local` | vCenter account used by the Terraform providers to authenticate API requests. |
| `password` | `[REDACTED - configured]` | Password for the configured vCenter account. Marked sensitive in Terraform and masked in this reference. |
| `allow_unverified_ssl` | `true` | When true, accepts the vCenter HTTPS certificate without verifying its trust chain or hostname. Set false to require certificate validation. |

## Supervisor placement and zone

| Variable | Lab example | Description |
|---|---|---|
| `datacenter_name` | `platformlab-dc01` | Name of the existing vSphere datacenter used to scope discovery of the compute cluster and management network. |
| `cluster_name` | `platformlab-cl01` | Existing cluster to associate with the managed zone. Terraform discovers its ID in the selected datacenter. |
| `zone_name` | `lab-zone-01` | Name of the vSphere zone Terraform creates for Supervisor placement. This zone is managed by this configuration and removed during cleanup. |

## Supervisor sizing and storage

| Variable | Lab example | Description |
|---|---|---|
| `supervisor_name` | `lab-supervisor` | Display name assigned to the Supervisor enabled on the managed zone. |
| `control_plane_size` | `MEDIUM` | Sizing preset sent as control_plane.size_v2 for the Supervisor control-plane virtual machines. The configured preset is MEDIUM. |
| `control_plane_count` | `3` | Number of Supervisor control-plane virtual machines requested. The configured value requests three nodes. |
| `storage_policy_name` | `vSAN Default Storage Policy` | Name of the existing vSphere storage policy used for control-plane storage, workload ephemeral storage and workload image storage. |

## Supervisor management network

| Variable | Lab example | Description |
|---|---|---|
| `management_network_name` | `SDDC-DPortGroup-VM-Mgmt` | Name of the existing network in the selected datacenter used for Supervisor control-plane management connectivity. Terraform discovers its network ID. |
| `management_first_ip` | `192.168.200.111` | First address in the static IP range assigned to Supervisor control-plane nodes on the management network. |
| `management_ip_count` | `5` | Number of consecutive management addresses reserved from management_first_ip, including upgrade capacity. Five addresses starting at 192.168.200.111 cover 192.168.200.111 through 192.168.200.115. |
| `management_gateway` | `192.168.200.1/24` | Default gateway and subnet prefix for the control-plane management network. The configured gateway is 192.168.200.1 on a /24 subnet. |
| `mgmt_dns_servers` | `["192.168.200.7","192.168.200.8"]` | DNS server addresses for the Supervisor control-plane management network. |
| `mgmt_ntp_servers` | `["192.168.200.7","192.168.200.8"]` | NTP server addresses for the Supervisor control-plane management network. |
| `search_domains` | `["platformlab.vcf"]` | DNS search suffixes supplied to the management and workload networks for resolving names that are not fully qualified. |
| `api_dns_names` | `["supervisor.platformlab.vcf"]` | DNS names included in the Supervisor Kubernetes API server certificate. This setting does not create DNS records. |

## Workload networking and service addresses

| Variable | Lab example | Description |
|---|---|---|
| `wkld_dns_servers` | `["192.168.200.7","192.168.200.8"]` | DNS server addresses for the Supervisor workload network. |
| `wkld_ntp_servers` | `["192.168.200.7","192.168.200.8"]` | NTP server addresses for the Supervisor workload network. |
| `nsx_project_name` | `Default` | Display name of the existing NSX project selected through vCenter. Exactly one project must match; its NSX policy path is discovered automatically. |
| `vpc_profile_name` | `mgmt-vpc-centralized` | Display name of the existing VPC connectivity profile within the selected NSX project. Exactly one profile must match; its policy path is discovered automatically. |
| `private_cidrs` | `[{"address":"172.30.0.0","prefix":16}]` | Default private address ranges supplied for NSX VPC workload networking. Each entry contains a network address and prefix length; the configured range is 172.30.0.0/16. |
| `service_first_ip` | `10.199.0.0` | First address in the IP range reserved for Kubernetes Service virtual IPs. Used together with service_ip_count to define the service address range. |
| `service_ip_count` | `65536` | Number of consecutive Kubernetes Service addresses starting at service_first_ip. The configured 65,536 addresses span 10.199.0.0 through 10.199.255.255, equivalent to 10.199.0.0/16. |
