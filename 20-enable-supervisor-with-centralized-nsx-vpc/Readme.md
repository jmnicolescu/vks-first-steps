<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: 2026-11-29
description: Short guide to enabling a vSphere Supervisor with centralized NSX VPC networking (Centralized Transit Gateway, NSX Edge Cluster and Tier-0) in VCF 9.1.1 using the vSphere Client.
keywords: VCF 9.1.1, vSphere Supervisor, NSX VPC, Centralized Transit Gateway, CTGW, NSX Edge, Tier-0, BGP, VPC Connectivity Profile, VKS, vSphere Zone
lang: en
-->

# Enable a Supervisor with Centralized NSX VPC Networking

This is the short guide to enabling a **Supervisor** in VMware Cloud Foundation (VCF) 9.1.1 using **centralized NSX VPC networking**. All traffic in and out of the environment passes through an **NSX Edge Cluster** and a **Tier-0 Gateway**, connected to the VPCs by a **Centralized Transit Gateway (CTGW)**. Load balancing comes from the built-in **NSX Edge Load Balancer**.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Supervisor enablement is a prerequisite for deploying VKS clusters.

For design background, model comparisons, Edge services, prerequisites, scripts, Terraform, glossary and references, see the **[detailed guide](./Readme-Detailed.md)**.

| Readme | Intake Form |
|--------|-------------|
| [Short guide](./Readme.md) · [Detailed guide](./Readme-Detailed.md) | [supervisor-nsx-centralized-planning-workbook.xlsx](https://github.com/jmnicolescu/enable-supervisor-with-centralized-nsx-vpc/raw/main/supervisor-nsx-centralized-planning-workbook.xlsx) |

## Project Overview

**Deployment objective:** Enable a vSphere Supervisor on centralized NSX VPC networking, where an NSX Edge Cluster and Tier-0 Gateway carry all north-south traffic through a Centralized Transit Gateway, using either the Default Transit Gateway or a dedicated one. The Supervisor is the platform on which you deploy and operate VMware vSphere Kubernetes Service (VKS) clusters.

**Project scope:** Three ways to reach the same configuration (NSX Manager and the vSphere Client, Bash scripts or Terraform), backed by a planning workbook, step-by-step procedures, configuration examples, validation checks and as-built reports.

| What | Where |
|------|-------|
| **Planning workbook** – one form that collects every IP block, Edge, Tier-0/BGP and Supervisor value you need | [`supervisor-nsx-centralized-planning-workbook.xlsx`](https://github.com/jmnicolescu/enable-supervisor-with-centralized-nsx-vpc/raw/main/supervisor-nsx-centralized-planning-workbook.xlsx) |
| **Manual steps** – step-by-step NSX Manager and vSphere Client walkthrough with screenshots | This guide + [screen-captures](./screen-captures) |
| **Bash scripts** – build, check and remove centralized connectivity (default or dedicated Transit Gateway), create the zone, enable, verify and remove the Supervisor | [`21-configure-centralized-default-transit-gateway-connectivity/`](./21-configure-centralized-default-transit-gateway-connectivity/) · [`22-configure-centralized-dedicated-transit-gateway-connectivity/`](./22-configure-centralized-dedicated-transit-gateway-connectivity/) · [`23-supervisor-nsx-vpc-centralized-enablement/`](./23-supervisor-nsx-vpc-centralized-enablement/) |
| **Terraform** – the same build as Infrastructure as Code: centralized connectivity, then the Supervisor on a cluster or on a vSphere Zone | [`terraform-configure-centralized-transit-gateway-connectivity/`](./terraform-configure-centralized-transit-gateway-connectivity/) · [`terraform-configure-centralized-transit-gateway-connectivity-native/`](./terraform-configure-centralized-transit-gateway-connectivity-native/) · [`terraform-supervisor-nsx-vpc-centralized-enablement-on-cluster/`](./terraform-supervisor-nsx-vpc-centralized-enablement-on-cluster/) · [`terraform-supervisor-nsx-vpc-centralized-enablement-on-zones/`](./terraform-supervisor-nsx-vpc-centralized-enablement-on-zones/) |
| **Reporting scripts** – as-built reports of the NSX infrastructure, VPC networking and the Supervisor | [`24-supervisor-nsx-vpc-networking-documentation/`](./24-supervisor-nsx-vpc-networking-documentation/) |
| **Exported configuration** – the lab Supervisor's wizard export, ready to reuse | [`wcp-config-lab-supervisor-nsx-vpc-centralized/`](./wcp-config-lab-supervisor-nsx-vpc-centralized/) |

This short guide covers the manual path: requirements, the choice between the default and a dedicated Transit Gateway, NSX and vSphere Client steps, screenshots and as-built reports. The [detailed guide](./Readme-Detailed.md) adds design background, Edge services, prerequisites, and how to use the scripts and Terraform.

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Intake Form](#2-intake-form)
3. [Supervisor Network Requirements](#3-supervisor-network-requirements)
4. [Choose the Default or a Dedicated Transit Gateway](#4-choose-the-default-or-a-dedicated-transit-gateway)
5. [Configure Centralized Connectivity with the Default Transit Gateway](#5-configure-centralized-connectivity-with-the-default-transit-gateway)
6. [Configure Centralized Connectivity with a Dedicated Transit Gateway](#6-configure-centralized-connectivity-with-a-dedicated-transit-gateway)
7. [Enable the Supervisor in the vSphere Client](#7-enable-the-supervisor-in-the-vsphere-client)
8. [Deployment Screenshot Index](#8-deployment-screenshot-index)
9. [As-Built Configuration Reports](#9-as-built-configuration-reports)
10. [References](#10-references)

---

## 1. Reference Environment

Everything in this guide was built and tested with these versions:

| Component | Version |
|-----------|---------|
| VMware Cloud Foundation | 9.1.1.0-545627-2026-09 |
| vCenter | 9.1.1.0 Build: 25712839 |
| NSX | 9.1.1.0.25691509 |
| Supervisor Release | v1.34.9+vmware.1-vsc9.1.1.0-25712839 |
| vSphere Kubernetes Service | 3.7.0-embedded+v1.36 |
| VKS Release | v1.35.6---vmware.2-vkr.3 |
| VKS Add-ons Release | 3.7.0+20260618 |

---

## 2. Intake Form

Before you start, fill in the intake form. It collects every network and Supervisor value you need to enable a Supervisor with centralized NSX VPC networking.

**Intake form:** [supervisor-nsx-centralized-planning-workbook.xlsx](https://github.com/jmnicolescu/enable-supervisor-with-centralized-nsx-vpc/raw/main/supervisor-nsx-centralized-planning-workbook.xlsx)

The workbook has four sheets:

| Sheet | What it is for |
|-------|----------------|
| **Network Requirements** | Lists the network items you need: IP blocks, Edge uplink port groups, Edge appliances, TEPs, Tier-0 uplinks, BGP, transit gateway and VPC Connectivity Profile. |
| **Network Intake** | Where you fill in your own network values. |
| **Supervisor Requirements** | Lists the Supervisor items you need: zone, cluster, storage policies, management network, NSX Project, connectivity profile, private and service CIDRs, control plane size and API DNS name. |
| **Supervisor Intake** | Where you fill in your own Supervisor values. |

**How to use it:**

1. Read the **Requirements** sheets to see what is needed.
2. Fill in the **Intake** sheets with the values for your environment. Work with your network team on VLANs, IP blocks, BGP AS numbers and route advertisement.
3. Check the values against [Chapter 3](#3-supervisor-network-requirements) and [Chapter 8 of the detailed guide](./Readme-Detailed.md#8-supervisor-deployment-prerequisites-and-validation).
4. Use the completed form as your input for the manual steps in Chapters [5](#5-configure-centralized-connectivity-with-the-default-transit-gateway), [6](#6-configure-centralized-connectivity-with-a-dedicated-transit-gateway) and [7](#7-enable-the-supervisor-in-the-vsphere-client), or for the scripts and Terraform in Chapters 14 to 18 of the [detailed guide](./Readme-Detailed.md).

The values in this guide are the lab's filled-in example.

---

## 3. Supervisor Network Requirements

This chapter lists the network items you need before deploying a Supervisor with centralized NSX VPC networking in VCF 9.1.1 (Full Stack NSX VPC with Centralized Connectivity).

**What the labels mean:** *Required* = must have. *Recommended* = strongly advised, especially for production. *Conditional* = only in some designs (for example, Avi or BGP). *Optional* = use it if your design needs it.

### 3.1. Management Network Requirements

| Item | Need | What is needed |
|------|------|----------------|
| Supervisor management IPs | Required | **5 IPs in a row** for a three-node control plane: 3 for the control plane VMs, 1 floating management IP, 1 spare for lifecycle operations. |
| Management network | Required | Pick the management VDS port group and give its subnet and default gateway. Use the matching VLAN ID if the port group is VLAN-backed. |
| Management connectivity | Required | The Supervisor must reach vCenter, the ESX hosts and NSX Manager. The Edges need management connectivity too, and Avi management must be reachable if you use it. |
| DNS and NTP | Required | Reachable DNS and NTP servers. Use the **same NTP source as NSX Manager**. Set DNS search domains where needed. |
| Supervisor API FQDN | Optional | A DNS name, if clients will reach the Supervisor API by name. |
| NSX Edge management IPs | Required | One management IP and a unique FQDN per Edge node, plus the management port group and default gateway. |

### 3.2. Workload Network and IP Addressing Requirements

| Item | Need | What is needed |
|------|------|----------------|
| Kubernetes Services CIDR | Required | A private /16, unique to the Supervisor, that does not overlap with any other network. |
| Private Transit Gateway IP Block | Required | A /26 or larger block for traffic between VPCs. The default is `172.31.0.0/16`. These prefixes stay **internal** in this design. |
| Private VPC CIDR | Required | A /25 or larger block for private VPC subnets. The default is `172.30.0.0/16`. Size it for your workloads and growth. |
| Avi Service Engine CIDR | Conditional | With Avi, reserve a /26 inside the Private VPC CIDR for the Service Engines. |
| External IP Block | Required | A separate block routed through the Tier-0 Gateway. Size it for Supervisor and VKS API VIPs, workload VIPs, NAT and any public VPC subnets. |
| Address checks | Required | Check for overlaps and keep spare capacity for scaling and rolling upgrades. Use separate ranges for VKS pods and services. |

### 3.3. VPC Network Requirements

| Item | Need | What is needed |
|------|------|----------------|
| NSX Manager and transport zones | Required | NSX Manager connected to vCenter. The ESX hosts in use prepared for NSX overlay networking. A VLAN transport zone for the Edge uplink segments. |
| ESX and Edge TEP networks | Required | IPs for every configured TEP. Host-to-host and host-to-Edge TEPs can reach each other. End-to-end MTU above 1600 bytes; use **1700 bytes or more** as the design baseline. |
| NSX Edge Cluster | Required | A healthy cluster with **at least two Large Edge nodes** for the Supervisor. Check placement, compute capacity and uplink teaming. |
| Tier-0 uplink network | Required | A dedicated uplink VLAN and subnet, Edge uplink port groups, Tier-0 interface IPs and upstream router IPs. Reserve one more IP on each uplink if you use an HA VIP. |
| Tier-0 Gateway | Required | **Active/Standby** Tier-0 for Default Outbound NAT. A supported Tier-0 VRF with an Active/Standby parent also works. |
| External routing | Required | BGP or supported static routes between the Tier-0 and the upstream routers. Check that the upstream routers route the External IP Block back, and that the Tier-0 has routes to everything it must reach. |
| BGP peering | Conditional | Local and remote AS numbers and peer IPs. Redistribute **Transit Gateway Static** routes on the Tier-0. Add authentication if your routing design needs it. |
| Uplink and routing resilience | Recommended | Redundant physical uplinks and upstream routers for production. Use BFD where supported, and test failover and convergence. |
| Centralized External Connection | Required | Points to the Tier-0 Gateway or VRF you picked. |
| Centralized Transit Gateway (CTGW) | Required | Linked to the Centralized External Connection and the NSX Edge Cluster. Use **Active/Standby** for the services in this design. |
| NSX Project | Required | The Supervisor's NSX Project. The **Default** project can be used. |
| VPC Connectivity Profile | Required | Points to the CTGW, External IP Block, Private Transit Gateway IP Block and Edge Cluster. Turn on **North-South Services** and **Default Outbound NAT** (Auto-SNAT) for the Supervisor. |
| Default Outbound NAT IP Block | Optional | A preferred External IP Block for Auto-SNAT, if your design needs one. Otherwise the profile's External IP Block is used. |
| VPC Service Profile | Required | Pick one, or use the default, for the DHCP and subnet settings you need. |

### 3.4. Load Balancer Network Requirements

| Item | Need | What is needed |
|------|------|----------------|
| Load balancer | Required | The built-in **NSX Edge VPC Load Balancer** for Layer 4 services, or **VMware Avi Load Balancer** integrated before you turn on the Supervisor. |
| VIP allocation and reachability | Required | API and workload VIPs come from the External IP Block. Clients can reach the VIPs, and the load balancer can reach the backends. |
| Built-in NSX Edge VPC Load Balancer | Conditional | Size the Edge Cluster for the number of load balancers and the traffic you expect. |
| Avi integration | Conditional | Register the Avi Controller with NSX and turn on **VPC mode** in the Avi NSX Cloud **before** you turn on the Supervisor. Check your license and version support. |
| Avi Controller IPs | Conditional | 1 management IP for a single Controller, or 3 node IPs plus 1 cluster VIP for a three-node cluster. |
| Avi Service Engine management | Conditional | Enough management IPs for the Service Engine Group. The Service Engines must reach the Controllers. |
| Avi Service Engine data | Conditional | Service Engine data traffic uses the VPC Services subnet. NSX VPC hands out external VIPs from the External IP Block. |
| Load balancer high availability | Recommended | Size the built-in or Avi load balancer for production availability and the traffic you expect. |

### 3.5. IP Addressing Requirements Summary

| Network / IP pool | How much | Scope |
|-------------------|----------|-------|
| Supervisor management network | 5 IPs in a row | Per Supervisor |
| Supervisor workload network | 1 IP per control plane VM, plus spare for rolling replacement | Supervisor system VPC |
| NSX Edge management network | 1 IP per Edge node | Per Edge node |
| NSX host TEP network | 1 IP per configured host TEP | Per ESX host |
| NSX Edge TEP network | 1 IP per configured Edge TEP; plan for 2 TEPs per Edge | Per Edge node |
| Tier-0 external uplink network | Room for Tier-0 uplinks, upstream router IPs and an HA VIP if used | Per uplink VLAN |
| Tier-0 external interface IPs | 1 IP per Edge node per uplink network, plus 1 HA VIP if used | Per uplink VLAN |
| External IP Block | Separate prefix routed through the Tier-0; sized for VIPs, NAT and public subnets | Per VPC Connectivity Profile |
| Private Transit Gateway IP Block | /26 or larger (default `172.31.0.0/16`) | Per Transit Gateway |
| Private VPC CIDR | /25 or larger (default `172.30.0.0/16`) | Per VPC |
| Supervisor Kubernetes Services CIDR | Unique, non-overlapping private /16 | Per Supervisor |
| Supervisor API VIP | 1 VIP from the External IP Block | Per Supervisor |
| VPC default outbound SNAT IP | 1 IP from an External IP Block when Default Outbound NAT is on | Per VPC |
| VKS cluster API VIP | 1 VIP from the External IP Block | Per VKS cluster |
| VKS control plane and worker IPs | 1 IP per node interface, plus spare for scaling and rolling upgrades | Per VKS cluster |
| VKS Pod CIDR | Sized for the CNI and pod count; no overlap with the Services CIDR or networks the cluster must reach | Per VKS cluster |
| VKS Services CIDR | Sized for `ClusterIP` services; no overlap with the Pod CIDR or networks the cluster must reach | Per VKS cluster |
| Kubernetes LoadBalancer VIPs | Typically 1 VIP from the External IP Block per exposed `LoadBalancer` service | Per LoadBalancer service |
| Avi Controller management IPs | 1 standalone, or 3 node IPs plus 1 cluster VIP | Per Avi deployment |
| Avi Service Engine data subnet | /26 inside the Supervisor Private VPC CIDR | Supervisor VPC with Avi |
| Avi Service Engine management IPs | 1 IP per Service Engine; size for the peak count | Per SE management subnet |

---

## 4. Choose the Default or a Dedicated Transit Gateway

In VCF 9.1.1 you can build centralized NSX VPC networking in two ways:

- **Default:** reuse the existing **Default Transit Gateway** and **default VPC Connectivity Profile**, and let the guided wizard build the rest. See [Chapter 5](#5-configure-centralized-connectivity-with-the-default-transit-gateway).
- **Dedicated:** build each part yourself from the vSphere Client and NSX Manager menus, including a **dedicated Centralized Transit Gateway** and its **own VPC Connectivity Profile**. See [Chapter 6](#6-configure-centralized-connectivity-with-a-dedicated-transit-gateway).

Both give the Supervisor everything it needs: NSX Edges, Edge Cluster, Tier-0, external routing, Centralized External Connection, IP blocks, transit gateway and VPC network services. They differ in **how** you build them, **who owns** the resources, how **flexible** they are, and how you **tear them down**. For the full side-by-side comparison, see [Chapter 10 of the detailed guide](./Readme-Detailed.md#10-default-and-dedicated-transit-gateway-architectures).

| Item | Default (Chapter 5) | Dedicated (Chapter 6) |
|------|---------------------|-----------------------|
| How you configure it | *Setup Network Connectivity* wizard | Separate vSphere Client and NSX Manager menus |
| Transit gateway | `Default Transit Gateway` (existing) | `Centralized TGW` (new, ID `mgmt-vpc-centralized-tgw`) |
| VPC Connectivity Profile | `default` (existing) | `mgmt-vpc-centralized` (new) |
| Edges, Tier-0, BGP, external connection | Built by the wizard | Built one at a time, or reused |
| Complexity | Lower | Higher |
| Cleanup | **Reset** the default gateway and profile | **Delete** the dedicated gateway and profile |

> The lab Supervisor runs on the **dedicated** build. The as-built reports in [Chapter 9](#9-as-built-configuration-reports) show it.

### 4.1. Which One to Use

| Situation | Default | Dedicated |
|-----------|---------|-----------|
| First VCF deployment | **Recommended** | Supported |
| Standard networking design | **Recommended** | Supported |
| New (greenfield) environment | **Recommended** | Supported |
| Lab or proof of concept | Recommended | Recommended |
| Existing VCF infrastructure | Supported | **Recommended** |
| Custom networking design | Supported | **Recommended** |
| You need a dedicated transit gateway | Not applicable | **Recommended** |
| You need a dedicated connectivity profile | Not applicable | **Recommended** |
| You want fine-grained control | Supported through the individual menus | **Recommended** |
| You want to manage gateway and profile on their own | Limited | **Recommended** |
| Script-based deployment | Supported | Supported |
| Infrastructure as Code | Depends on the tooling | Depends on the tooling |
| Repeatable Supervisor deployments | Supported | **Recommended** |
| Controlled teardown | Reset the configuration | Delete the dedicated resources |

---

## 5. Configure Centralized Connectivity with the Default Transit Gateway

The *Setup Network Connectivity* wizard in the vSphere Client builds the centralized NSX VPC network for you. It deploys the NSX Edge Cluster and appliances, the Tier-0 Gateway, external routing and the Centralized External Connection, and connects them to the Default Transit Gateway and VPC Connectivity Profile.

**Best for:** first deployments, new environments and standard VCF 9.1.1 networking that uses the Default Transit Gateway.

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | External and Private IP Blocks | Create the External IP Block and the Private Transit Gateway IP Block. |
| 2 | Setup Network Connectivity | Run the guided wizard with the Default Transit Gateway: |
| | – Transit Gateway Connectivity | Pick the Centralized connection type. |
| | – NSX Edge Cluster | Set Edge size, placement, management and transport networking. |
| | – Workload Domain Connectivity | Set the Tier-0 Gateway, external interfaces, BGP and BFD. |
| | – VPC Network Configuration | Pick the IP blocks you created in step 1. |
| | – Review and Deploy | Check the settings and start the deployment. |
| 3 | After deployment | Review the default VPC Connectivity Profile and set its network services. |
| 4 | Check | Check Edge health, routing, links between parts, and readiness. |

### 5.1. Configure External and Private IP Blocks

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → IP Blocks → Add IP Address Block
```

#### 5.1.1. Configure the External IP Block

| Setting | Value |
|---------|-------|
| IP block type | VPC External IP Block |
| Action | Create new |
| Name | `mgmt-vpc-external` |
| Visibility | External |
| CIDR | `10.55.16.0/20` |

#### 5.1.2. Configure the Private Transit Gateway IP Block

| Setting | Value |
|---------|-------|
| IP block type | Private – Transit Gateway IP Block |
| Action | Create new |
| Name | `mgmt-vpc-private-trgw` |
| Visibility | Private |
| CIDR | `172.21.0.0/16` |

### 5.2. Setup Network Connectivity – Guided Workflow

**Where to click in the vSphere Client:**

```
Inventory → Hosts and Clusters
Hosts and Clusters → mgmt-vcsa.platformlab.vcf → Networks → Transit Gateways → Setup Network Connectivity
```

#### 5.2.1. Transit Gateway Connectivity

| Setting | Value |
|---------|-------|
| Gateway name | `Default Transit Gateway` |
| Network span | Default Span |
| Gateway connectivity | Centralized |
| Connection type | Centralized Connection |

#### 5.2.2. NSX Edge Appliance Sizing

The lab uses **Large**.

| Size | vCPU | Memory | Disk | Best for |
|------|------|--------|------|----------|
| Small | 2 | 4 GB | 200 GB | Small setups with little traffic. |
| Medium | 4 | 8 GB | 200 GB | Medium setups that need Layer 2 to Layer 4 services. |
| **Large** | **8** | **32 GB** | **200 GB** | Larger setups with more traffic and more network services. |
| Extra Large | 16 | 64 GB | 200 GB | Setups that need advanced NSX services and more processing power. |

#### 5.2.3. Configure the NSX Edge Cluster

| Setting | Value |
|---------|-------|
| Edge Cluster name | `mgmt-nsx-eg-cl01` |
| Node size | Large |
| Number of Edge appliances | 2 |
| Tunnel endpoint MTU | 9000 |
| vSphere cluster | `platformlab-cl01` |
| vCPU per appliance | 8 |
| Memory per appliance | 32 GB |
| Total vCPU | 16 |
| Total memory | 64 GB |

#### 5.2.4. Configure the First NSX Edge Appliance

| Setting | Value |
|---------|-------|
| Node name (FQDN) | `mgmt-nsx-eg01.platformlab.vcf` |
| vSphere cluster | `platformlab-cl01` |
| Resource pool | As your placement needs require |
| Host group affinity | No |
| Datastore | `platformlab-cl01-ds-vsan01` |
| Node size | Large |
| **Management network** | |
| IP address type | IPv4 only |
| IP assignment | Static |
| Management CIDR | `192.168.200.45/24` |
| Default gateway | `192.168.200.1` |
| Port group | `SDDC-DPortGroup-VM-Mgmt` |
| **Transport network** | |
| TEP VLAN | 204 |
| TEP IP address type | IPv4 |
| TEP IP assignment | IP Pool |
| TEP IP pool | `platformlab-cl01-tep01` |
| Tunnel endpoint MTU | 9000 |

**Edge uplink mapping**

Give each Edge uplink a different active and standby physical NIC, so one NIC failure does not cut both uplinks.

| Uplink | Edge interface | Active NIC | Standby NIC |
|--------|----------------|------------|-------------|
| uplink-1 | fp-eth0 | vmnic2 | vmnic3 |
| uplink-2 | fp-eth1 | vmnic3 | vmnic2 |

#### 5.2.5. Configure the Second NSX Edge Appliance

Clone the first appliance and change the name and IP.

| Setting | Value |
|---------|-------|
| Clone from | `mgmt-nsx-eg01.platformlab.vcf` |
| Node name (FQDN) | `mgmt-nsx-eg02.platformlab.vcf` |
| vSphere cluster | `platformlab-cl01` |
| Host group affinity | No |
| Datastore | `platformlab-cl01-ds-vsan01` |
| Node size | Large |
| **Management network** | |
| IP address type | IPv4 only |
| IP assignment | Static |
| Management CIDR | `192.168.200.46/24` |
| Default gateway | `192.168.200.1` |
| Port group | `SDDC-DPortGroup-VM-Mgmt` |
| **Transport network** | |
| TEP VLAN | 204 (check before you deploy) |
| TEP IP address type | IPv4 |
| TEP IP assignment | IP Pool |
| TEP IP pool | `platformlab-cl01-tep01` |
| Tunnel endpoint MTU | 9000 |

#### 5.2.6. Configure NSX Edge Appliance Credentials

Turn off automatic password generation if you want to set and manage the Edge passwords yourself.

| Setting | Value |
|---------|-------|
| Auto-generate passwords | Off |
| Password setting | Set passwords |
| Root password | *[stored securely]* |
| Admin password | *[stored securely]* |
| Audit password | *[stored securely]* |

#### 5.2.7. Workload Domain Connectivity – Tier-0 Gateway

The Tier-0 Gateway routes traffic between the Centralized Transit Gateway and the physical network.

| Setting | Value |
|---------|-------|
| Tier-0 Gateway name | `T0-MGMT` |
| NSX Edge Cluster | `mgmt-nsx-eg-cl01` |
| HA mode | Active/Standby |
| External routing | BGP |
| BGP | On |
| Local BGP AS number | 65033 |
| Number of Edge nodes | 2 |
| Uplinks per node | 1 |

The Tier-0 carries routes for the external VPC prefixes, the Supervisor and VKS API endpoints, load balancer VIPs and NAT addresses.

#### 5.2.8. Configure Tier-0 External Uplinks and BGP

Set up one external interface per Edge on VLAN 206, both pointing to the same upstream BGP peer.

| Setting | NSX Edge 01 | NSX Edge 02 |
|---------|-------------|-------------|
| Edge node | `mgmt-nsx-eg01` | `mgmt-nsx-eg02` |
| Gateway uplink | Uplink 1 | Uplink 1 |
| Interface VLAN | 206 | 206 |
| Interface CIDR | `192.168.206.11/24` | `192.168.206.12/24` |
| BGP peer IP | `192.168.206.1` | `192.168.206.1` |
| Local BGP AS number | 65033 | 65033 |
| Remote BGP AS number | 65035 | 65035 |
| Interface MTU | 9000 | 9000 |
| BFD | On | Taken from the shared peer |
| BGP authentication | Not set | Taken from the shared peer |

When both Edges use the **same** BGP peer IP, the wizard shares one peer setting. The BFD, remote AS and password set for the first uplink are reused for the second Edge.

**Optional second uplinks (not deployed in the lab)**

Kept here for future growth:

| Setting | NSX Edge 01 | NSX Edge 02 |
|---------|-------------|-------------|
| Gateway uplink | Uplink 2 | Uplink 2 |
| Status | Not set up | Not set up |
| Interface VLAN | 207 | 207 |
| Interface CIDR | `192.168.207.11/24` | `192.168.207.12/24` |
| BGP peer IP | `192.168.207.1` | `192.168.207.1` |
| Local BGP AS number | 65033 | 65033 |
| Remote BGP AS number | 65035 | 65035 |
| Interface MTU | 9000 | 9000 |
| BFD | On | Taken from the shared peer |

Add more uplinks if you need more physical redundancy or routing availability in production.

#### 5.2.9. VPC Network Configuration

Pick the IP blocks you created in [5.1](#51-configure-external-and-private-ip-blocks).

| Setting | Value |
|---------|-------|
| External IP Block | Use existing |
| VPC External IP Block | `mgmt-vpc-external` |
| Visibility | External |
| CIDR | `10.55.16.0/20` |
| Private TGW IP Block | Use existing |
| Private – Transit Gateway IP Block | `mgmt-vpc-private-trgw` |
| Visibility | Private |
| CIDR | `172.21.0.0/16` |

#### 5.2.10. Review and Deploy

Check every setting, then deploy.

| Setting | Value |
|---------|-------|
| **Transit Gateway Connectivity** | |
| Transit gateway | `Default Transit Gateway` |
| Gateway connectivity | Centralized |
| Network span | Default Span |
| Connection type | Centralized Connection |
| **NSX Edge Cluster** | |
| Edge Cluster name | `mgmt-nsx-eg-cl01` |
| Number of Edge appliances | 2 |
| Node size | Large |
| Tunnel endpoint MTU | 9000 |
| Management network | `SDDC-DPortGroup-VM-Mgmt` |
| Edge 01 management IP | `192.168.200.45/24` |
| Edge 02 management IP | `192.168.200.46/24` |
| TEP IP pool | `platformlab-cl01-tep01` |
| **Workload Domain Connectivity** | |
| Tier-0 Gateway | `T0-MGMT` |
| Tier-0 HA mode | Active/Standby |
| BGP | On |
| Local BGP AS number | 65033 |
| Remote BGP AS number | 65035 |
| External uplink VLAN | 206 |
| Edge 01 external interface | `192.168.206.11/24` |
| Edge 02 external interface | `192.168.206.12/24` |
| Upstream BGP peer | `192.168.206.1` |
| BFD | On |
| **VPC Network Configuration** | |
| External IP Block | `mgmt-vpc-external` |
| External IP Block CIDR | `10.55.16.0/20` |
| Private Transit Gateway IP Block | `mgmt-vpc-private-trgw` |
| Private Transit Gateway IP Block CIDR | `172.21.0.0/16` |

### 5.3. Post-Deployment Infrastructure Validation

When the wizard finishes, review the **default VPC Connectivity Profile**: check the IP blocks and Edge Cluster, and turn on **North-South Services** and **Default Outbound NAT** (using `mgmt-vpc-external` for NAT). Then check everything **before** you turn on the Supervisor.

| Part | What to check |
|------|---------------|
| NSX host preparation | All ESX hosts in use are prepared for NSX. |
| NSX Edge Cluster | Deployed, registered, healthy and with enough capacity. |
| NSX Edge appliances | Size, placement, management connectivity and readiness. |
| Edge transport networking | TEP IPs assigned, transport zones linked, tunnels up. |
| Edge uplinks | Uplink mapping, VLANs and physical redundancy. |
| Physical network MTU | Same MTU on the VDS, host TEPs, Edge TEPs and uplinks. |
| Tier-0 Gateway | Realized, linked to the Edge Cluster, correct HA mode. |
| Tier-0 external interfaces | Addresses, VLANs and reachability. |
| BGP | Sessions up, correct AS numbers, routes exchanged. |
| BFD | Sessions up and detecting failures, where used. |
| Route advertisement | External VPC prefixes are advertised upstream. |
| Upstream routes | Needed default or specific routes exist, and the return path works. |
| Centralized External Connection | Exists and points to the right Tier-0. |
| Centralized Transit Gateway | Type, HA mode, Edge Cluster and external attachment. |
| External IP Block | CIDR, free capacity, routing and links. |
| Private Transit Gateway IP Block | CIDR, free capacity and link to the profile. |
| NSX Project | Resources are available in the project. |
| Network span | The workload infrastructure is inside the span. |
| Default VPC Connectivity Profile | Transit gateway, IP blocks, Edge Cluster and services. |
| North-South Services | The gateway services you need are on. |
| Default Outbound NAT | SNAT is on and uses the right External IP Block. |
| Load balancing | The chosen NSX or Avi load balancer is ready. |
| Resource realization | Every network resource shows as realized. |
| Health | No critical alarms or errors. |
| Ready to go | All Supervisor prerequisites are met. |

### 5.4. Deployment Screen Captures and Visual Configuration Reference

See [8.1](#81-network-connectivity---guided-workflow) for screenshots of each wizard page.

---

## 6. Configure Centralized Connectivity with a Dedicated Transit Gateway

This approach uses the separate vSphere Client and NSX Manager menus to build each part of the centralized NSX VPC network yourself. Compared with the guided wizard in [Chapter 5](#5-configure-centralized-connectivity-with-the-default-transit-gateway), it gives you full control over placement, Edges, transport networking, routing, transit gateway links and VPC network services.

**Best for:** existing VCF environments, advanced designs, dedicated resources, changing an existing setup, and troubleshooting.

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | External and Private IP Blocks | Create the External IP Block and the Private Transit Gateway IP Block. |
| 2 | Edge TEP IP pool | Create or reuse an IP pool for Edge tunnel endpoints. |
| 3 | Edge uplink port groups | Create two VLAN trunk port groups for the Edges. |
| 4 | NSX Edge Cluster | Deploy the Edge Cluster and its appliances. |
| 5 | Tier-0 Gateway and routing | Set up the Tier-0, external interfaces, BGP and BFD. |
| 6 | Centralized External Connection | Create a connection that points to the Tier-0 and the External IP Block. |
| 7 | NSX Project and network span | Check the resources are available in the project. |
| 8 | Centralized Transit Gateway | Create the dedicated transit gateway and link the Edge Cluster and external connection. |
| 9 | VPC Connectivity Profile | Link the transit gateway, IP blocks and Edge Cluster. Turn on North-South Services and Default Outbound NAT. |
| 10 | Check | Check health, realization, routing, network services and readiness. |

### 6.1. Configure External and Private IP Blocks

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → IP Blocks → Add IP Address Block
```

#### 6.1.1. Configure the External IP Block

| Setting | Value |
|---------|-------|
| IP block type | VPC External IP Block |
| Name | `mgmt-vpc-external` |
| Visibility | External |
| CIDR | `10.55.16.0/20` |

#### 6.1.2. Configure the Private Transit Gateway IP Block

| Setting | Value |
|---------|-------|
| IP block type | Private – Transit Gateway IP Block |
| Name | `mgmt-vpc-private-trgw` |
| Visibility | Private |
| CIDR | `172.21.0.0/16` |

### 6.2. Configure the Edge TEP IP Address Pool

**Where to click in NSX Manager:**

```
Networking → IP Address Pools → Add IP Address Pool
```

Create a new IP pool for Edge tunnel endpoints, or reuse an existing TEP pool that has enough free addresses. Plan **two TEP addresses per Edge**. The lab reuses the host TEP pool `platformlab-cl01-tep01` on VLAN 204.

### 6.3. Configure Edge Uplink Distributed Port Groups

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → platformlab-cl01-vds01 → Distributed Port Group → New Distributed Port Group
```

#### 6.3.1. Distributed Port Group Configuration

| Setting | Value |
|---------|-------|
| Distributed switch | `platformlab-cl01-vds01` |
| Port group 01 | `platformlab-cl01-vds01-pg-edge-uplink1` |
| Port group 02 | `platformlab-cl01-vds01-pg-edge-uplink2` |
| VLAN type | VLAN trunking |
| VLANs carried | 204 (TEP) and 206 (external uplink) |
| Port binding | Static binding |
| Port allocation | Elastic |
| Starting port count | 8 |
| VDS MTU | 9000 |

#### 6.3.2. Edge Uplink Teaming Configuration

Make a **different** VDS uplink active on each port group, with the other as standby.

| Edge uplink | Edge interface | Active uplink | Standby uplink |
|-------------|----------------|---------------|----------------|
| Edge uplink 01 | fp-eth0 | uplink0 | uplink1 |
| Edge uplink 02 | fp-eth1 | uplink1 | uplink0 |

### 6.4. Deploy the NSX Edge Cluster

**Where to click in the vSphere Client:**

```
Inventory → Hosts and Clusters
Hosts and Clusters → mgmt-vcsa.platformlab.vcf → Configure → Networking → Edge Clusters → Add Cluster
```

#### 6.4.1. NSX Edge Cluster Configuration

| Setting | Value |
|---------|-------|
| Edge Cluster name | `mgmt-nsx-eg-cl01` |
| Node size | Large |
| Number of Edge appliances | 2 |
| vSphere cluster | `platformlab-cl01` |
| Datastore | `platformlab-cl01-ds-vsan01` |
| Management network | `SDDC-DPortGroup-VM-Mgmt` |
| Management gateway | `192.168.200.1` |
| TEP VLAN | 204 |
| TEP IP pool | `platformlab-cl01-tep01` |
| Tunnel endpoint MTU | 9000 |

#### 6.4.2. NSX Edge Appliance Configuration

| Setting | NSX Edge 01 | NSX Edge 02 |
|---------|-------------|-------------|
| Node name | `mgmt-nsx-eg01` | `mgmt-nsx-eg02` |
| Node FQDN | `mgmt-nsx-eg01.platformlab.vcf` | `mgmt-nsx-eg02.platformlab.vcf` |
| Management CIDR | `192.168.200.45/24` | `192.168.200.46/24` |
| Node size | Large | Large |
| IP assignment | Static | Static |
| Host group affinity | No | No |
| Data interface fp-eth0 | `platformlab-cl01-vds01-pg-edge-uplink1` | `platformlab-cl01-vds01-pg-edge-uplink1` |
| Data interface fp-eth1 | `platformlab-cl01-vds01-pg-edge-uplink2` | `platformlab-cl01-vds01-pg-edge-uplink2` |

### 6.5. Configure the Tier-0 Gateway and External Routing

**Where to click in NSX Manager:**

```
Networking → Tier-0 Gateways → Add Gateway
```

The Tier-0 Gateway connects the centralized NSX VPC network to the physical network.

#### 6.5.1. Tier-0 Gateway Configuration

| Setting | Value |
|---------|-------|
| Tier-0 Gateway name | `T0-MGMT` |
| NSX Edge Cluster | `mgmt-nsx-eg-cl01` |
| HA mode | Active/Standby |
| External routing | BGP |
| Local BGP AS number | 65033 |
| BGP | On |

#### 6.5.2. Tier-0 External Interfaces and BGP Configuration

Both interfaces sit on the NSX VLAN segment `mgmt-nsx-eg-uplink-vlan206`.

| Setting | NSX Edge 01 | NSX Edge 02 |
|---------|-------------|-------------|
| Edge node | `mgmt-nsx-eg01` | `mgmt-nsx-eg02` |
| External interface | `edge1-uplink` | `edge2-uplink` |
| External uplink VLAN | 206 | 206 |
| Interface CIDR | `192.168.206.11/24` | `192.168.206.12/24` |
| Local BGP AS number | 65033 | 65033 |
| Upstream BGP peer | `192.168.206.1` | `192.168.206.1` |
| Remote BGP AS number | 65035 | 65035 |
| Interface MTU | 9000 | 9000 |
| BFD | On | On |

> For return traffic to work, the Tier-0 must **redistribute** the transit gateway routes so the upstream router learns the External IP Block (`10.55.16.0/20`).

### 6.6. Configure the Centralized External Connection

**Where to click in the vSphere Client:**

```
Inventory → Hosts and Clusters
Hosts and Clusters → mgmt-vcsa.platformlab.vcf → Configure → Networking → External Connections → Add External Connection
```

The Centralized External Connection links the Centralized Transit Gateway to the upstream routing (the Tier-0).

| Setting | Value |
|---------|-------|
| Connection type | Centralized Connection |
| Connection name | Per your naming rules (lab: `T0-MGMT`) |
| Tier-0 Gateway | `T0-MGMT` |
| External IP Block | `mgmt-vpc-external` |
| External IP Block CIDR | `10.55.16.0/20` |
| External network advertisement | External IP Block prefixes |
| Private network advertisement | Off |

### 6.7. Configure the NSX Project and Network Span

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Project Configuration
```

Check that the NSX Project can use the Edge Cluster, the Tier-0 and the IP blocks. If you use a custom project, make these resources available to it.

| Setting | Value |
|---------|-------|
| NSX Project | Default |
| Network span | Default Span |
| NSX Edge Cluster | `mgmt-nsx-eg-cl01` |
| Upstream gateway | `T0-MGMT` |
| External IP Block | `mgmt-vpc-external` |
| Private TGW IP Block | `mgmt-vpc-private-trgw` |

### 6.8. Configure the Centralized Transit Gateway (CTGW)

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Networks → Transit Gateways
```

#### 6.8.1. Transit Gateway Configuration

| Setting | Value |
|---------|-------|
| Transit gateway name | `Centralized TGW` |
| Transit gateway ID | `mgmt-vpc-centralized-tgw` |
| Action | Create new (dedicated) |
| Gateway connectivity | Centralized |
| Network span | Default Span |
| NSX Project | Default |
| NSX Edge Cluster | `mgmt-nsx-eg-cl01` |
| HA mode | Active/Standby |
| External connection type | Centralized Connection |
| Upstream Tier-0 Gateway | `T0-MGMT` |

#### 6.8.2. Associate the Centralized External Connection

Attach the Centralized External Connection from [6.6](#66-configure-the-centralized-external-connection) to `Centralized TGW`.

### 6.9. Configure the Centralized VPC Connectivity Profile

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → Connectivity Profiles → Add VPC Connectivity Profile
```

#### 6.9.1. VPC Connectivity Profile Configuration

| Setting | Value |
|---------|-------|
| Profile name | `mgmt-vpc-centralized` |
| NSX Project | Default |
| Transit gateway | `Centralized TGW` |
| Transit gateway connectivity | Centralized |
| External IP Block | `mgmt-vpc-external` |
| External IP Block CIDR | `10.55.16.0/20` |
| Private – Transit Gateway IP Block | `mgmt-vpc-private-trgw` |
| Private Transit Gateway IP Block CIDR | `172.21.0.0/16` |
| **VPC Service Gateway** | |
| NSX Edge Cluster | `mgmt-nsx-eg-cl01` |
| North-South Services | On |
| Default Outbound NAT | On |
| External IP Block for Default Outbound NAT | `mgmt-vpc-external` |
| Built-in load balancing | Per your load balancer choice (lab: NSX Edge LB) |

#### 6.9.2. VPC Network Services – Configuration Overview

| Service | What it does |
|---------|--------------|
| North-South Services | Turns on the VPC Service Gateway and its central services, such as the gateway firewall and NAT. |
| Default Outbound NAT | Lets private VPC workloads reach the outside by translating their source address (SNAT). |
| External IP Block for NAT | The External IP Block that supplies the SNAT addresses. |
| Built-in load balancing | NSX load balancing on the Edge Cluster, when you pick it as the Supervisor load balancer. |

### 6.10. Post-Deployment Infrastructure Validation

Check everything **before** you turn on the Supervisor.

| Part | What to check |
|------|---------------|
| External and Private IP Blocks | CIDRs, visibility, free capacity and links. |
| Edge TEP IP pool | Free addresses, subnet and TEP allocation. |
| Edge uplink port groups | VLAN trunking, uplink teaming and MTU. |
| NSX Edge appliances | Deployed, management connectivity, transport node health. |
| NSX Edge Cluster | Members, health and capacity. |
| Tier-0 Gateway | Realized, linked to the Edges, correct HA mode. |
| Tier-0 external interfaces | Addresses, VLANs and reachability. |
| BGP and BFD | Neighbors up, routes exchanged, failure detection working. |
| External route advertisement | The upstream network can reach the External IP Block. |
| Centralized External Connection | Linked to the right Tier-0. |
| NSX Project and network span | Resources available and in scope. |
| Centralized Transit Gateway | Type, Edge Cluster, HA mode and external attachment. |
| VPC Connectivity Profile | Gateway, IP blocks, Edge Cluster and service settings. |
| North-South Services | The VPC Service Gateway is set up as needed. |
| Default Outbound NAT | SNAT is on and uses the right External IP Block. |
| Load balancing | The chosen NSX or Avi load balancer is ready. |
| Resource realization | Every network resource shows as realized. |
| Ready to go | All Supervisor prerequisites are met. |

### 6.11. Deployment Screen Captures and Visual Configuration Reference

See [8.2](#82-network-connectivity---individual-configuration) for screenshots.

---

## 7. Enable the Supervisor in the vSphere Client

This uses the vSphere Client to turn on a Supervisor with **VCF Networking with VPC**, on top of the centralized NSX VPC network you built in [Chapter 5](#5-configure-centralized-connectivity-with-the-default-transit-gateway) or [Chapter 6](#6-configure-centralized-connectivity-with-a-dedicated-transit-gateway).

**Before you start:** every centralized NSX VPC networking part must be deployed, set up and checked.

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | Create a vSphere Zone | Create a zone and link it to the datacenter and cluster. |
| 2 | Configure the Supervisor | Set the location, storage, management network, workload network and advanced settings. |
| 3 | Export the configuration | Save the settings for records, consistency and future use. |
| 4 | Review and activate | Check all settings, then start the deployment. |

### 7.1. Create a vSphere Zone

A **vSphere Zone** marks out where the Supervisor and its workloads can run. Create one and link it to the cluster.

**Where to click in the vSphere Client:**

```
Inventory → mgmt-vcsa.platformlab.vcf → Configure
Inventory → mgmt-vcsa.platformlab.vcf → Configure → vSphere Zones → Add new vSphere Zone
```

| Setting | Value |
|---------|-------|
| Zone name | `lab-zone-01` |
| Datacenter | `platformlab-dc01` |
| Cluster | `platformlab-cl01` |

### 7.2. Configure the Supervisor

**Where to click in the vSphere Client:**

```
mgmt-vcsa.platformlab.vcf → Supervisor Management → Activate Supervisor
```

The wizard has these pages:

| Step | Page | What to do |
|------|------|-----------|
| 1 | vCenter Server and Network | Pick the vCenter Server and choose VCF Networking with VPC. |
| 2 | Supervisor Location | Name the Supervisor and pick the vSphere Zone. |
| 3 | Storage | Pick storage policies for the control plane, ephemeral disks and image cache. |
| 4 | Management Network | Set the network, static IP range, gateway, DNS servers, search domains and NTP servers. |
| 5 | Workload Network | Pick the NSX Project and the centralized VPC Connectivity Profile. Set the private VPC CIDR and the Service CIDR. |
| 6 | Advanced Settings | Set the control plane size, API server DNS name and configuration export. |
| 7 | Ready to Complete | Check everything, then start the deployment. |

#### 7.2.1. vCenter Server and Network

| Setting | Value |
|---------|-------|
| vCenter Server | `mgmt-vcsa.platformlab.vcf` |
| Networking | VCF Networking with VPC (recommended) |

#### 7.2.2. Supervisor Location

Name the Supervisor and pick the zone you created in [7.1](#71-create-a-vsphere-zone).

| Setting | Value |
|---------|-------|
| Deployment type | vSphere Zone deployment |
| Supervisor name | `lab-supervisor` |
| Datacenter | `platformlab-dc01` |
| vSphere Zone | `lab-zone-01` |
| Control plane high availability | On (3 control plane VMs) |

#### 7.2.3. Storage

| Setting | Value |
|---------|-------|
| Control plane storage policy | vSAN Default Storage Policy |
| Ephemeral disks storage policy | vSAN Default Storage Policy |
| Image cache storage policy | vSAN Default Storage Policy |

#### 7.2.4. Management Network

Set up the network the Supervisor control plane VMs use for management.

| Setting | Value |
|---------|-------|
| IP assignment | Static |
| vSphere Zone | `lab-zone-01` |
| Management network | `SDDC-DPortGroup-VM-Mgmt` |
| IP range | `192.168.200.111` – `192.168.200.115` |
| Subnet mask | `255.255.255.0` |
| Default gateway | `192.168.200.1` |
| DNS servers | `192.168.200.7`, `192.168.200.8` |
| DNS search domain | `platformlab.vcf` |
| NTP servers | `192.168.200.7`, `192.168.200.8` |

#### 7.2.5. Workload Network

Pick the NSX Project and the centralized VPC Connectivity Profile. The wizard then shows the IP blocks linked to that profile.

| Setting | Value |
|---------|-------|
| NSX Project | Default |
| VPC Connectivity Profile | `mgmt-vpc-centralized` |
| External IP Block | `mgmt-vpc-external` (`10.55.16.0/20`) |
| Private Transit Gateway IP Block | `mgmt-vpc-private-trgw` (`172.21.0.0/16`) |
| Private VPC CIDR | `172.30.0.0/16` |
| Service CIDR | `10.199.0.0/16` |
| DNS servers | `192.168.200.7`, `192.168.200.8` |
| NTP servers | `192.168.200.7`, `192.168.200.8` |

> If you built the network with the **default transit gateway** ([Chapter 5](#5-configure-centralized-connectivity-with-the-default-transit-gateway)), pick the `default` VPC Connectivity Profile here instead.

The private VPC CIDR, the Service CIDR and the External IP Block must **not overlap** each other.

#### 7.2.6. Advanced Settings

| Setting | Value |
|---------|-------|
| Control plane size | Medium |
| CPU | 8 vCPU |
| Memory | 24 GB |
| Storage | 48 GB |
| API server DNS name | `supervisor.platformlab.vcf` |
| Export configuration | On |

**Control plane sizes you can choose:**

| Size | vCPU | Memory | Storage |
|------|------|--------|---------|
| Small | 4 | 16 GB | 48 GB |
| Medium | 8 | 24 GB | 48 GB |
| Large | 16 | 32 GB | 48 GB |
| XLarge | 32 | 64 GB | 48 GB |

### 7.3. Export Deployment Configuration

Turn on **Export Configuration** in the wizard and keep the file once it is ready.

The exported file is useful for documentation, keeping deployments the same, automation, troubleshooting, and building future Supervisors. This lab's export is in [`wcp-config-lab-supervisor-nsx-vpc-centralized/`](./wcp-config-lab-supervisor-nsx-vpc-centralized/).

### 7.4. Review and Activate the Supervisor

On the **Ready to Complete** page, check every setting before you start the deployment.

| Setting | Value |
|---------|-------|
| **vCenter Server and Network** | |
| vCenter Server | `mgmt-vcsa.platformlab.vcf` |
| Networking | VCF Networking with VPC |
| **Supervisor Location** | |
| Supervisor name | `lab-supervisor` |
| Datacenter | `platformlab-dc01` |
| vSphere Zone | `lab-zone-01` |
| vSphere cluster | `platformlab-cl01` |
| Control plane high availability | On |
| **Storage** | |
| Control plane storage policy | vSAN Default Storage Policy |
| Ephemeral disks storage policy | vSAN Default Storage Policy |
| Image cache storage policy | vSAN Default Storage Policy |
| **Management Network** | |
| IP assignment | Static |
| Management network | `SDDC-DPortGroup-VM-Mgmt` |
| IP range | `192.168.200.111` – `192.168.200.115` |
| Subnet mask | `255.255.255.0` |
| Default gateway | `192.168.200.1` |
| DNS servers | `192.168.200.7`, `192.168.200.8` |
| DNS search domain | `platformlab.vcf` |
| NTP servers | `192.168.200.7`, `192.168.200.8` |
| **Workload Network** | |
| NSX Project | Default |
| VPC Connectivity Profile | `mgmt-vpc-centralized` |
| External IP Block | `mgmt-vpc-external` (`10.55.16.0/20`) |
| Private Transit Gateway IP Block | `mgmt-vpc-private-trgw` (`172.21.0.0/16`) |
| Private VPC CIDR | `172.30.0.0/16` |
| Service CIDR | `10.199.0.0/16` |
| DNS servers | `192.168.200.7`, `192.168.200.8` |
| NTP servers | `192.168.200.7`, `192.168.200.8` |
| **Advanced Settings** | |
| Control plane size | Medium (8 vCPU, 24 GB memory, 48 GB storage) |
| API server DNS name | `supervisor.platformlab.vcf` |
| Export configuration | On |

When everything looks right, click **Finish** to start the deployment.

### 7.5. Deployment Screen Captures and Visual Configuration Reference

See [8.3](#83-supervisor-enablement) for screenshots of each wizard page.

---

## 8. Deployment Screenshot Index

The screenshots go with the steps in Chapters 5, 6 and 7.

### 8.1. Network Connectivity - Guided Workflow

| Step | Page | Screenshot |
|------|------|------------|
| 01 | Create External IP Block | [01-add-ip-block-external.png](./screen-captures/connectivity-guided-workflow/01-add-ip-block-external.png) |
| 02 | Create Private IP Block | [02-add-ip-block-private.png](./screen-captures/connectivity-guided-workflow/02-add-ip-block-private.png) |
| 03 | Networking prerequisites | [03-network-prerequisites.png](./screen-captures/connectivity-guided-workflow/03-network-prerequisites.png) |
| 04 | Transit Gateway connectivity | [04-transit-gateway-connectivity.png](./screen-captures/connectivity-guided-workflow/04-transit-gateway-connectivity.png) |
| 05 | Edge Cluster – first node | [05-edge-cluster-first-node.png](./screen-captures/connectivity-guided-workflow/05-edge-cluster-first-node.png) |
| 06 | Edge Cluster – second node | [06-edge-cluster-second-node.png](./screen-captures/connectivity-guided-workflow/06-edge-cluster-second-node.png) |
| 07 | Edge Cluster settings | [07-edge-cluster.png](./screen-captures/connectivity-guided-workflow/07-edge-cluster.png) |
| 08 | Gateway uplinks | [08-gateways-uplinks.png](./screen-captures/connectivity-guided-workflow/08-gateways-uplinks.png) |
| 09 | Workload Domain connectivity | [09-workload-domain-connectivity.png](./screen-captures/connectivity-guided-workflow/09-workload-domain-connectivity.png) |
| 10 | Review and deploy | [10-review-and-display.png](./screen-captures/connectivity-guided-workflow/10-review-and-display.png) |
| 11 | Check – Default Transit Gateway | [11-review-default-transit-gateway.png](./screen-captures/connectivity-guided-workflow/11-review-default-transit-gateway.png) |
| 12 | Check – Edge Clusters | [12-review-edge-clusters.png](./screen-captures/connectivity-guided-workflow/12-review-edge-clusters.png) |
| 13 | Check – External Connections | [13-review-external-connections.png](./screen-captures/connectivity-guided-workflow/13-review-external-connections.png) |
| 14 | Check – VPC Connectivity Profile | [14-review-vpc-connectivity-profile.png](./screen-captures/connectivity-guided-workflow/14-review-vpc-connectivity-profile.png) |
| 15 | NSX – Default Transit Gateway | [15-nsx-default-transit-gateway.png](./screen-captures/connectivity-guided-workflow/15-nsx-default-transit-gateway.png) |

### 8.2. Network Connectivity - Individual Configuration

| Step | Page | Screenshot |
|------|------|------------|
| 01 | Create External IP Block | [01-add-ip-block-external.png](./screen-captures/connectivity-individual-configuration/01-add-ip-block-external.png) |
| 02 | Create Private IP Block | [02-add-ip-block-private.png](./screen-captures/connectivity-individual-configuration/02-add-ip-block-private.png) |
| 15 | NSX – Centralized Transit Gateway | [15-nsx-centralized-tgw.png](./screen-captures/connectivity-individual-configuration/15-nsx-centralized-tgw.png) |

### 8.3. Supervisor Enablement

| Step | Page | Screenshot |
|------|------|------------|
| 01 | Supervisor Management | [01-supervisor-management.png](./screen-captures/supervisor-enablement/01-supervisor-management.png) |
| 02 | vCenter Server and Network | [02-vcenter-server-and-network.png](./screen-captures/supervisor-enablement/02-vcenter-server-and-network.png) |
| 03 | Supervisor Location – cluster-based | [03-supervisor-location-cluster.png](./screen-captures/supervisor-enablement/03-supervisor-location-cluster.png) |
| 04 | Supervisor Location – zone-based | [04-supervisor-location-zone.png](./screen-captures/supervisor-enablement/04-supervisor-location-zone.png) |
| 05 | Storage policies | [05-storage.png](./screen-captures/supervisor-enablement/05-storage.png) |
| 06 | Management network | [06-management-network.png](./screen-captures/supervisor-enablement/06-management-network.png) |
| 07 | Workload network | [07-workload-network.png](./screen-captures/supervisor-enablement/07-workload-network.png) |
| 08 | Advanced settings | [08-advance-settings.png](./screen-captures/supervisor-enablement/08-advance-settings.png) |
| 09 | Supervisor running – vSphere | [09-lab-supervisor-enabled.png](./screen-captures/supervisor-enablement/09-lab-supervisor-enabled.png) |
| 10 | Supervisor running – NSX | [10-nsx-supervisor-enabled.png](./screen-captures/supervisor-enablement/10-nsx-supervisor-enabled.png) |
| 11 | Supervisor running – full check | [11-nsx-supervisor-enabled-all.png](./screen-captures/supervisor-enablement/11-nsx-supervisor-enabled-all.png) |

---

## 9. As-Built Configuration Reports

Reports from the lab, taken on 2026-11-25 with the scripts in [Chapter 17 of the detailed guide](./Readme-Detailed.md#17-nsx-vpc-and-supervisor-reporting-scripts). They show the **dedicated transit gateway** build.

| Report | What it found |
|--------|---------------|
| **01 – NSX Configuration**<br>[`01-nsx-configuration-report-2026-11-25-21-19-10.txt`](./24-supervisor-nsx-vpc-networking-documentation/output-2026-11-25/01-nsx-configuration-report-2026-11-25-21-19-10.txt) | NSX 9.1.1.0.25691509, transport zones, Edges, Tier-0, BGP, IP blocks, profiles, transit gateways, VPCs, NAT and load balancers.<br>Edge Cluster `mgmt-nsx-eg-cl01` had two Edges, both **NODE_READY**.<br>Tier-0 `T0-MGMT` was **Active/Standby**, with BGP to `192.168.206.1` (AS 65035) **ESTABLISHED** on both Edges, with BFD on.<br>`Centralized TGW` was **Active/Standby** on `mgmt-nsx-eg-cl01` and attached to `T0-MGMT`.<br>Profile `mgmt-vpc-centralized` had Service Gateway and Default SNAT on, using `mgmt-vpc-external`. |
| **01 – NSX Network Inventory**<br>[`01-nsx-network-inventory-2026-11-25-21-19-10.json`](./24-supervisor-nsx-vpc-networking-documentation/output-2026-11-25/01-nsx-network-inventory-2026-11-25-21-19-10.json) | Machine-readable version of report 01: the NSX objects collected, how they were collected, and any issues found. |
| **02 – VPC Configuration**<br>[`02-vpc-configuration-report-2026-11-25-21-19-23.txt`](./24-supervisor-nsx-vpc-networking-documentation/output-2026-11-25/02-vpc-configuration-report-2026-11-25-21-19-23.txt) | Subnets, DHCP, gateway services, security and the upstream transit path for each VPC.<br>Both Supervisor VPCs (`kube-system` and `vmware-system-supervisor-services-vpc`) used private CIDR `172.30.0.0/16`.<br>Both reached `Centralized TGW` through `mgmt-vpc-centralized`, and from there the upstream Tier-0 `T0-MGMT`. |
| **03 – Supervisor Configuration**<br>[`03-supervisor-configuration-report-2026-11-25-21-19-30.txt`](./24-supervisor-nsx-vpc-networking-documentation/output-2026-11-25/03-supervisor-configuration-report-2026-11-25-21-19-30.txt) | Supervisor status, control plane size and networks, zone placement, services and namespaces.<br>`lab-supervisor` was **RUNNING**, with Kubernetes **READY** at `10.55.16.4`.<br>Three MEDIUM control plane VMs were running in `lab-zone-01` on `platformlab-cl01`, with management IP `192.168.200.111`. |

**How the External IP Block was used** (from report 01):

| Address | Used for |
|---------|----------|
| `10.55.16.0` | Default outbound SNAT for the `kube-system` VPC |
| `10.55.16.1` | Default outbound SNAT for the Supervisor services VPC |
| `10.55.16.2` | Docker registry VIP (port 5000) |
| `10.55.16.3` | Kubernetes DNS VIP (port 53) |
| `10.55.16.4` | **Supervisor Kubernetes API VIP** (ports 443 and 6443) |
| `10.55.16.5` | Image proxy VIP (port 443) |

All VIPs are served by the **NSX Edge load balancer**, which spreads traffic across the three control plane VMs (`172.30.0.2`–`172.30.0.4`). This shows that SNAT and load balancer VIPs came from the External IP Block as planned.

---

## 10. References

- [Deploy a Supervisor with VPC Networking](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/supervisor-networking-with-virtual-private-clouds/deploy-a-supervisor-with-nsx-vpc.html) – how to turn on the Supervisor in the vSphere Client.
- [Requirements for Supervisor Deployment with VPC Networking](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/supervisor-networking-with-virtual-private-clouds/nsx-vpc-workflow-for-supervisor/requirements-for-supervisor-deployment-with-nsx-vpc.html) – compute, network and IP address prerequisites.
- [Supervisor Networking with VPC with a Centralized Transit Gateway](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/supervisor-networking-with-virtual-private-clouds/supervisor-architecture-with-vpc-networking.html#GUID-0cbfa382-50b3-4200-80c4-cbb1cdfb4da4-en_id-387968be-19c1-4152-f7e1-3981561e5bf7) – Supervisor architecture with centralized VPC connectivity.
- [Workflow to Activate Supervisor with VCF Networking with VPC](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/supervisor-networking-with-virtual-private-clouds/nsx-vpc-workflow-for-supervisor.html) – documentation overview.
- [Configure the Centralized Transit Gateway](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/supervisor-networking-with-virtual-private-clouds/nsx-vpc-workflow-for-supervisor/configure-the-centralized-gateway.html) – Centralized Transit Gateway setup in NSX.
- [Supervisor Networking](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/vsphere-supervisor-concepts/supervisor-architecture-and-components/supervisor-networking.html) – Supervisor networking and load balancer options.
- [Create Storage Policies for Supervisor](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/vsphere-supervisor-concepts/supervisor-storage/create-storage-policies-for-vsphere-iaas-control-plane.html) – storage policies used when turning on the Supervisor.

- [VMware Ports and Protocols](https://ports.broadcom.com/) – connectivity requirements by product and version.
- [vSphere Supervisor Ports and Protocols](https://github.com/vmware/vsphere-supervisor/blob/main/port-and-protocols.md) – Supervisor management and workload network flows.
- [VMware Configuration Maximums](https://configmax.broadcom.com/) – supported limits by product and release.
- [Broadcom Product Interoperability Matrix](https://interopmatrix.broadcom.com/Home) – supported combinations of product versions.
- [Supervisor Network Services – Networking Architecture Overview and Comparison](https://vmware.github.io/vcf-networking-encyclopedia/supervisor/)
- [Supervisor Networking Requirements](https://vmware.github.io/vcf-networking-encyclopedia/supervisor/3a-requirements/)
