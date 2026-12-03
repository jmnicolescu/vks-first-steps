<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-11-30"
description: Short guide to enabling a vSphere Supervisor with Distributed NSX VPC networking (Distributed Transit Gateway and VNA Cluster) in VCF 9.1.1 using the vSphere Client.
keywords: VCF 9.1.1, vSphere Supervisor, NSX VPC, Distributed Transit Gateway, DTGW, Virtual Network Appliance, VNA, Distributed VLAN External Connection, VKS, vSphere Zone, Terraform
lang: en
-->

# Enable a Supervisor with Distributed NSX VPC Networking

This is the short guide to enabling a **Supervisor** in VMware Cloud Foundation (VCF) 9.1.1 using **Distributed NSX VPC networking**. A **Distributed Transit Gateway (DTGW)** connects the VPCs straight to a physical VLAN on every ESX host, and a small **Virtual Network Appliance (VNA) Cluster** provides NAT and load balancing. No NSX Edge Cluster, no Tier-0 gateway and no BGP are needed.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Supervisor enablement is a prerequisite for deploying VKS clusters.

For design background, model comparisons, VNA and Avi details, prerequisites, scripts, Terraform and a glossary, see the **[detailed guide](./Readme-Detailed.md)**.

| Readme | Intake Form |
|--------|-------------|
| [Short guide](./Readme.md) · [Detailed guide](./Readme-Detailed.md) | [supervisor-nsx-distributed-planning-workbook.xlsx](https://github.com/jmnicolescu/enable-supervisor-with-distributed-nsx-vpc/raw/main/supervisor-nsx-distributed-planning-workbook.xlsx) |

## Project Overview

**Deployment objective:** Enable a vSphere Supervisor using Distributed NSX VPC networking, where a Distributed Transit Gateway connects VPCs directly to a physical VLAN and a VNA Cluster provides NAT and load balancing, with no NSX Edge Cluster, Tier-0 gateway or BGP required. The Supervisor is the platform on which you deploy and operate VMware vSphere Kubernetes Service (VKS) clusters.

**Project scope:** Three ways to reach the same configuration (the vSphere Client and NSX Manager, Bash scripts or Terraform), backed by a planning workbook, step-by-step procedures, configuration examples, validation checks and as-built reports.

| What | Where |
|------|-------|
| **Planning workbook** – one form that collects every VLAN, IP block, VNA and Supervisor value you need | [`supervisor-nsx-distributed-planning-workbook.xlsx`](https://github.com/jmnicolescu/enable-supervisor-with-distributed-nsx-vpc/raw/main/supervisor-nsx-distributed-planning-workbook.xlsx) |
| **Manual steps** – step-by-step NSX Manager and vSphere Client walkthrough with screenshots | This guide + [screen-captures](./screen-captures) |
| **Bash scripts** – build the distributed connectivity (default or dedicated Transit Gateway), create the zone, enable, verify and remove the Supervisor | [`11-nsx-vpc-distributed-default-tgw-connectivity/`](./11-nsx-vpc-distributed-default-tgw-connectivity/) · [`12-nsx-vpc-distributed-dedicated-tgw-connectivity/`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/) · [`13-supervisor-nsx-vpc-networking-enablement/`](./13-supervisor-nsx-vpc-networking-enablement/) |
| **Terraform** – the same build as Infrastructure as Code, on a cluster or on a vSphere Zone | [`terraform-nsx-vpc-distributed-dedicated-tgw-connectivity/`](./terraform-nsx-vpc-distributed-dedicated-tgw-connectivity/) · [`terraform-supervisor-nsx-vpc-networking-cluster/`](./terraform-supervisor-nsx-vpc-networking-cluster/) · [`terraform-supervisor-nsx-vpc-networking-zones/`](./terraform-supervisor-nsx-vpc-networking-zones/) |
| **Reporting scripts** – as-built reports of NSX, the VPCs and the Supervisor | [`14-supervisor-nsx-vpc-networking-documentation/`](./14-supervisor-nsx-vpc-networking-documentation/) |
| **Exported configuration** – the lab Supervisor's wizard export, ready to reuse | [`wcp-config-lab-supervisor-nsx-vpc-distributed/`](./wcp-config-lab-supervisor-nsx-vpc-distributed/) |

This short guide covers the manual path: requirements, NSX Manager and vSphere Client steps, screenshots and as-built reports. The [detailed guide](./Readme-Detailed.md) adds design background, VNA and Avi details, prerequisites, glossary, and how to use the scripts and Terraform.

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Intake Form](#2-intake-form)
3. [Supervisor Network Requirements](#3-supervisor-network-requirements)
4. [Choose a Transit Gateway Option](#4-choose-a-transit-gateway-option)
5. [Configure Distributed Connectivity with the Default Transit Gateway](#5-configure-distributed-connectivity-with-the-default-transit-gateway)
6. [Configure Distributed Connectivity with a Dedicated Transit Gateway](#6-configure-distributed-connectivity-with-a-dedicated-transit-gateway)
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

Before you start, fill in the intake form. It collects every network, NSX and Supervisor value you need to enable a Supervisor with Distributed NSX VPC networking.

**Intake form:** [supervisor-nsx-distributed-planning-workbook.xlsx](https://github.com/jmnicolescu/enable-supervisor-with-distributed-nsx-vpc/raw/main/supervisor-nsx-distributed-planning-workbook.xlsx)

The workbook has four sheets:

| Sheet | What it is for |
|-------|----------------|
| **Network Requirements** | Checklist of the network items: NSX and vCenter access, Transit Gateway option, Distributed VLAN connection, IP blocks, VNA Cluster, Transit Gateway and VPC Connectivity Profile, physical VLAN, TEP and MTU checks, and load balancer (native VNA or Avi) planning. Mark each item Ready, Blocked or N/A; the top row counts them. |
| **Network Intake** | Where you fill in your own network values. |
| **Supervisor Requirements** | Checklist of the Supervisor items: zone or cluster placement, control plane size, storage policy, management IP range, DNS, NTP, NSX Project, VPC Connectivity Profile, private and Services CIDRs, API VIP, and capability and licensing checks. Tracked the same way. |
| **Supervisor Intake** | Where you fill in your own Supervisor values. |

**How to use it:**

1. Read the **Requirements** sheets to see what is needed.
2. Fill in the **Intake** sheets with the values for your environment. Work with your network team on the external VLAN, gateway and IP blocks.
3. Check the values against [Chapter 3](#3-supervisor-network-requirements) and [Chapter 8 of the detailed guide](./Readme-Detailed.md#8-supervisor-deployment-prerequisites-and-validation).
4. Use the completed form as your input for the manual steps in [Chapters 5 to 7](#5-configure-distributed-connectivity-with-the-default-transit-gateway), or for the scripts and Terraform in Chapters 14 to 18 of the [detailed guide](./Readme-Detailed.md).

The values in this guide are the lab's filled-in example.

---

## 3. Supervisor Network Requirements

This chapter lists what you need before deploying a Supervisor with Distributed NSX VPC networking in VCF 9.1.1. For the full lists, including the IP addressing summary, see [Chapter 7 of the detailed guide](./Readme-Detailed.md#7-supervisor-network-requirements).

### 3.1. Management Network Requirements

| Item | Needed | What is needed |
|------|--------|----------------|
| Supervisor management IPs | Yes | **5 IPs in a row:** 3 for the control plane VMs, 1 floating management IP, 1 reserved for lifecycle operations. |
| Management network | Yes | The management port group, its subnet and default gateway, and the VLAN ID if the port group is VLAN-backed. |
| Management connectivity | Yes | The Supervisor must reach vCenter, the ESX hosts, NSX Manager and, if used, the Avi management network. |
| DNS and NTP | Yes | Reachable DNS and NTP servers. Use the same NTP source as NSX Manager. |
| Supervisor API FQDN | Optional | Set one if clients will reach the Supervisor API by name. |
| VNA management IPs | Yes | One management IP and a unique FQDN per VNA node. Static IPs or DHCP. |

### 3.2. Workload Network and IP Addressing Requirements

| Item | Needed | What is needed |
|------|--------|----------------|
| Kubernetes Services CIDR | Yes | A private /16, unique to the Supervisor. Must not overlap other network ranges. |
| Private Transit Gateway IP Block | Yes | /26 or larger, for traffic between VPCs. Default: `172.31.0.0/16`. |
| Private VPC CIDR | Yes | /25 or larger, for private VPC subnets. Default: `172.30.0.0/16`. |
| Avi Service Engine CIDR | With Avi | A /26 inside the Private VPC CIDR for the Service Engines. |
| External IP Block | Yes | The external VLAN subnet, or a CIDR **inside it**. Size it for the Supervisor API VIP, workload VIPs, NAT and public VPC subnets. |

### 3.3. VPC Network Requirements

| Item | Needed | What is needed |
|------|--------|----------------|
| External VLAN and gateway | Yes | A dedicated external VLAN that reaches **every participating ESX host**, with the physical router's gateway IP and prefix. Turn off ICMP redirects and allow forwarding back out the same VLAN. |
| Distributed Transit Gateway | Yes | Attached to the Distributed VLAN connection. The physical VLAN gateway does external routing – no NSX Edge Cluster or Tier-0 gateway. |
| ESX TEP network | Yes | Host TEPs reach each other with an end-to-end MTU **greater than 1600 bytes**. |
| NSX Project | Yes | The **Default** project is fine. |
| VNA Cluster | Yes | Healthy and registered, with at least one node, sized for the expected workload. |
| VNA high availability | Recommended | Two VNA nodes. |
| VPC Connectivity Profile | Yes | Points to the DTGW, External IP Block, Private TGW IP Block and VNA Cluster, with Default Outbound NAT (Auto SNAT) turned on. |

### 3.4. Load Balancer Requirements

A Distributed NSX VPC Supervisor uses the built-in **VNA Load Balancer** (Layer 4) or **VMware Avi**. This lab uses the **VNA Load Balancer**.

| Item | Needed | What is needed |
|------|--------|----------------|
| Load balancer | Yes | The built-in VNA load balancer or Avi. |
| VIP allocation | Yes | The Supervisor API VIP and workload VIPs come from the External IP Block. |
| Avi integration | With Avi | Register the Controller with NSX and turn on VPC mode in the Avi NSX Cloud before you activate the Supervisor. |
| Avi Controller IPs | With Avi | 1 IP standalone, or 3 node IPs and 1 cluster VIP for a three-node cluster. |
| Avi Service Engines | With Avi | Management access to the Controllers, and the VPC Services subnet for data traffic. |

> **Avi does not remove the VNA Cluster.** With Avi, the VNA still provides outbound NAT. See [Chapter 9 of the detailed guide](./Readme-Detailed.md#9-network-services-with-vna-and-avi-load-balancer).

---

## 4. Choose a Transit Gateway Option

You can build the distributed networking in two ways. Both use a Distributed Transit Gateway, External and Private TGW IP Blocks and a VNA Cluster, and both work with the Supervisor.

| Item | Default ([Chapter 5](#5-configure-distributed-connectivity-with-the-default-transit-gateway)) | Dedicated ([Chapter 6](#6-configure-distributed-connectivity-with-a-dedicated-transit-gateway)) |
|------|---------|-----------|
| How you configure it | One wizard: **Setup Network Connectivity** | Individual workflows in the vSphere Client |
| Transit Gateway | **Default Transit Gateway** | **`Distributed TGW`** |
| VPC Connectivity Profile | **`default`** | **`distributed-tgw-connectivity-profile`** |
| NSX Project | Default project | Default or a designated project |
| Distributed VLAN connection | Created through the wizard | Create, or reuse an eligible one |
| VNA Cluster | Deployed and sized through the wizard | Deploy, or reuse a compatible one |
| North-South Services and Auto-SNAT | Check on the default profile, turn on if needed | Turn on in the profile |
| Automation | Bash scripts | Bash scripts and Terraform |
| Cleanup | Restore the earlier default configuration | Remove unused dedicated objects, keep shared dependencies |
| Best for | Initial setup using the project defaults | Keeping existing settings, explicit host scope or bindings, a separate lifecycle |

Either way, check the VNA Cluster, North-South Services and Default Outbound NAT on the selected profile **before** you activate the Supervisor.

> **This lab's Supervisor uses the Dedicated option.** Both options were tested. See [Chapter 10 of the detailed guide](./Readme-Detailed.md#10-default-and-dedicated-transit-gateway-architectures) for the full comparison.

---

## 5. Configure Distributed Connectivity with the Default Transit Gateway

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | IP Blocks | Create the External IP Block and the Private Transit Gateway IP Block. |
| 2 | Setup Network Connectivity | Run the wizard: choose Distributed VLAN, set the VLAN, gateway and IP blocks, size and place the VNA Cluster, then deploy. |
| 3 | Post-deployment | Check the new external connection and turn on Default Outbound NAT. |
| 4 | Validate | Check everything is healthy and ready for the Supervisor. |

### 5.1. Configure External and Private IP Blocks

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → IP Blocks → Add IP Address Block
```

| Setting | External IP Block | Private Transit Gateway IP Block |
|---------|-------------------|----------------------------------|
| IP block type | VPC External IP Block | Private – Transit Gateway IP Block |
| Action | Create new | Create new |
| Name | `mgmt-vpc-external` | `mgmt-vpc-private-trgw` |
| Visibility | External | Private |
| CIDR | `192.168.208.0/24` | `172.21.0.0/16` |

> The External IP Block must sit inside the external VLAN subnet (`192.168.208.0/24`).

### 5.2. Setup Network Connectivity - Guided Workflow

**Where to click in the vSphere Client:**

```
Inventory → Hosts and Clusters
mgmt-vcsa.platformlab.vcf → Networks → Transit Gateways → Setup Network Connectivity → Distributed VLAN Connection
```

#### 5.2.1. Transit Gateway Connectivity

| Setting | Value |
|---------|-------|
| Gateway name | Default Transit Gateway |
| Connection type | Distributed VLAN Connection |

#### 5.2.2. External Network Connectivity

| Setting | Value |
|---------|-------|
| VLAN ID | 208 |
| Gateway CIDR (IPv4) | `192.168.208.1/24` |
| VPC External IP Blocks | `mgmt-vpc-external` |
| Private – Transit Gateway IP Blocks | `mgmt-vpc-private-trgw` |

#### 5.2.3. VPC Services - VNA Cluster

| Setting | Value |
|---------|-------|
| VNA Cluster name | `vna-cl01` |
| Appliance size | Large (8 vCPU, 32 GB) |
| Number of appliances | 2 |
| vSphere cluster | `platformlab-cl01` |

**VNA sizes you can choose:**

| Size | vCPU | Memory | Good for |
|------|------|--------|----------|
| Small | 2 | 4 GB | Small setups with little traffic. |
| Medium | 4 | 8 GB | L2–L4 services, about 2–10 Gbps in total. |
| Large | 8 | 32 GB | More traffic and more service processing. |
| Extra Large | 16 | 64 GB | Advanced NSX services and the most capacity. |

#### 5.2.4. VNA Appliances

Add the first appliance, then clone it for the second and change the name and IP.

| Setting | Appliance 01 | Appliance 02 (cloned) |
|---------|--------------|-----------------------|
| Node name (FQDN) | `mgmt-nsx-vna01.platformlab.vcf` | `mgmt-nsx-vna02.platformlab.vcf` |
| vSphere cluster | `platformlab-cl01` | `platformlab-cl01` |
| Host group affinity | No | No |
| Appliance size | Large | Large |
| IP address type | IPv4 only | IPv4 only |
| IP assignment | Static | Static |
| Management CIDR | `192.168.200.47/24` | `192.168.200.48/24` |
| Default gateway | `192.168.200.1` | `192.168.200.1` |
| Port group | `SDDC-DPortGroup-VM-Mgmt` | `SDDC-DPortGroup-VM-Mgmt` |

#### 5.2.5. Review and Deploy

Check the settings on the **Review and Deploy** page, then click **Deploy**. The wizard:

| Component | Result |
|-----------|--------|
| Distributed VLAN External Connection | Creates `distributed-vlan-connection-208` (VLAN 208, gateway `192.168.208.1/24`). |
| Default Transit Gateway | Attaches the new external connection. |
| IP Blocks | Links both IP blocks to the Default VPC Connectivity Profile. |
| VNA Cluster | Deploys `vna-cl01` with two Large appliances. |
| Default VPC Connectivity Profile | Updated with the gateway, IP blocks, VNA Cluster and services. |
| North-South Services | Turned on. |
| Default Outbound NAT | **Off.** Turn it on in the next step. |

#### 5.2.6. Turn On Default Outbound NAT

Default Outbound NAT lets private VPC workloads reach the outside world using an address from the External IP Block.

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → Connectivity Profiles → default → Edit
```

| Setting | Value |
|---------|-------|
| NSX Project | Default |
| VPC Connectivity Profile | `default` |
| Transit Gateway | Default Transit Gateway |
| External IP Block | `mgmt-vpc-external` |
| Private Transit Gateway IP Block | `mgmt-vpc-private-trgw` |
| VNA Cluster | `vna-cl01` |
| North-South Services | On |
| Default Outbound NAT | **On** |
| External IP Block for outbound NAT | `mgmt-vpc-external` |

### 5.3. Post-Deployment Infrastructure Validation

Check everything **before** you turn on the Supervisor.

| Part | What to check |
|------|---------------|
| External connection | Type, VLAN 208, gateway `192.168.208.1/24`, attached to the Transit Gateway. |
| IP blocks | Correct CIDRs, free addresses, linked to the profile. |
| VNA Cluster | Deployed, healthy, both appliances up. |
| Transit Gateway | Distributed, healthy, attached to the external connection. |
| VPC Connectivity Profile | Right gateway, IP blocks, VNA Cluster, North-South Services and outbound NAT. |
| Physical VLAN | VLAN 208 reaches every ESX host, and the gateway answers. |
| MTU | End-to-end TEP MTU greater than 1600 bytes (1700 or more recommended). |
| Health | No critical alarms or configuration errors. |

---

## 6. Configure Distributed Connectivity with a Dedicated Transit Gateway

**This is the setup the lab Supervisor uses.**

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | External Connection | Create the Distributed VLAN External Connection. |
| 2 | IP Blocks | Create the External and Private Transit Gateway IP Blocks. |
| 3 | VNA Cluster | Deploy the VNA Cluster and its two appliances. |
| 4 | Distributed Transit Gateway | Create the dedicated gateway and attach the external connection. |
| 5 | VPC Connectivity Profile | Create the profile with the gateway, IP blocks, VNA Cluster, services and outbound NAT. |
| 6 | Validate | Check everything is healthy and ready for the Supervisor. |

### 6.1. Configure the Distributed VLAN External Connection

**Where to click in the vSphere Client:**

```
Inventory → Configure
Configure → Networking → External Connections → Add External Connection
```

| Setting | Value |
|---------|-------|
| Name | `distributed-vlan-connection-208` |
| Type | Distributed VLAN Connection |
| Dedicated to subnet | No (unchecked) |
| VLAN ID | 208 |
| Physical gateway CIDR | `192.168.208.1/24` |
| External VLAN subnet | `192.168.208.0/24` |

### 6.2. Configure External and Private IP Blocks

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → IP Blocks → Add IP Address Block
```

| Setting | External IP Block | Private Transit Gateway IP Block |
|---------|-------------------|----------------------------------|
| IP block type | VPC External IP Block | Private – Transit Gateway IP Block |
| Action | Create new | Create new |
| Name | `mgmt-vpc-external` | `mgmt-vpc-private-trgw` |
| Visibility | External | Private |
| CIDR | `192.168.208.0/24` | `172.21.0.0/16` |

### 6.3. Deploy the VNA Cluster

**Where to click in the vSphere Client:**

```
Inventory → Hosts and Clusters
mgmt-vcsa.platformlab.vcf → Configure → Networking → VNA Clusters → Add Cluster
```

| Setting | Value |
|---------|-------|
| VNA Cluster name | `vna-cl01` |
| Appliance size | Large (8 vCPU, 32 GB each) |
| Number of appliances | 2 |
| vSphere cluster | `platformlab-cl01` |
| Total resources | 16 vCPU, 64 GB memory |

| Setting | Appliance 01 | Appliance 02 (cloned) |
|---------|--------------|-----------------------|
| Node name (FQDN) | `mgmt-nsx-vna01.platformlab.vcf` | `mgmt-nsx-vna02.platformlab.vcf` |
| Host group affinity | No | No |
| IP assignment | Static (IPv4 only) | Static (IPv4 only) |
| Management CIDR | `192.168.200.47/24` | `192.168.200.48/24` |
| Default gateway | `192.168.200.1` | `192.168.200.1` |
| Port group | `SDDC-DPortGroup-VM-Mgmt` | `SDDC-DPortGroup-VM-Mgmt` |

### 6.4. Configure the Dedicated Distributed Transit Gateway

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Networks → Transit Gateways
```

| Setting | Value |
|---------|-------|
| **Transit Gateway Connectivity** | |
| Gateway name | `Distributed TGW` |
| Gateway connectivity | Distributed |
| Network Span | Default Span |
| NSX Project | Default |
| Connection type | Distributed VLAN Connection |
| **External Network Connectivity** | |
| External connection | Use existing: `distributed-vlan-connection-208` |
| External VLAN ID | 208 |
| Physical gateway CIDR | `192.168.208.1/24` |
| VPC External IP Blocks | `mgmt-vpc-external` |
| Private – Transit Gateway IP Blocks | `mgmt-vpc-private-trgw` |
| **VPC Services** | |
| VNA Cluster | `vna-cl01` |
| Default Outbound NAT | On |
| External IP Block for outbound NAT | `mgmt-vpc-external` |

### 6.5. Configure the Distributed VPC Connectivity Profile

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → Connectivity Profiles → Add VPC Connectivity Profile
```

| Setting | Value |
|---------|-------|
| Profile name | `distributed-tgw-connectivity-profile` |
| NSX Project | Default |
| Transit Gateway | `Distributed TGW` |
| External IP Blocks | `mgmt-vpc-external` (`192.168.208.0/24`) |
| Private – Transit Gateway IP Blocks | `mgmt-vpc-private-trgw` (`172.21.0.0/16`) |
| VNA Cluster | `vna-cl01` |
| North-South Services | On |
| Default Outbound NAT | On |
| External IP Block for outbound NAT | `mgmt-vpc-external` |
| Built-in load balancing | As chosen for your design |

### 6.6. Post-Deployment Infrastructure Validation

Check everything **before** you turn on the Supervisor.

| Part | What to check |
|------|---------------|
| External connection | Type, VLAN 208, gateway `192.168.208.1/24`. |
| IP blocks | Correct CIDRs, free addresses, linked to the profile. |
| VNA Cluster | Deployed, healthy, both appliances up, enough capacity. |
| Distributed Transit Gateway | Distributed, healthy, attached to the external connection. |
| VPC Connectivity Profile | Right gateway, IP blocks, VNA Cluster, North-South Services and outbound NAT. |
| Network Span | All ESX hosts in use are inside the span. |
| Physical VLAN | VLAN 208 reaches every ESX host, and the gateway answers. |
| MTU | End-to-end TEP MTU greater than 1600 bytes (1700 or more recommended). |
| Realization | NSX shows every resource as successfully realized. |
| Health | No critical alarms or configuration errors. |

---

## 7. Enable the Supervisor in the vSphere Client

> **Before you start:** the distributed NSX VPC networking from Chapter 5 or 6 must be deployed and validated.

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | Create a vSphere Zone | Create a zone and link it to the datacenter and cluster. |
| 2 | Configure the Supervisor | Set the location, storage, management network, workload network and advanced settings. |
| 3 | Export the configuration | Save the settings for records, consistency and future use. |
| 4 | Review and activate | Check all settings, then start the deployment. |

### 7.1. Create a vSphere Zone

A **vSphere Zone** marks out where the Supervisor and its workloads can run.

**Where to click in the vSphere Client:**

```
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
| 4 | Management Network | Set the network, static IP range, gateway, DNS and NTP. |
| 5 | Workload Network | Pick the NSX Project and VPC Connectivity Profile, and set the Private VPC CIDR and Service CIDR. |
| 6 | Advanced Settings | Set the control plane size, API server DNS name and configuration export. |
| 7 | Ready to Complete | Check everything, then start the deployment. |

#### 7.2.1. vCenter Server and Network

| Setting | Value |
|---------|-------|
| vCenter Server | `mgmt-vcsa.platformlab.vcf` |
| Networking | VCF Networking with VPC (recommended) |

#### 7.2.2. Supervisor Location

| Setting | Value |
|---------|-------|
| Deployment type | vSphere Zone deployment |
| Supervisor name | `lab-supervisor` |
| Datacenter | `platformlab-dc01` |
| vSphere Zone | `lab-zone-01` |
| Control plane high availability | On |

#### 7.2.3. Storage

| Setting | Value |
|---------|-------|
| Control plane storage policy | vSAN Default Storage Policy |
| Ephemeral disks storage policy | vSAN Default Storage Policy |
| Image cache storage policy | vSAN Default Storage Policy |

#### 7.2.4. Management Network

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

Picking the profile fills in the IP blocks for you.

| Setting | Value |
|---------|-------|
| NSX Project | Default |
| VPC Connectivity Profile | `distributed-tgw-connectivity-profile` |
| External IP Block | `mgmt-vpc-external` (`192.168.208.0/24`) |
| Private Transit Gateway IP Block | `mgmt-vpc-private-trgw` (`172.21.0.0/16`) |
| Private VPC CIDR | `172.30.0.0/16` |
| Service CIDR | `10.199.0.0/16` |
| DNS servers | `192.168.200.7`, `192.168.200.8` |
| NTP servers | `192.168.200.7`, `192.168.200.8` |

> If you used the Default option (Chapter 5), pick the `default` VPC Connectivity Profile instead.

#### 7.2.6. Advanced Settings

| Setting | Value |
|---------|-------|
| Control plane size | Medium (8 vCPU, 24 GB memory, 48 GB storage) |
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

Turn on **Export Configuration** in the wizard and keep the file once it is ready. This lab's export is in [`wcp-config-lab-supervisor-nsx-vpc-distributed/`](./wcp-config-lab-supervisor-nsx-vpc-distributed/).

### 7.4. Review and Activate the Supervisor

On the **Ready to Complete** page, check every setting from [7.2](#72-configure-the-supervisor), then click **Finish** to start the deployment. The full review list is in [13.4 of the detailed guide](./Readme-Detailed.md#134-review-and-activate-the-supervisor).

---

## 8. Deployment Screenshot Index

### 8.1. Network Connectivity - Guided Workflow (Default Transit Gateway)

| Step | Page | Screenshot |
|------|------|------------|
| 01 | Setup Network Connectivity | [01-setup-network-connectivity.png](./screen-captures/connectivity-guided-workflow/01-setup-network-connectivity.png) |
| 02 | Transit Gateway Connectivity | [02-transit-gateway-connectivity.png](./screen-captures/connectivity-guided-workflow/02-transit-gateway-connectivity.png) |
| 03 | Networking prerequisites | [03-networking-prerequisites.png](./screen-captures/connectivity-guided-workflow/03-networking-prerequisites.png) |
| 04 | External Network Connectivity | [04-external-network-connectivity.png](./screen-captures/connectivity-guided-workflow/04-external-network-connectivity.png) |
| 05 | VPC Services | [05-vpc-service.png](./screen-captures/connectivity-guided-workflow/05-vpc-service.png) |
| 06 | VNA Cluster – add node | [06-add-node.png](./screen-captures/connectivity-guided-workflow/06-add-node.png) |
| 07 | VNA Cluster – clone node | [07-clone-node.png](./screen-captures/connectivity-guided-workflow/07-clone-node.png) |
| 08 | VPC Services – completed | [08-vpc-service.png](./screen-captures/connectivity-guided-workflow/08-vpc-service.png) |
| 09 | Review and Deploy | [09-review-and-deploy.png](./screen-captures/connectivity-guided-workflow/09-review-and-deploy.png) |

### 8.2. Network Connectivity - Individual Configuration (Dedicated Transit Gateway)

| Step | Page | Screenshot |
|------|------|------------|
| 01 | Create external connection | [01-add-external-connection.png](./screen-captures/connectivity-individual-configuration/01-add-external-connection.png) |
| 02 | Create External IP Block | [02-add-external-ip-block.png](./screen-captures/connectivity-individual-configuration/02-add-external-ip-block.png) |
| 03 | Create Private IP Block | [03-add-private-ip-block.png](./screen-captures/connectivity-individual-configuration/03-add-private-ip-block.png) |
| 04 | VNA Cluster – add node | [04-vna-cluster-add-node.png](./screen-captures/connectivity-individual-configuration/04-vna-cluster-add-node.png) |
| 05 | VNA Cluster – clone node | [05-vna-cluster-clone-node.png](./screen-captures/connectivity-individual-configuration/05-vna-cluster-clone-node.png) |
| 06 | Transit Gateway Connectivity | [06-transit-gateway-connectivity.png](./screen-captures/connectivity-individual-configuration/06-transit-gateway-connectivity.png) |
| 07 | External Network Connectivity | [07-external-network-connectivity.png](./screen-captures/connectivity-individual-configuration/07-external-network-connectivity.png) |
| 08 | VPC Services | [08-vpc-services.png](./screen-captures/connectivity-individual-configuration/08-vpc-services.png) |
| 09 | Distributed Transit Gateway | [09-distributed-tgw.png](./screen-captures/connectivity-individual-configuration/09-distributed-tgw.png) |
| 10 | Create VPC Connectivity Profile | [10-add-vpc-connectivity-profile.png](./screen-captures/connectivity-individual-configuration/10-add-vpc-connectivity-profile.png) |
| 11 | VPC Connectivity Profile | [11-vpc-connectivity-profile.png](./screen-captures/connectivity-individual-configuration/11-vpc-connectivity-profile.png) |
| 12 | Default Transit Gateway | [12-default-transit-gateway.png](./screen-captures/connectivity-individual-configuration/12-default-transit-gateway.png) |
| 13 | Distributed Transit Gateway – result | [13-distributed-tgw.png](./screen-captures/connectivity-individual-configuration/13-distributed-tgw.png) |

### 8.3. Supervisor Enablement

| Step | Page | Screenshot |
|------|------|------------|
| 01 | Supervisor Management | [01-supervisor-management.png](./screen-captures/supervisor-enablement/01-supervisor-management.png) |
| 02 | vCenter Server and Network | [02-vcenter-and-network.png](./screen-captures/supervisor-enablement/02-vcenter-and-network.png) |
| 03 | Supervisor Location – cluster-based | [03-supervisor-location-cluster.png](./screen-captures/supervisor-enablement/03-supervisor-location-cluster.png) |
| 04 | Supervisor Location – zone-based | [04-supervisor-location-zone.png](./screen-captures/supervisor-enablement/04-supervisor-location-zone.png) |
| 05 | Storage policies | [05-storage.png](./screen-captures/supervisor-enablement/05-storage.png) |
| 06 | Management network | [06-management-network.png](./screen-captures/supervisor-enablement/06-management-network.png) |
| 07 | Workload network | [07-workload-network.png](./screen-captures/supervisor-enablement/07-workload-network.png) |
| 08 | Advanced settings | [08-advance-settings.png](./screen-captures/supervisor-enablement/08-advance-settings.png) |
| 09 | Ready to Complete – review | [09-ready-to-complete.png](./screen-captures/supervisor-enablement/09-ready-to-complete.png) |
| 10 | Supervisor running – NSX view | [10-nsx-supervisor-enabled.png](./screen-captures/supervisor-enablement/10-nsx-supervisor-enabled.png) |
| 11 | Supervisor running – check | [11-nsx-supervisor-enabled-all.png](./screen-captures/supervisor-enablement/11-nsx-supervisor-enabled-all.png) |

---

## 9. As-Built Configuration Reports


| Report | What it found |
|--------|---------------|
| **01 – NSX Configuration**<br>[`01-nsx-configuration-report-2026-11-24-17-41-14.txt`](./14-supervisor-nsx-vpc-networking-documentation/output-2026-11-24/01-nsx-configuration-report-2026-11-24-17-41-14.txt) | NSX Manager version, transport zones, VNA health, appliance placement and service allocation.<br>`vna-cl01` was **IN_SYNC**, with both appliances **UP**: `mgmt-nsx-vna01` **ACTIVE** and `mgmt-nsx-vna02` **STANDBY**. |
| **01 – NSX Network Inventory**<br>[`01-nsx-network-inventory-2026-11-24-17-41-14.json`](./14-supervisor-nsx-vpc-networking-documentation/output-2026-11-24/01-nsx-network-inventory-2026-11-24-17-41-14.json) | Machine-readable version of the NSX report. |
| **02 – VPC Configuration**<br>[`02-vpc-configuration-report-2026-11-24-17-41-24.txt`](./14-supervisor-nsx-vpc-networking-documentation/output-2026-11-24/02-vpc-configuration-report-2026-11-24-17-41-24.txt) | Subnets, DHCP, gateway services, security and upstream connectivity for each VPC.<br>Both Supervisor VPCs used private CIDR `172.30.0.0/16` and reached `Distributed TGW` through `distributed-tgw-connectivity-profile`.<br>Outbound SNAT used `192.168.208.3` from `mgmt-vpc-external`. |
| **03 – Supervisor Configuration**<br>[`03-supervisor-configuration-report-2026-11-24-17-41-35.txt`](./14-supervisor-nsx-vpc-networking-documentation/output-2026-11-24/03-supervisor-configuration-report-2026-11-24-17-41-35.txt) | Supervisor status, control plane size and networks, zone placement, services and namespaces.<br>`lab-supervisor` was **RUNNING**, with Kubernetes **READY** at `192.168.208.6`.<br>Three MEDIUM control plane VMs were running in `lab-zone-01` on `platformlab-cl01`. |

The Supervisor API VIP (`192.168.208.6`) and the outbound SNAT address (`192.168.208.3`) both came from the External IP Block, and the workloads stayed on private VPC addresses. This shows the distributed networking worked as planned.

---

## 10. References

- [Supervisor Networking with VPC with a Distributed Transit Gateway](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/supervisor-networking-with-virtual-private-clouds/supervisor-architecture-with-vpc-networking.html#GUID-0cbfa382-50b3-4200-80c4-cbb1cdfb4da4-en_id-ea3110bc-63e5-4e31-bd85-67c1e1fe9e40)
- [Requirements for Supervisor Deployment with VPC Networking](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/supervisor-networking-with-virtual-private-clouds/nsx-vpc-workflow-for-supervisor/requirements-for-supervisor-deployment-with-nsx-vpc.html)
- [Workflow to Activate Supervisor with VCF Networking with VPC](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/supervisor-networking-with-virtual-private-clouds/nsx-vpc-workflow-for-supervisor.html)
- [Configure the Distributed Transit Gateway](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/supervisor-networking-with-virtual-private-clouds/nsx-vpc-workflow-for-supervisor/configure-the-distributed-transit-gateway.html)
- [Deploy a Supervisor with VPC Networking](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/supervisor-networking-with-virtual-private-clouds/deploy-a-supervisor-with-nsx-vpc.html)

- [Set up Distributed Connectivity with VNA Clusters](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/advanced-network-management/setting-up-network-connectivity/set-up-distributed-network-connectivity.html)
- [Create a Virtual Network Appliance Cluster](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/advanced-network-management/setting-up-network-connectivity/set-up-distributed-network-connectivity/create-a-virtual-network-appliance-cluster.html)
- [Create a Transit Gateway with Distributed VLAN Connection](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/building-your-private-cloud-infrastructure/managing-virtual-private-clouds-in-vcenter/transit-gateways/create-a-transit-gateway-with-distributed-vlan-connection.html)
- [Configure Connectivity Profiles](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/building-your-private-cloud-infrastructure/managing-virtual-private-clouds-in-vcenter/configure-connectivity-profile.html)

- [Distributed VLAN Connectivity Model](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/design/design-library/workload-connectivity-designs/distributed-vlan-connectivity-model.html)
- [Load Balancer Models](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/design/vmware-cloud-foundation-concepts/vcf-load-balancing-models.html)
- [Avi Load Balancer Model](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/design/design-library/vcf-load-balancing-detailed-design/avi-load-balancer-detailed-design.html)
- [VCF Networking Encyclopedia – Supervisor](https://vmware.github.io/vcf-networking-encyclopedia/supervisor/)
- [VCF 9.1 VPC Networking, Part 3: The Distributed Transit Gateway](https://blogs.vmware.com/cloud-foundation/2026/11/22/vcf-9-1-vpc-networking-part-3-the-distributed-transit-gateway/)
