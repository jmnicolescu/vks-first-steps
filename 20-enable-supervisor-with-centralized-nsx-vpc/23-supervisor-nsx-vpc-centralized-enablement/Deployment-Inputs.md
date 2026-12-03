# Deployment Inputs: vSphere Supervisor Enablement with Centralized NSX VPC Networking

## Management access

| Variable | Lab example | Description |
|---|---|---|
| `VCENTER` | `mgmt-vcsa.platformlab.vcf` | Hostname of the vCenter Server managing the target infrastructure. |
| `VC_USER` | `administrator@vsphere.local` | Account used to authenticate to the vCenter API. |
| `VC_PASS` | `[REDACTED - configured]` | Password for the vCenter API account. |

## Supervisor placement and zone

| Variable | Lab example | Description |
|---|---|---|
| `DATACENTER_NAME` | `platformlab-dc01` | Name of the vSphere datacenter containing the target cluster and management network. |
| `CLUSTER_NAME` | `platformlab-cl01` | Name of the vSphere compute cluster selected to host the Supervisor. |
| `ZONE_NAME` | `lab-zone-01` | Name of the vSphere zone selected for zone-based Supervisor placement. |
| `ZONE_DESCRIPTION` | `Management lab Supervisor zone` | Text assigned to a newly created vSphere zone. |

## Supervisor sizing and storage

| Variable | Lab example | Description |
|---|---|---|
| `SUPERVISOR_NAME` | `lab-supervisor` | Name that identifies the Supervisor in vCenter. |
| `CONTROL_PLANE_SIZE` | `MEDIUM` | Sizing profile for the Supervisor control plane. |
| `CONTROL_PLANE_COUNT` | `3` | Number of nodes in the Supervisor control plane. |
| `STORAGE_POLICY_NAME` | `vSAN Default Storage Policy` | vSphere storage policy for the control plane, ephemeral storage and image storage. |

## Supervisor management network

| Variable | Lab example | Description |
|---|---|---|
| `MANAGEMENT_NETWORK_NAME` | `SDDC-DPortGroup-VM-Mgmt` | Name of the distributed port group used for Supervisor management traffic. |
| `MANAGEMENT_FIRST_IP` | `192.168.200.111` | First IP address in the static range for Supervisor control-plane nodes. |
| `MANAGEMENT_IP_COUNT` | `5` | Number of consecutive IP addresses in the static management range. |
| `MANAGEMENT_GATEWAY` | `192.168.200.1/24` | Default gateway IP address and subnet prefix for the management network. |
| `MGMT_DNS_SERVERS` | `["192.168.200.7","192.168.200.8"]` | JSON array of DNS servers for the Supervisor management network. |
| `MGMT_NTP_SERVERS` | `["192.168.200.7","192.168.200.8"]` | JSON array of NTP servers for the Supervisor management network. |
| `SEARCH_DOMAINS` | `["platformlab.vcf"]` | DNS suffixes used to resolve unqualified names on the management and workload networks. |
| `API_DNS_NAMES` | `["supervisor.platformlab.vcf"]` | DNS names to include in the Supervisor Kubernetes API server certificate. |

## Workload networking and service addresses

| Variable | Lab example | Description |
|---|---|---|
| `WKLD_DNS_SERVERS` | `["192.168.200.7","192.168.200.8"]` | JSON array of DNS servers for the workload network. |
| `WKLD_NTP_SERVERS` | `["192.168.200.7","192.168.200.8"]` | JSON array of NTP servers for the workload network. |
| `NSX_PROJECT_NAME` | `Default` | Name of the NSX project that provides VPC networking for the Supervisor. |
| `VPC_PROFILE_NAME` | `mgmt-vpc-centralized` | Name of the centralized VPC connectivity profile in the selected NSX project. |
| `PRIVATE_CIDRS` | `[{"address":"172.30.0.0","prefix":16}]` | Default private address ranges for NSX VPCs, expressed as address and prefix pairs. |
| `SERVICE_FIRST_IP` | `10.199.0.0` | First IP address in the range allocated to workload services. |
| `SERVICE_IP_COUNT` | `65536` | Number of consecutive IP addresses allocated to workload services. |

## Runtime settings

| Variable | Lab example | Description |
|---|---|---|
| `CONNECT_TIMEOUT` | `10` | Maximum time in seconds to establish a connection to vCenter. |
| `REQUEST_TIMEOUT` | `120` | Maximum total time in seconds for a single vCenter API request. |
