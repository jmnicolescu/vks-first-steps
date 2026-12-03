<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: 2026-11-29
description: Short guide to enabling a vSphere Supervisor with VDS networking and Foundation Load Balancer in VCF 9.1.1 using the vSphere Client.
keywords: VCF 9.1.1, vSphere Supervisor, VDS networking, Foundation Load Balancer, FLB, VKS, VLAN, vSphere Zone, Terraform
lang: en
-->

# Enable a Supervisor with VDS Networking and Foundation Load Balancer

This is the short guide to enabling a **Supervisor** in VMware Cloud Foundation (VCF) 9.1.1 using plain **vSphere Distributed Switch (VDS)** networking and the built-in **Foundation Load Balancer (FLB)**. No NSX is needed.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Supervisor enablement is a prerequisite for deploying VKS clusters.

For design background, MTU rules, model comparisons, prerequisites, troubleshooting, scripts, Terraform and references, see the **[detailed guide](./Readme-Detailed.md)**.

| Readme | Intake Form |
|--------|-------------|
| [Short guide](./Readme.md) · [Detailed guide](./Readme-Detailed.md) | [supervisor-vds-networking-planning-workbook.xlsx](https://github.com/jmnicolescu/enable-supervisor-with-vds-networking/raw/main/supervisor-vds-networking-planning-workbook.xlsx) |

## Project Overview

**Deployment objective:** Enable a vSphere Supervisor using VLAN-backed VDS port groups and the Foundation Load Balancer, with no NSX required. The Supervisor is the platform on which you deploy and operate VMware vSphere Kubernetes Service (VKS) clusters.

**Project scope:** Three ways to reach the same configuration (the vSphere Client, Bash scripts or Terraform), backed by a planning workbook, step-by-step procedures, configuration examples, validation checks and as-built reports.

| What | Where |
|------|-------|
| **Planning workbook** – one form that collects every VLAN, IP range and Supervisor value you need | [`supervisor-vds-networking-planning-workbook.xlsx`](https://github.com/jmnicolescu/enable-supervisor-with-vds-networking/raw/main/supervisor-vds-networking-planning-workbook.xlsx) |
| **Manual steps** – step-by-step vSphere Client walkthrough with screenshots | This guide + [screen-captures](./screen-captures) |
| **Bash scripts** – create the port groups, create the zone, enable, verify and remove the Supervisor | [`31-configure-vds-connectivity/`](./31-configure-vds-connectivity/) · [`32-supervisor-vds-networking-enablement/`](./32-supervisor-vds-networking-enablement/) |
| **Terraform** – the same build as Infrastructure as Code, on a cluster or on a vSphere Zone | [`terraform-vds-connectivity/`](./terraform-vds-connectivity/) · [`terraform-supervisor-vds-networking-cluster/`](./terraform-supervisor-vds-networking-cluster/) · [`terraform-supervisor-vds-networking-zones/`](./terraform-supervisor-vds-networking-zones/) |
| **Reporting scripts** – as-built reports of the Supervisor and the load balancer | [`33-supervisor-vds-networking-documentation/`](./33-supervisor-vds-networking-documentation/) |
| **Exported configuration** – the lab Supervisor's wizard export, ready to reuse | [`wcp-config-lab-supervisor-vds-networking/`](./wcp-config-lab-supervisor-vds-networking/) |

This short guide covers the manual path: requirements, vSphere Client steps, screenshots and as-built reports. The [detailed guide](./Readme-Detailed.md) adds design background, troubleshooting, and how to use the scripts and Terraform.

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Intake Form](#2-intake-form)
3. [Supervisor and Foundation Load Balancer Network Requirements](#3-supervisor-and-foundation-load-balancer-network-requirements)
4. [Configure VDS VLAN Connectivity in the vSphere Client](#4-configure-vds-vlan-connectivity-in-the-vsphere-client)
5. [Enable the Supervisor in the vSphere Client](#5-enable-the-supervisor-in-the-vsphere-client)
6. [Supervisor Deployment Screenshot Index](#6-supervisor-deployment-screenshot-index)
7. [As-Built Configuration Reports](#7-as-built-configuration-reports)
8. [References](#8-references)

---

## 1. Reference Environment

Everything in this guide was built and tested with these versions:

| Component | Version |
|-----------|---------|
| VMware Cloud Foundation | 9.1.1.0-545627-2026-09 |
| vCenter | 9.1.1.0 Build: 25712839 |
| Supervisor Release | v1.34.9+vmware.1-vsc9.1.1.0-25712839 |
| vSphere Kubernetes Service | 3.7.0-embedded+v1.36 |
| VKS Release | v1.35.6---vmware.2-vkr.3 |
| VKS Add-ons Release | 3.7.0+20260618 |


---

## 2. Intake Form

Before you start, fill in the intake form. It collects every network and Supervisor value you need to enable a Supervisor with VDS networking and Foundation Load Balancer.

**Intake form:** [supervisor-vds-networking-planning-workbook.xlsx](https://github.com/jmnicolescu/enable-supervisor-with-vds-networking/raw/main/supervisor-vds-networking-planning-workbook.xlsx)

The workbook has five sheets:

| Sheet | What it is for |
|-------|----------------|
| **Network Requirements** | Lists the network items you need: VLANs, port groups, subnets, gateways, IP ranges, VIP pool, DNS, NTP and MTU. |
| **Network Intake** | Where you fill in your own network values. |
| **Supervisor Requirements** | Lists the Supervisor items you need: zone, cluster, storage policies, control plane size, FLB settings and API DNS name. |
| **Supervisor Intake** | Where you fill in your own Supervisor values. |
| **Checks and Script Values** | Fills itself in from the two Intake sheets. Checks that names, gateways and IP ranges agree and do not overlap, and turns each IP range into the `*_FIRST_IP` and `*_IP_COUNT` values the scripts use. |

**How to use it:**

1. Read the **Requirements** sheets to see what is needed.
2. Fill in the **Intake** sheets with the values for your environment. Work with your network team on VLANs, subnets and IP ranges.
   Then open **Checks and Script Values** and fix anything marked **Check**.
3. Check the values against [Chapter 3](#3-supervisor-and-foundation-load-balancer-network-requirements) and [Chapter 8 of the detailed guide](./Readme-Detailed.md#8-supervisor-deployment-prerequisites-and-validation).
4. Use the completed form as your input for the manual steps in [Chapter 4](#4-configure-vds-vlan-connectivity-in-the-vsphere-client) and [Chapter 5](#5-enable-the-supervisor-in-the-vsphere-client), or for the scripts and Terraform in Chapters 12 to 15 of the [detailed guide](./Readme-Detailed.md).

The values in this guide are the lab's filled-in example.


---

## 3. Supervisor and Foundation Load Balancer Network Requirements

This chapter lists the network items you need before deploying a Supervisor with VDS networking and FLB in VCF 9.1.1.

### 3.1. Management Network Requirements

| Item | How many | What is needed |
|------|----------|----------------|
| Supervisor management IPs | **5 IPs in a row** | 3 for the control plane VMs, 1 floating management IP, 1 spare for rolling upgrades. |
| Management subnet | 1 | A subnet that contains the Supervisor management IP range. |
| Management port group | 1 | A distributed port group for Supervisor management traffic. |
| Management VLAN | 1 | The VLAN used by that port group. |
| Management gateway | 1 | The default gateway for the management network. |
| How IPs are assigned | Static or DHCP | Either works. |
| Management connectivity | Needed | vCenter, ESX hosts, Supervisor control plane VMs and FLB management interfaces must all reach each other. |
| DNS servers | 1 or more | Name lookup for infrastructure and service endpoints. |
| DNS search domains | As needed | The domains used in your environment. |
| NTP servers | 1 or more | So all components agree on the time. |
| Supervisor API FQDN | 1 | A DNS name that points to the Supervisor Kubernetes API VIP. |

### 3.2. Workload Network Requirements

| Item | How many | What is needed |
|------|----------|----------------|
| vSphere Distributed Switch | 1 | All ESX hosts in use must be on the **same** VDS. |
| Primary workload network | 1 | A distributed port group for Supervisor and workload traffic. |
| Extra workload networks | As needed | More port groups if you want to keep workloads apart. |
| Workload VLAN | 1 per network | The VLAN for each workload port group. |
| Workload subnet | 1 per network | Must be **different** from the management subnet. |
| Workload gateway | 1 per network | The default gateway for each workload network. |
| Workload IP range | Based on need | A static pool or DHCP range for Supervisor and workload parts. |
| Supervisor Kubernetes Services CIDR | One private /16 | Internal addresses for Kubernetes `ClusterIP` services. Must not overlap with other networks. |
| Supervisor service VIPs | **3 routable IPs** | One each for: the Supervisor Kubernetes API server, the Supervisor Management Proxy, and vSphere CSI. |
| VKS node IPs | Based on need | Enough workload IPs for VKS control plane and worker nodes. |
| VKS cluster API VIPs | 1 per VKS cluster | A routable VIP for each VKS cluster's Kubernetes API. |
| Kubernetes LoadBalancer VIPs | Based on need | Routable VIPs for `LoadBalancer` services. |
| VDS MTU | At least 1600 bytes | Set it on the VDS and check the physical path. |
| Workload routing | Needed | FLB must be able to reach the workload networks. |
| IP address capacity | Based on need | Keep spare IPs for scaling, upgrades and growth. |

### 3.3. Foundation Load Balancer Network Requirements

FLB is a Layer 4 load balancer that comes **included with vCenter Server** for Supervisors that use VDS networking.

It load-balances:

- Supervisor Kubernetes API endpoints
- Supervisor services
- VKS Kubernetes API endpoints
- Kubernetes services of type `LoadBalancer`

| Item | How many | What is needed |
|------|----------|----------------|
| FLB appliances | 1 or 2 | One appliance, or two in Active/Standby. |
| FLB layout | 1 | Choose One-Arm or Two-Arm. |

**Management network**

| Item | How many | What is needed |
|------|----------|----------------|
| Management port group | 1 | Port group for FLB management. Can be the **same** as the Supervisor management network. |
| Management IP range | 1 or 2 IPs | One IP per appliance. Keep two IPs in a row for high availability. They must be inside the management subnet. (See [Chapter 11 of the detailed guide](./Readme-Detailed.md#11-supervisor-deployment---troubleshooting): in practice the wizard needs a **wider** range.) |
| Management gateway | 1 | Default gateway for FLB management. |
| Management connectivity | Needed | Must reach vCenter Server and the Supervisor. |

**Virtual Server network** (the "front door" where clients connect)

| Item | How many | What is needed |
|------|----------|----------------|
| Virtual Server port group | 1 | Port group for incoming VIP traffic. |
| Virtual Server subnet | 1 | A routable subnet that holds the FLB VIPs. |
| VIP range | 1 pool | A routable range of VIPs inside that subnet. |
| VIP capacity | Based on need | Enough VIPs for the Supervisor, VKS clusters and apps. |
| Virtual Server gateway | As needed | Gateway so outside clients can reach the VIPs. |

**Transit network** (the "back door" from FLB to the servers behind it)

| Item | How many | What is needed |
|------|----------|----------------|
| Transit port group | 1 (Two-Arm only) | Port group for backend traffic to workloads. |
| Transit subnet | 1 (Two-Arm only) | Subnet that connects FLB to the workload endpoints. |
| Transit IP range | 1 (Two-Arm only) | IPs for the FLB transit interfaces. |
| Transit gateway | As needed | Gateway or routes so FLB can reach the workload networks. |

**Connectivity checks**

| Item | Needed | What to check |
|------|--------|---------------|
| Front-end connectivity | Yes | Outside clients can reach the Supervisor, VKS and app VIPs. |
| Back-end connectivity | Yes | FLB appliances can reach the workload servers behind each VIP. |
| IP address checks | Yes | Ranges sit inside their subnets, addresses are free, and reservations are correct. |

### 3.4. Foundation Load Balancer - Network Topology Comparison

FLB can be set up as **One-Arm** or **Two-Arm**. The difference is whether front-end (client) traffic and back-end (server) traffic share a network or use separate ones.

| Item | One-Arm | Two-Arm |
|------|---------|---------|
| Management network | Its own interface | Its own interface |
| Virtual Server network | Shared for front-end and back-end | Front-end only |
| Transit network | Same as the Virtual Server network | Separate, back-end only |
| Network interfaces per appliance | 2 | 3 |
| Management port group | Needed | Needed |
| Virtual Server port group | Needed | Needed |
| Transit port group | Not needed | Needed |
| Management IP range | Needed | Needed |
| VIP range | Needed | Needed |
| Transit IP range | Shared with the data network | Its own range |
| Front-end and back-end kept apart | No | **Yes** |
| Network separation | Simple | Stronger |
| Best for | Simple networks | Networks that need traffic kept apart |

### 3.5. Foundation Load Balancer - Two-Arm Configuration

In Two-Arm mode, each FLB appliance has **three network interfaces**: one each for management, front-end (Virtual Server) and back-end (Transit) traffic.

| Traffic type | What it is |
|--------------|------------|
| Management | Setup, monitoring and upgrades between vCenter Server, the Supervisor and FLB. |
| Virtual Server | Client traffic arriving at the VIPs on the Virtual Server network. |
| Transit | Traffic FLB sends on to the backend workload servers through the Transit network. |

This lab uses the **Two-Arm** layout.


---

## 4. Configure VDS VLAN Connectivity in the vSphere Client

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | Physical network | Set up the management, workload and Virtual Server VLANs, with their subnets, DHCP ranges and connections. |
| 2 | vSphere Distributed Switch | Check the existing VDS: hosts, physical uplinks and MTU. |
| 3 | Distributed port groups | Create one VLAN port group each for management, workload and FLB Virtual Server. |
| 4 | Check connectivity | Check VLANs, IP addresses, DHCP, routing, MTU, and that you are ready to deploy. |

### 4.1. Configure the Physical Network Fabric

Set up these VLANs, subnets and DHCP ranges on the physical network:

| VLAN ID | Subnet | DHCP range | Used for |
|---------|--------|------------|----------|
| 195 | `192.168.195.0/24` | `192.168.195.200` – `192.168.195.249` | Supervisor and FLB management |
| 196 | `192.168.196.0/24` | `192.168.196.200` – `192.168.196.249` | Supervisor workloads and FLB transit |
| 197 | `192.168.197.0/24` | `192.168.197.200` – `192.168.197.249` | FLB Virtual Server |

> The static ranges used later (`.11`–`.199`) sit **below** the DHCP ranges (`.200`–`.249`), so they do not clash.

### 4.2. Verify the vSphere Distributed Switch Configuration

Check that the existing VDS connects every ESX host that will run the Supervisor.

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → platformlab-cl01-vds01 → Configure
```

| Setting | Value |
|---------|-------|
| vCenter Server | `mgmt-vcsa.platformlab.vcf` |
| vSphere Cluster | `platformlab-cl01` |
| vSphere Distributed Switch | `platformlab-cl01-vds01` |
| VDS MTU | At least 1600 bytes |
| VLANs needed | 195, 196, 197 |
| ESX hosts connected | All hosts in use |
| Physical uplinks | Working |
| Physical VLANs | Reach every host in use |

### 4.3. Configure the Distributed Port Groups

Create the three VLAN port groups the Supervisor and FLB need.

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → platformlab-cl01-vds01 → New Distributed Port Group
```

#### 4.3.1. Configure the Management Distributed Port Group

| Setting | Value |
|---------|-------|
| Action | Create new |
| Port group name | `vlan195-vks-management` |
| Distributed switch | `platformlab-cl01-vds01` |
| Port binding | Static binding |
| Port allocation | Elastic |
| VLAN type | VLAN |
| VLAN ID | 195 |
| Subnet | `192.168.195.0/24` |

#### 4.3.2. Configure the Workload Distributed Port Group

| Setting | Value |
|---------|-------|
| Action | Create new |
| Port group name | `vlan196-vks-workload` |
| Distributed switch | `platformlab-cl01-vds01` |
| Port binding | Static binding |
| Port allocation | Elastic |
| VLAN type | VLAN |
| VLAN ID | 196 |
| Subnet | `192.168.196.0/24` |

#### 4.3.3. Configure the Virtual Server Distributed Port Group

| Setting | Value |
|---------|-------|
| Action | Create new |
| Port group name | `vlan197-vks-virtualserver` |
| Distributed switch | `platformlab-cl01-vds01` |
| Port binding | Static binding |
| Port allocation | Elastic |
| VLAN type | VLAN |
| VLAN ID | 197 |
| Subnet | `192.168.197.0/24` |

### 4.4. Network Connectivity - Configuration Summary

What each port group is used for:

| Port group | VLAN | Subnet | Used for |
|------------|------|--------|----------|
| `vlan195-vks-management` | 195 | `192.168.195.0/24` | Supervisor management<br>FLB management |
| `vlan196-vks-workload` | 196 | `192.168.196.0/24` | Supervisor primary workload network<br>VKS workload network<br>FLB transit network |
| `vlan197-vks-virtualserver` | 197 | `192.168.197.0/24` | FLB Virtual Server network<br>Supervisor and VKS API VIPs<br>Kubernetes `LoadBalancer` VIPs |

### 4.5. Post-Configuration Infrastructure Validation

Once the physical and virtual networks are set up, check everything **before** you turn on the Supervisor.

| Part | What to check |
|------|---------------|
| Physical VLANs | VLANs 195, 196 and 197 are set up and working. |
| Physical switches | VLAN trunks and uplinks are correct for every ESX host in use. |
| vSphere Distributed Switch | VDS settings, host membership, uplinks and health. |
| Distributed port groups | Names, VLAN IDs, static binding, elastic allocation, and the right VDS. |
| Subnets | Subnets are correct, have room, and have no IP conflicts. |
| DHCP | DHCP ranges are set up, have free addresses, and work. |
| Static IP reservations | Reserved Supervisor and FLB IPs do **not** overlap the DHCP ranges. |
| Routing | Default gateways are up and routing between VLANs works. |
| Management network | vCenter, ESX hosts and the management network can reach each other. |
| Workload network | The workload network can reach the services it needs. |
| Virtual Server network | Outside clients can reach the Virtual Server network and planned VIP range. |
| MTU | The VDS MTU and the physical path are correct. |
| Ready to go | All physical and virtual network prerequisites are met. |


---

## 5. Enable the Supervisor in the vSphere Client

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | Create a vSphere Zone | Create a zone and link it to the datacenter and cluster. |
| 2 | Configure the Supervisor | Set the location, storage, management network, workload network and advanced settings. |
| 3 | Export the configuration | Save the settings for records, consistency and future use. |
| 4 | Review and activate | Check all settings, then start the deployment. |

### 5.1. Create a vSphere Zone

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

### 5.2. Configure the Supervisor

**Where to click in the vSphere Client:**

```
mgmt-vcsa.platformlab.vcf → Supervisor Management → Activate Supervisor
```

The wizard has these pages:

| Step | Page | What to do |
|------|------|-----------|
| 1 | vCenter Server and Network | Pick the vCenter Server and choose VDS networking. |
| 2 | Supervisor Location | Name the Supervisor and pick the vSphere Zone. |
| 3 | Storage | Pick storage policies for the control plane, ephemeral disks and image cache. |
| 4 | Management Network | Set the network, static IP range, gateway, DNS servers, search domains and NTP servers. |
| 5 | Workload Network | Set the primary workload network, static IP range, Kubernetes Services CIDR, gateway, DNS and NTP. |
| 6 | Load Balancer | Set up FLB: layout, size, high availability, management network, Virtual Server network, VIP range and transit network. |
| 7 | Advanced Settings | Set the control plane size, API server DNS name and configuration export. |
| 8 | Ready to Complete | Check everything, then start the deployment. |

#### 5.2.1. vCenter Server and Network

Pick the vCenter Server and the networking type.

| Setting | Value |
|---------|-------|
| vCenter Server | `mgmt-vcsa.platformlab.vcf` |
| Networking | vSphere Distributed Switch (VDS) |

#### 5.2.2. Supervisor Location

Name the Supervisor and pick the zone you created in [5.1](#51-create-a-vsphere-zone).

| Setting | Value |
|---------|-------|
| Deployment type | vSphere Zone deployment |
| Supervisor name | `lab-supervisor` |
| Datacenter | `platformlab-dc01` |
| vSphere Zone | `lab-zone-01` |
| Cluster | `platformlab-cl01` |

#### 5.2.3. Storage

Pick the storage policies for the control plane VMs, ephemeral (temporary) disks and the container image cache.

| Setting | Value |
|---------|-------|
| Control plane storage policy | vSAN Default Storage Policy |
| Ephemeral disks storage policy | vSAN Default Storage Policy |
| Image cache storage policy | vSAN Default Storage Policy |

#### 5.2.4. Management Network

Set up the network the Supervisor control plane VMs use for management.

| Setting | Value |
|---------|-------|
| IP assignment | Static |
| vSphere Zone | `lab-zone-01` |
| Port group | `vlan195-vks-management` |
| Distributed switch | `platformlab-cl01-vds01` |
| VLAN ID | 195 |
| Subnet | `192.168.195.0/24` |
| IP range | `192.168.195.11` – `192.168.195.19` |
| Subnet mask | `255.255.255.0` |
| Default gateway | `192.168.195.1` |
| DNS servers | `192.168.200.7`, `192.168.200.8` |
| DNS search domain | `platformlab.vcf` |
| NTP servers | `192.168.200.7`, `192.168.200.8` |

#### 5.2.5. Workload Network

| Setting | Value |
|---------|-------|
| IP assignment | Static |
| Internal network for Kubernetes services | `10.199.0.0/16` |
| Primary workload port group | `vlan196-vks-workload` |
| Network name | `vlan196-vks-workload` |
| Distributed switch | `platformlab-cl01-vds01` |
| VLAN ID | 196 |

**Layer 3 routing settings**

| Setting | Value |
|---------|-------|
| Subnet | `192.168.196.0/24` |
| IP range | `192.168.196.11` – `192.168.196.199` |
| Subnet mask | `255.255.255.0` |
| Default gateway | `192.168.196.1` |
| DNS servers | `192.168.200.7`, `192.168.200.8` |
| NTP servers | `192.168.200.7`, `192.168.200.8` |

**Internal network for Kubernetes services**

| Setting | Value |
|---------|-------|
| Services CIDR | `10.199.0.0/16` |

#### 5.2.6. Foundation Load Balancer Configuration

Set up FLB to load-balance traffic for the Supervisor, VKS clusters and apps.

We use the **Two-Arm** layout, which keeps management, front-end (Virtual Server) and back-end (Transit) traffic apart.

| Setting | Value |
|---------|-------|
| Load balancer type | Foundation Load Balancer |
| Load balancer name | `flb-lab-supervisor` |
| Layout | Two-Arm |
| Appliance size | Medium |
| High availability | On |
| Number of appliances | 2 |

##### 5.2.6.1. Configure the Foundation Load Balancer Management Network

| Setting | Value |
|---------|-------|
| IP assignment | Static |
| Port group | `vlan195-vks-management` |
| Network name | `flb-vlan195-vks-management` |
| Distributed switch | `platformlab-cl01-vds01` |
| VLAN ID | 195 |
| Subnet | `192.168.195.0/24` |
| IP range | `192.168.195.20` – `192.168.195.199` |
| Subnet mask | `255.255.255.0` |
| Default gateway | `192.168.195.1` |
| DNS servers | `192.168.200.7`, `192.168.200.8` |
| NTP servers | `192.168.200.7`, `192.168.200.8` |

> A range of only two addresses gives an error. See [Chapter 11 of the detailed guide](./Readme-Detailed.md#11-supervisor-deployment---troubleshooting).

##### 5.2.6.2. Configure the Foundation Load Balancer Virtual Server Network

| Setting | Value |
|---------|-------|
| IP assignment | Static |
| Port group | `vlan197-vks-virtualserver` |
| Network name | `flb-vlan197-vks-virtualserver` |
| Distributed switch | `platformlab-cl01-vds01` |
| VLAN ID | 197 |
| Subnet | `192.168.197.0/24` |
| Interface IP range | `192.168.197.20` – `192.168.197.29` |
| Subnet mask | `255.255.255.0` |
| Default gateway | `192.168.197.1` |

**Virtual IP (VIP) pool**

| Setting | Value |
|---------|-------|
| VIP range | `192.168.197.30` – `192.168.197.199` |
| Used by | Supervisor, VKS and app services |

The interface IP range and the VIP range must both sit **inside** the Virtual Server subnet. They must **not overlap** each other or any other range.

##### 5.2.6.3. Configure the Foundation Load Balancer Transit Network

The Transit network is how FLB sends traffic on to the backend workload servers.

In this lab, the **primary workload network is reused as the Transit network**, so we do not need a fourth VLAN.

| Setting | Value |
|---------|-------|
| Port group | `vlan196-vks-workload` |
| Network name | `vlan196-vks-workload` |
| Distributed switch | `platformlab-cl01-vds01` |
| VLAN ID | 196 |
| Subnet | `192.168.196.0/24` |
| IP range | `192.168.196.11` – `192.168.196.199` |
| Subnet mask | `255.255.255.0` |
| Default gateway | `192.168.196.1` |
| Used for | Backend workload traffic |

##### 5.2.6.4. Foundation Load Balancer - Network Configuration Summary

| Network | Port group | IP range |
|---------|------------|----------|
| Supervisor management | `vlan195-vks-management` | `192.168.195.11` – `192.168.195.19` |
| FLB management | `vlan195-vks-management` | `192.168.195.20` – `192.168.195.199` |
| Primary workload | `vlan196-vks-workload` | `192.168.196.11` – `192.168.196.199` |
| FLB transit | `vlan196-vks-workload` | Shared with primary workload |
| FLB Virtual Server interfaces | `vlan197-vks-virtualserver` | `192.168.197.20` – `192.168.197.29` |
| FLB VIP pool | `vlan197-vks-virtualserver` | `192.168.197.30` – `192.168.197.199` |

This Two-Arm setup uses **three port groups and three VLANs** to keep management, front-end and back-end traffic apart.

#### 5.2.7. Advanced Settings

Set the control plane size, the Kubernetes API server DNS name and the configuration export.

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

### 5.3. Export Deployment Configuration

Turn on **Export Configuration** in the wizard and keep the file once it is ready.

The exported file is useful for documentation, keeping deployments the same, automation, troubleshooting, and building future Supervisors. This lab's export is in [`wcp-config-lab-supervisor-vds-networking/`](./wcp-config-lab-supervisor-vds-networking/).

### 5.4. Review and Activate the Supervisor

On the **Ready to Complete** page, check every setting before you start the deployment.

| Setting | Value |
|---------|-------|
| **vCenter Server and Network** | |
| vCenter Server | `mgmt-vcsa.platformlab.vcf` |
| Networking | vSphere Distributed Switch (VDS) |
| **Supervisor Location** | |
| Supervisor name | `lab-supervisor` |
| vSphere Zone | `lab-zone-01` |
| Control plane high availability | Disabled |
| **Storage** | |
| Control plane storage policy | vSAN Default Storage Policy |
| Ephemeral disks storage policy | vSAN Default Storage Policy |
| Image cache storage policy | vSAN Default Storage Policy |
| **Supervisor Management Network** | |
| IP assignment | Static |
| vSphere Zone | `lab-zone-01` |
| Management network | `vlan195-vks-management` |
| IP range | `192.168.195.11` – `192.168.195.19` |
| Subnet mask | `255.255.255.0` |
| Default gateway | `192.168.195.1` |
| DNS servers | `192.168.200.7`, `192.168.200.8` |
| DNS search domain | `platformlab.vcf` |
| NTP servers | `192.168.200.8`, `192.168.200.7` |
| **Supervisor Workload Network** | |
| IP assignment | Static |
| Internal network for Kubernetes services | `10.199.0.0/16` |
| Primary workload port group | `vlan196-vks-workload` |
| Network name | `vlan196-vks-workload` |
| IP range | `192.168.196.11` – `192.168.196.199` |
| Subnet mask | `255.255.255.0` |
| Default gateway | `192.168.196.1` |
| DNS servers | `192.168.200.7`, `192.168.200.8` |
| NTP servers | `192.168.200.7`, `192.168.200.8` |
| **Foundation Load Balancer** | |
| Type | Foundation Load Balancer |
| Name | `flb-lab-supervisor` |
| Appliance size | Medium |
| Layout | Two-Arm |
| **FLB – Management Network** | |
| Network name | `flb-vlan195-vks-management` |
| IP range | `192.168.195.20` – `192.168.195.199` |
| **FLB – Virtual Server Network** | |
| Network name | `flb-vlan197-vks-virtualserver` |
| IP range | `192.168.197.20` – `192.168.197.29` |
| **FLB – Transit Network** | |
| Network name | `vlan196-vks-workload` |
| IP range | `192.168.196.11` – `192.168.196.199` |

When everything looks right, click **Finish** to start the deployment.

### 5.5. Deployment Screen Captures and Visual Configuration Reference

See [Chapter 6](#6-supervisor-deployment-screenshot-index) for screenshots of each wizard page.

---

## 6. Supervisor Deployment Screenshot Index

### 6.1. Supervisor Enablement with VDS Networking and Foundation Load Balancer

| Step | Page | Screenshot |
|------|------|------------|
| 01 | Supervisor Management | [01-supervisor-management.png](./screen-captures/supervisor-enablement/01-supervisor-management.png) |
| 02 | vCenter Server and Network | [02-vcenter-server-and-network.png](./screen-captures/supervisor-enablement/02-vcenter-server-and-network.png) |
| 03 | Supervisor Location – zone-based | [03-supervisor-location-zones.png](./screen-captures/supervisor-enablement/03-supervisor-location-zones.png) |
| 04 | Supervisor Location – cluster-based | [04-supervisor-location-cluster.png](./screen-captures/supervisor-enablement/04-supervisor-location-cluster.png) |
| 05 | Storage policies | [05-storage.png](./screen-captures/supervisor-enablement/05-storage.png) |
| 06 | Supervisor management network | [06-management-network.png](./screen-captures/supervisor-enablement/06-management-network.png) |
| 07 | Supervisor workload network | [07-workload-network.png](./screen-captures/supervisor-enablement/07-workload-network.png) |
| 08 | FLB management network | [08-lb-management-network.png](./screen-captures/supervisor-enablement/08-lb-management-network.png) |
| 09 | FLB Virtual Server network | [09-lb-virtual-server-network.png](./screen-captures/supervisor-enablement/09-lb-virtual-server-network.png) |
| 10 | FLB transit network | [10-lb-transit-network.png](./screen-captures/supervisor-enablement/10-lb-transit-network.png) |
| 11 | Foundation Load Balancer settings | [11-load-balancer.png](./screen-captures/supervisor-enablement/11-load-balancer.png) |
| 12 | Ready to Complete – review | [12-ready-to-complete.png](./screen-captures/supervisor-enablement/12-ready-to-complete.png) |
| 13 | Supervisor running – check | [13-lab-supervisor.png](./screen-captures/supervisor-enablement/13-lab-supervisor.png) |


---

## 7. As-Built Configuration Reports

| Report | What it found |
|--------|---------------|
| **03 – Supervisor Configuration**<br>[`03-supervisor-configuration-report-2026-11-29-08-43-14.txt`](./33-supervisor-vds-networking-documentation/output-2026-11-29/03-supervisor-configuration-report-2026-11-29-08-43-14.txt) | Supervisor status, control plane size and networks, zone placement, services and namespaces.<br>`lab-supervisor` was **RUNNING**, with Kubernetes **READY** at `192.168.197.30`.<br>Three MEDIUM control plane VMs were running in zone `domain-c9` on `platformlab-cl01`. |
| **04 – Foundation Load Balancer Configuration**<br>[`04-foundation-load-balancer-configuration-report-2026-11-29-08-43-22.txt`](./33-supervisor-vds-networking-documentation/output-2026-11-29/04-foundation-load-balancer-configuration-report-2026-11-29-08-43-22.txt) | Load balancer placement, node interfaces, health, virtual services, backend endpoints, switches and port groups.<br>`flb-lab-supervisor` had two MEDIUM nodes, both **GREEN**, one **ACTIVE** and one **STANDBY**.<br>Two virtual services were found, on VLANs 195, 196 and 197. |

The Supervisor API got the **first address in the VIP pool** (`192.168.197.30`), which shows FLB handed out VIPs as planned.

---

## 8. References

- [Deploy a Supervisor with Foundation Load Balancer and VDS Networking](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/deploying-vsphere-supervisor-with-foundation-load-balancer/deploy-a-supervisor-with-foundation-load-balancer-and-vds-networking.html) – how to turn on the Supervisor in the vSphere Client.
- [Requirements for Deploying vSphere Supervisor with Foundation Load Balancer](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/deploying-vsphere-supervisor-with-foundation-load-balancer/requirements-for-deploying-vsphere-supervisor-with-foundation-load-balancer.html) – compute, network and IP address prerequisites.
- [Supervisor Architecture with Foundation Load Balancer](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/deploying-vsphere-supervisor-with-foundation-load-balancer/architecture-of-vsphere-supervisor-with-foundation-load-balancer.html) – One-Arm and Two-Arm layouts, appliance placement and high availability.
- [Deploying vSphere Supervisor with Foundation Load Balancer](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/deploying-vsphere-supervisor-with-foundation-load-balancer.html) – documentation overview.
- [Foundation Load Balancer Model](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/design/design-library/vcf-load-balancing-detailed-design/foundation-laod-balancer-detailed-design.html) – design requirements and recommendations.
- [Supervisor Networking](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/vsphere-supervisor-concepts/supervisor-architecture-and-components/supervisor-networking.html) – Supervisor networking and load balancer options.
- [Create a Distributed Switch and Configure Networking](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/administration-sdks-cli-and-tools/introduction-to-vmware-vsphere-powercli/managing-vsphere-with-powercl/vsphere-networking/manage-networking-with-vsphere-distributed-switches/create-and-customize-a-vsphere-distributed-switch.html) – PowerCLI reference for setting up a VDS.
- [Create vSphere Zones for a Multi-Zone Supervisor Deployment](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/deploying-vsphere-supervisor-with-foundation-load-balancer/create-vsphere-zones.html) – zone setup for multi-zone deployments.
- [Create Storage Policies for Supervisor](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/vsphere-supervisor-concepts/supervisor-storage/create-storage-policies-for-vsphere-iaas-control-plane.html) – storage policies used when turning on the Supervisor.
- [Maintaining Foundation Load Balancer](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/deploying-vsphere-supervisor-with-foundation-load-balancer/maintaining-foundation-load-balancer.html) – FLB day-2 operations.

- [KB 438769 – Foundation Load Balancer Architecture, Network Requirements, and FAQ](https://knowledge.broadcom.com/external/article/438769) – FLB ports, traffic paths and firewall requirements.
- [VMware Ports and Protocols](https://ports.broadcom.com/) – connectivity requirements by product and version.
- [vSphere Supervisor Ports and Protocols](https://github.com/vmware/vsphere-supervisor/blob/main/port-and-protocols.md) – Supervisor management and workload network flows.
- [VMware Configuration Maximums](https://configmax.broadcom.com/) – supported limits by product and release.
- [Broadcom Product Interoperability Matrix](https://interopmatrix.broadcom.com/Home) – supported combinations of product versions.
- [Supervisor Network Services – Networking Architecture Overview and Comparison](https://vmware.github.io/vcf-networking-encyclopedia/supervisor/)
