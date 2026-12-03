# Deployment Inputs: vSphere Supervisor Enablement with Distributed NSX VPC Networking

The scripts use JSON arrays for DNS servers, NTP servers, search domains, API certificate DNS names, and private CIDRs.

## Scripts

```text
+---------------------------------------+----------------------------------------------------------------------------------------------------+
| Script name                           | What the script does                                                                               |
+---------------------------------------+----------------------------------------------------------------------------------------------------+
| 11-create-supervisor-zone.sh          | Creates or reuses the configured vSphere zone and verifies its cluster association.                |
+---------------------------------------+----------------------------------------------------------------------------------------------------+
| 12-delete-supervisor-zone.sh          | Checks for dependent Supervisors, removes the cluster association, deletes the empty zone, and     |
|                                       | verifies its absence.                                                                              |
+---------------------------------------+----------------------------------------------------------------------------------------------------+
| 13-enable-supervisor-on-zones.sh      | Submits Supervisor enablement on a prepared vSphere zone using the selected NSX VPC profile.       |
+---------------------------------------+----------------------------------------------------------------------------------------------------+
| 14-enable-supervisor-on-cluster.sh    | Submits Supervisor enablement on a single compute cluster. vCenter creates a zone if needed.       |
+---------------------------------------+----------------------------------------------------------------------------------------------------+
| 15-verify-supervisor-enablement.sh    | Compares saved enablement output with live vCenter placement, configuration, and readiness.        |
+---------------------------------------+----------------------------------------------------------------------------------------------------+
| 21-disable-supervisor.sh              | Starts asynchronous removal of the Supervisor, its namespaces, and workloads. Preserves the        |
|                                       | vSphere zone.                                                                                      |
+---------------------------------------+----------------------------------------------------------------------------------------------------+
```

## Management access

```text
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| Variable                    | Lab example                                   | Description                                                  |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| VCENTER                     | mgmt-vcsa.platformlab.vcf                     | Hostname of the vCenter Server managing the target           |
|                             |                                               | infrastructure.                                              |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| VC_USER                     | administrator@vsphere.local                   | Account used to authenticate to the vCenter API.             |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| VC_PASS                     | [REDACTED - configured]                       | Password for the vCenter API account.                        |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
```

## Supervisor placement and zone

```text
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| Variable                    | Lab example                                   | Description                                                  |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| DATACENTER_NAME             | platformlab-dc01                              | Name of the vSphere datacenter containing the target cluster |
|                             |                                               | and management network.                                      |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| CLUSTER_NAME                | platformlab-cl01                              | Name of the vSphere compute cluster selected to host the     |
|                             |                                               | Supervisor.                                                  |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| ZONE_NAME                   | lab-zone-01                                   | Name of the vSphere zone to create, delete or use for        |
|                             |                                               | zone-based enablement.                                       |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| ZONE_DESCRIPTION            | Management lab Supervisor zone                | Text assigned to a newly created vSphere zone.               |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
```

## Supervisor sizing and storage

```text
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| Variable                    | Lab example                                   | Description                                                  |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| SUPERVISOR_NAME             | lab-supervisor                                | Name that identifies the Supervisor in vCenter.              |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| CONTROL_PLANE_SIZE          | MEDIUM                                        | Sizing profile for the Supervisor control plane.             |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| CONTROL_PLANE_COUNT         | 3                                             | Number of nodes in the Supervisor control plane.             |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| STORAGE_POLICY_NAME         | vSAN Default Storage Policy                   | vSphere storage policy for the control plane, ephemeral      |
|                             |                                               | storage and image storage.                                   |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
```

## Supervisor management network

```text
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| Variable                    | Lab example                                   | Description                                                  |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| MANAGEMENT_NETWORK_NAME     | SDDC-DPortGroup-VM-Mgmt                       | Name of the distributed port group used for Supervisor       |
|                             |                                               | management traffic.                                          |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| MANAGEMENT_FIRST_IP         | 192.168.200.111                               | First IP address in the static range for Supervisor          |
|                             |                                               | control-plane nodes.                                         |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| MANAGEMENT_IP_COUNT         | 5                                             | Number of consecutive IP addresses in the static management  |
|                             |                                               | range.                                                       |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| MANAGEMENT_GATEWAY          | 192.168.200.1/24                              | Default gateway IP address and subnet prefix for the         |
|                             |                                               | management network.                                          |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| MGMT_DNS_SERVERS            | 192.168.200.7, 192.168.200.8                  | DNS servers for the Supervisor management network.           |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| MGMT_NTP_SERVERS            | 192.168.200.7, 192.168.200.8                  | NTP servers for the Supervisor management network.           |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| SEARCH_DOMAINS              | platformlab.vcf                               | DNS suffixes used to resolve unqualified names on the        |
|                             |                                               | management and workload networks.                            |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| API_DNS_NAMES               | supervisor.platformlab.vcf                    | DNS names to include in the Supervisor Kubernetes API server |
|                             |                                               | certificate.                                                 |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
```

## Workload networking and service addresses

```text
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| Variable                    | Lab example                                   | Description                                                  |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| WKLD_DNS_SERVERS            | 192.168.200.7, 192.168.200.8                  | DNS servers for the workload network.                        |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| WKLD_NTP_SERVERS            | 192.168.200.7, 192.168.200.8                  | NTP servers for the workload network.                        |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| NSX_PROJECT_NAME            | Default                                       | Name of the NSX project that provides VPC networking for the |
|                             |                                               | Supervisor.                                                  |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| VPC_PROFILE_NAME            | distributed-tgw-connectivity-profile          | Profile that supplies the dedicated distributed transit      |
|                             |                                               | gateway and VPC IP blocks.                                   |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| PRIVATE_CIDRS               | 172.30.0.0/16                                 | Default private VPC subnets. The profile supplies the        |
|                             |                                               | private transit gateway block (172.21.0.0/16).               |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| SERVICE_CIDR                | 10.199.0.0/16                                 | IPv4 CIDR for Kubernetes ClusterIP services.                 |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
```

## Runtime settings

```text
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| Variable                    | Lab example                                   | Description                                                  |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| CONNECT_TIMEOUT             | 10                                            | Maximum time in seconds to establish a connection to         |
|                             |                                               | vCenter.                                                     |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| REQUEST_TIMEOUT             | 120 (zone, enablement, cleanup), 60 (verify)  | Maximum duration in seconds for a single vCenter API         |
|                             |                                               | request.                                                     |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
```

## Verification arguments

```text
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| Variable                    | Lab example                                   | Description                                                  |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| DEPLOYMENT ($1)             | auto                                          | Selects the saved enablement result. Pass 13 for zone        |
|                             |                                               | placement or 14 for cluster placement if both have output.   |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
| SOURCE_DATE ($2)            | Today (local time)                            | Date of the saved enablement payload and terminal report.    |
|                             |                                               | For an earlier deployment, pass the date as YYYY-MM-DD.      |
+-----------------------------+-----------------------------------------------+--------------------------------------------------------------+
```
