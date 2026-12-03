<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-11-30"
description: Detailed guide to designing and enabling a vSphere Supervisor with Distributed NSX VPC networking (Distributed Transit Gateway and VNA Cluster) in VCF 9.1.1, by hand, with Bash scripts or with Terraform.
keywords: VCF 9.1.1, vSphere Supervisor, NSX VPC, Distributed Transit Gateway, DTGW, Virtual Network Appliance, VNA, Distributed VLAN External Connection, VKS, vSphere Zone, Terraform
lang: en
-->

# Enable a Supervisor with Distributed NSX VPC Networking

This guide shows how to enable a **Supervisor** in VMware Cloud Foundation (VCF) 9.1.1 using **Distributed NSX VPC networking**. In this design, a **Distributed Transit Gateway (DTGW)** connects the VPCs straight to a physical VLAN on every ESX host, and a small **Virtual Network Appliance (VNA) Cluster** provides NAT and load balancing. No NSX Edge Cluster, no Tier-0 gateway and no BGP are needed.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Supervisor enablement is a prerequisite for deploying VKS clusters.

For a shorter version that covers only the requirements, setup steps, screenshots and as-built reports, see the **[short guide](./Readme.md)**.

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

This detailed guide covers all of it: design choices, requirements, the manual path, and how to use the scripts and Terraform. For the manual path only, see the [short guide](./Readme.md).

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Intake Form](#2-intake-form)
3. [Supervisor Networking Architecture and Load Balancer Selection](#3-supervisor-networking-architecture-and-load-balancer-selection)
4. [NSX VPC Networking Architecture: Centralized vs. Distributed Connectivity](#4-nsx-vpc-networking-architecture-centralized-vs-distributed-connectivity)
5. [Supervisor Networking Models: Advantages, Limitations, and Requirements](#5-supervisor-networking-models-advantages-limitations-and-requirements)
6. [Distributed Transit Gateway: Architectural Design Considerations](#6-distributed-transit-gateway-architectural-design-considerations)
7. [Supervisor Network Requirements](#7-supervisor-network-requirements)
8. [Supervisor Deployment Prerequisites and Validation](#8-supervisor-deployment-prerequisites-and-validation)
9. [Network Services with VNA and Avi Load Balancer](#9-network-services-with-vna-and-avi-load-balancer)
10. [Default and Dedicated Transit Gateway Architectures](#10-default-and-dedicated-transit-gateway-architectures)
11. [Configure Distributed Connectivity with the Default Transit Gateway](#11-configure-distributed-connectivity-with-the-default-transit-gateway)
12. [Configure Distributed Connectivity with a Dedicated Transit Gateway](#12-configure-distributed-connectivity-with-a-dedicated-transit-gateway)
13. [Enable the Supervisor in the vSphere Client](#13-enable-the-supervisor-in-the-vsphere-client)
14. [Distributed NSX VPC Connectivity with the Default Transit Gateway - Lifecycle Automation](#14-distributed-nsx-vpc-connectivity-with-the-default-transit-gateway---lifecycle-automation)
15. [Distributed NSX VPC Connectivity with a Dedicated Transit Gateway - Lifecycle Automation](#15-distributed-nsx-vpc-connectivity-with-a-dedicated-transit-gateway---lifecycle-automation)
16. [Supervisor Enablement with NSX VPC Networking - Lifecycle Automation](#16-supervisor-enablement-with-nsx-vpc-networking---lifecycle-automation)
17. [NSX, VPC, and Supervisor Reporting Scripts](#17-nsx-vpc-and-supervisor-reporting-scripts)
18. [NSX VPC Networking and Supervisor Enablement - Terraform Automation](#18-nsx-vpc-networking-and-supervisor-enablement---terraform-automation)
19. [Deployment Screenshot Index](#19-deployment-screenshot-index)
20. [As-Built Configuration Reports](#20-as-built-configuration-reports)
21. [Glossary](#21-glossary)
22. [References](#22-references)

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
3. Check the values against [Chapter 7](#7-supervisor-network-requirements) and [Chapter 8](#8-supervisor-deployment-prerequisites-and-validation).
4. Use the completed form as your input for the manual steps in [Chapters 11 to 13](#11-configure-distributed-connectivity-with-the-default-transit-gateway), or for the scripts and Terraform in Chapters 14 to 18.

The values in this guide are the lab's filled-in example.

---

## 3. Supervisor Networking Architecture and Load Balancer Selection

A Supervisor can use one of three networking models. Two of them use NSX. This chapter introduces the three models, compares them and shows which load balancers work with each. This guide covers the **Distributed NSX VPC** model.

| Networking model | What it is | What it does |
|------------------|------------|--------------|
| **Distributed NSX VPC Networking** | NSX VPCs on the NSX overlay, connected to the outside through a **Distributed Transit Gateway (DTGW)** and a **Distributed VLAN External Connection**. A small **VNA Cluster** provides the stateful services. | Every ESX host sends traffic straight onto an external VLAN, and your physical VLAN gateway does the routing. The VNA Cluster provides outbound NAT and the built-in Layer 4 load balancer (or you use Avi). No NSX Edge Cluster, Tier-0 gateway or BGP. The external VLAN must reach every ESX host. |
| **Centralized NSX VPC Networking** | NSX VPCs on the NSX overlay, connected to the outside through a **Centralized Transit Gateway** that runs on an **NSX Edge Cluster** and a **Tier-0 (or Tier-0 VRF) gateway**. | Traffic in and out of the environment passes through the Edge nodes, which talk to your routers with BGP or static routes. The Edge nodes provide NAT and the built-in NSX load balancer (or you use Avi). Works on Layer 2 or Layer 3 fabrics and supports advanced routing and VPN, but needs more NSX infrastructure. |
| **VDS Networking and Foundation Load Balancer** | A Supervisor without NSX. The control plane and VKS nodes sit on **vSphere Distributed Switch (VDS) port groups** backed by physical VLANs. | Your physical network does all routing, and the VKS nodes use routable VLAN addresses. The **Foundation Load Balancer** (or Avi) provides the Layer 4 VIPs for the Supervisor and VKS. There are no VPCs or NAT, and VCF Automation cannot manage the Supervisor namespaces. The simplest option, suited to VVF, labs and smaller setups. |

### 3.1. Supervisor Networking Architecture Comparison

| Item | Centralized NSX VPC | Distributed NSX VPC (VLAN) | VDS Networking |
|------|---------------------|----------------------------|----------------|
| NSX Manager | Needed | Needed | Not needed |
| NSX Edge Cluster | Needed | Not needed | Not needed |
| Tier-0 / Tier-0 VRF Gateway | Needed | Not needed | Not needed |
| VNA Cluster | Not needed | **Needed for Supervisor** | Not needed |
| External connection type | Centralized | Distributed VLAN | Physical VLAN |
| Transit Gateway | Centralized (CTGW) | Distributed (DTGW) | Not used |
| Workload networking | NSX overlay / VPC subnets | NSX overlay / VPC subnets | VDS VLAN port groups |
| NSX Tunnel Endpoints (TEPs) | Needed | Needed | Not needed |
| Physical network MTU | More than 1600 (1700+ recommended) | More than 1600 (1700+ recommended) | At least 1500 (1600 with FLB) |
| Traffic in and out of the environment | Through NSX Edge nodes | Spread across ESX hosts | Through the physical network |
| Upstream routing | Tier-0 with BGP or static routes | Physical VLAN gateway | Physical VLAN gateway |
| VKS node IP addresses | Private VPC subnets | Private VPC subnets | Workload VLAN subnets |
| Outbound address translation (SNAT) | Done by NSX Edge | Done by VNA | Done outside, if needed |
| VPC network services | Built in | Built in | Not available |
| Built-in load balancer | NSX Edge Load Balancer | VNA Load Balancer | Foundation Load Balancer |
| VMware Avi Load Balancer | Works | Works | Works |
| VCF Automation can create/change/delete namespaces | Yes | Yes | No |

### 3.2. Load Balancer Compatibility and Selection

| Networking design | NSX Edge LB | VNA LB | Foundation LB | VMware Avi LB |
|-------------------|-------------|--------|---------------|---------------|
| Centralized NSX VPC | Yes | – | – | Yes |
| **Distributed NSX VPC (VLAN)** | – | **Yes** | – | **Yes** |
| VDS Networking | – | – | Yes | Yes |

### 3.3. Load Balancer Service Integration

Whichever load balancer you pick handles **all** load-balanced traffic for that Supervisor. You cannot mix them.

| Design | Supervisor API | Supervisor Services | VKS Cluster API | VKS LoadBalancer Services |
|--------|----------------|---------------------|-----------------|---------------------------|
| Centralized VPC + built-in LB | NSX Edge LB | NSX Edge LB | NSX Edge LB | NSX Edge LB |
| Centralized VPC + Avi | Avi SE | Avi SE | Avi SE | Avi SE |
| **Distributed VPC + built-in LB** | **VNA LB** | **VNA LB** | **VNA LB** | **VNA LB** |
| Distributed VPC + Avi | Avi SE | Avi SE | Avi SE | Avi SE |
| VDS + Foundation LB | Foundation LB | Foundation LB | Foundation LB | Foundation LB |
| VDS + Avi | Avi SE | Avi SE | Avi SE | Avi SE |

*Avi SE = Avi Service Engine, the part of Avi that carries the traffic.*

### 3.4. Load Balancer Architecture Comparison

| Item | NSX Edge LB | VNA LB | Foundation LB | VMware Avi LB |
|------|-------------|--------|---------------|---------------|
| How it is deployed | Part of NSX | Part of NSX | Its own appliance | Controller plus Service Engines |
| What carries the traffic | NSX Edge nodes | VNA nodes | FLB appliances | Avi Service Engines |
| What manages it | NSX Manager | NSX Manager | vCenter Server | Avi Controller |
| Layer 4 load balancing | Yes | Yes | Yes | Yes |
| Advanced Layer 7 features | Limited | No (Layer 4 only) | No | Yes |
| Needs separate LB controllers | No | No | No | Yes |
| How it scales | Edge Cluster | VNA Cluster | Per appliance | Service Engine Groups |
| Works natively with VPCs | Yes | Yes | No | Yes |
| Detailed traffic analytics | Limited | Limited | Limited | Yes |
| Web Application Firewall | No | No | No | Yes |
| Global Server Load Balancing | No | No | No | Yes |
| Main purpose | Built-in L4 for centralized VPCs | **Built-in L4 for distributed VPCs** | Simple L4 for VDS Supervisors | Full enterprise load balancing |

### 3.5. Important Things to Know

- **Centralized VPC with Avi:** Avi does **not** remove the need for an NSX Edge Cluster and Tier-0 Gateway.
- **Distributed VPC with Avi:** Avi does **not** remove the need for a VNA Cluster. The VNA still does outbound NAT (see [9.4](#94-vna-dependency-when-using-avi-load-balancer)).
- **Distributed VLAN connectivity:** only the *external* connection uses a VLAN. Workloads still run on NSX overlay networks in this design.
- **Foundation Load Balancer** is only for VDS-based Supervisors.
- **Application load balancing:** the tables above describe the load balancer built into the Supervisor, not ingress controllers you deploy yourself (such as Contour or Istio).
- **Scope:** this comparison covers the three designs above. It does not cover classic NSX segment networking, distributed VXLAN connectivity, or the TEP-less VLAN-backed VPC option that is also available in VCF 9.1.1.

---

## 4. NSX VPC Networking Architecture: Centralized vs. Distributed Connectivity

An NSX VPC can reach the outside world in two ways:

- **Centralized:** traffic leaves through NSX Edge nodes and a Tier-0 gateway, which talk to your routers (usually with BGP).
- **Distributed:** every ESX host connects straight to an external VLAN. Your physical VLAN gateway does the routing. No Edge nodes or Tier-0 are needed.

| Item | Centralized NSX VPC | Distributed NSX VPC (VLAN) |
|------|---------------------|----------------------------|
| External connection type | Centralized External Connection | Distributed VLAN External Connection |
| Transit Gateway | Centralized Transit Gateway (CTGW) | Distributed Transit Gateway (DTGW) |
| Network appliance | NSX Edge Cluster | VNA Cluster (for stateful services) |
| Upstream gateway | Tier-0 / Tier-0 VRF Gateway | Physical VLAN gateway |
| Physical network | Layer 2 or Layer 3 | Layer 2 VLAN |
| Traffic in and out of the environment | Through NSX Edge nodes | Spread across ESX hosts |
| Traffic between workloads | Spread across ESX hosts | Spread across ESX hosts |
| External connectivity | Routed through Tier-0 uplinks | Each host connects straight to the external VLAN |
| External routing protocol | BGP or static routes | None needed |
| External IP blocks | Routed through the Tier-0 | Taken from the external VLAN subnet |
| Stateful services (NAT, LB) | NSX Edge nodes | VNA nodes |
| Stateless 1:1 NAT (External IP) | Supported | Done on the ESX host, no VNA needed |
| NSX Edge Cluster needed | Yes | No |
| Tier-0 Gateway needed | Yes | No |
| VNA Cluster needed | No | Depends on the services you need (always for a Supervisor) |
| Typical use | Advanced routing, central exit point | Direct VLAN connectivity, traffic spread across hosts |

**In short:** distributed connectivity removes the Edge Cluster, Tier-0 and BGP. In exchange, the external VLAN must reach every ESX host, and you need a VNA Cluster for NAT and load balancing.

---

## 5. Supervisor Networking Models: Advantages, Limitations, and Requirements

A side-by-side look at the three designs.

| Item | NSX VPC Distributed | NSX VPC Centralized | VDS Networking |
|------|---------------------|---------------------|----------------|
| **Profile** | **Simple – recommended** | Advanced – enterprise | Traditional – no NSX |

### 5.1. Advantages

| Item | NSX VPC Distributed | NSX VPC Centralized | VDS Networking |
|------|---------------------|---------------------|----------------|
| Architecture | No NSX Edge or Tier-0 needed | Flexible external connections | No NSX at all |
| Routing | No BGP needed | Advanced external routing | Normal physical network routing |
| Physical network | Easy VLAN setup | Works with L2 and L3 networks | Standard VLANs |
| Traffic flow | Spread across ESX hosts | Central path in and out | Straight onto the physical network |
| VCF Automation | Fully supported | Fully supported | Not the main goal |
| Network services | Most VPC services | All VPC services | Built-in load balancing |
| Network setup | Self-service VPC subnets | Self-service VPC subnets | Familiar VDS port groups |
| IP address use | Private IPs for VKS nodes | Private IPs for VKS nodes | Normal VLAN IP addresses |
| Scale | High | High | Best for smaller setups |
| Security | Isolated private workload networks | Isolated private workload networks | Uses your existing physical security |
| High availability | Easy multi-cluster setup | Easy multi-cluster setup | Standard vSphere HA |
| Day-to-day work | Less NSX to look after | More design freedom | Familiar vSphere networking |

### 5.2. Limitations

| Item | NSX VPC Distributed | NSX VPC Centralized | VDS Networking |
|------|---------------------|---------------------|----------------|
| Physical network | Needs shared L2 VLANs | Harder to connect physically | Needs shared L2 VLANs |
| Infrastructure | Needs NSX Manager and VNA Cluster | Needs NSX Manager and Edge Cluster | Needs its own load balancer |
| Routing | Limited external routing options | Needs Tier-0 and upstream routing | Depends on the physical network |
| VPN | No built-in VPC VPN | Extra setup needed | No built-in VPC VPN |
| Stateful services | Limited by VNA Cluster size | Limited by Edge Cluster size | Must come from outside |
| IP address use | Needs external IPs for NAT and VIPs | Needs external IPs for NAT and VIPs | VKS nodes need routable IPs |
| Security | Needs NSX security policies | Needs NSX security policies | VKS nodes sit on routable networks |
| VCF Automation | No major limits | No major limits | Cannot manage Supervisor namespaces |
| Network services | Stateful services depend on the VNA Cluster | More dependencies | No VPC subnets, routes or NAT |
| Scale | Limited by L2 network design | Need to plan Edge capacity | Limited by subnet size |
| High availability | VNA must be resilient | Edge must be resilient | All clusters must share the VDS |
| Day-to-day work | Look after NSX and VNA | Look after NSX, Edge and routing | Look after VLANs and IP pools |

### 5.3. Requirements

| Item | NSX VPC Distributed | NSX VPC Centralized | VDS Networking |
|------|---------------------|---------------------|----------------|
| NSX Manager | Needed | Needed | Not needed |
| NSX host preparation | Needed | Needed | Not needed |
| NSX overlay networking | Needed | Needed | Not needed |
| Host TEPs | Needed | Needed | Not needed |
| NSX Edge Cluster | Not needed | Needed | Not needed |
| Tier-0 / Tier-0 VRF | Not needed | Needed | Not needed |
| VNA Cluster | Needed for Supervisor | Not needed | Not needed |
| Transit Gateway | Distributed | Centralized | Not used |
| External connection | Distributed VLAN connection | Centralized connection | Physical VLANs |
| Connectivity profile | Needed | Needed | Not used |
| External IP blocks | Needed | Needed | Not used |
| Private IP blocks | Needed | Needed | Not used |
| Physical network | Layer 2 VLANs | Layer 2 or Layer 3 | Layer 2 VLANs |
| Physical network MTU | More than 1600 bytes (1700+ recommended) | More than 1600 bytes (1700+ recommended) | At least 1500 bytes (1600 with FLB) |
| External VLAN access | On every ESX host used | On NSX Edge uplinks | On every ESX host used |
| Management network | Management VLAN and VDS port group | Management VLAN and VDS port group | Management VLAN and VDS port group |
| Workload network | NSX VPC private subnets | NSX VPC private subnets | Workload VLAN and VDS port group |
| Upstream gateway | Physical VLAN gateway | Tier-0 plus upstream router | Physical VLAN gateway |
| BGP | Not needed | Recommended | Not needed |
| Outbound NAT | Done by VNA | Done by NSX Edge | Done outside, if needed |
| Built-in load balancer | VNA Load Balancer | NSX Edge Load Balancer | Foundation Load Balancer |
| IP address planning | Management, TEP, private and external pools | Management, TEP, private, external and Edge uplink pools | Management, workload and VIP pools |

### 5.4. Which One to Choose

| Item | NSX VPC Distributed | NSX VPC Centralized | VDS Networking |
|------|---------------------|---------------------|----------------|
| How hard to deploy | **Medium** | High | Low |
| How much infrastructure | **Medium** | High | Low |
| Network flexibility | High | Very high | Limited |
| Workload isolation | VPC isolation | VPC isolation | VLAN isolation |
| VCF integration | High | High | Limited |
| Best for | **Standard VCF and VKS setups** | Complex enterprise networks | VVF, labs and smaller setups |
| Choose it when | **You have a Layer 2 network** | You need advanced routing or VPN | You do not need NSX |

---

## 6. Distributed Transit Gateway: Architectural Design Considerations

With a Distributed Transit Gateway, each ESX host sends traffic straight onto an external VLAN. Your physical VLAN gateway handles routing to the rest of the network. Workloads still live in private NSX VPC subnets on the NSX overlay.

### 6.1. Virtual Network Appliance (VNA) Dependency

The DTGW removes the need for NSX Edge nodes and a Tier-0 gateway. But **stateful services** still need a home. Outbound NAT (SNAT), inbound NAT (DNAT) and the built-in load balancer all run on the **VNA Cluster**.

When you plan the VNA Cluster, think about: where the appliances run, what size they are, how much traffic they can handle, how they stay available, how you upgrade them, and how they recover from failure.

Treat the VNA Cluster as **critical shared infrastructure**. Give it enough capacity and redundancy for today's workloads and future growth.

### 6.2. Physical Network Topology Requirements

The Distributed VLAN External Connection needs **Layer 2 access to the external VLAN from every ESX host** where the workloads may run.

- If your cluster spans several racks, the external VLAN must reach every rack.
- A multi-rack design that uses **only Layer 3** between racks does **not** work with this model.

When you design the physical network, check: VLAN availability, redundancy, MTU consistency (more than 1600 bytes end to end for NSX overlay traffic, 1700 or more recommended), and VM mobility.

### 6.3. Distributed Traffic Forwarding and Stateful Services

The DTGW keeps traffic **on the ESX hosts** wherever it can, even when a VNA Cluster is attached.

- **Handled on the ESX host:** normal Layer 2 and Layer 3 forwarding, and stateless 1:1 NAT (External IP).
- **Sent through the VNA:** only traffic that needs stateful NAT or the built-in load balancer.

You keep the speed and scale of distributed forwarding, and only the traffic that really needs a stateful service passes through the VNA.

### 6.4. IP Address Management and Planning

Plan your IP addresses carefully. Check address ranges, subnet sizes and overlap rules for all of these:

- The physical external VLAN subnet
- External IP blocks
- Public VPC subnets
- Private VPC IP blocks and subnets
- Transit Gateway IP blocks
- VNA management networks
- Load balancer VIPs

All ranges must sit inside the right subnet and must not overlap where the rules forbid it. A wrong or clashing range can break connectivity even when NSX and the physical network are otherwise set up correctly.

This becomes more important as you add more VPCs, Transit Gateways and External Connections.

### 6.5. High Availability and Workload Mobility

Distributed external connectivity depends on the physical network **quickly learning where a VM is** after it moves or after a failure.

**Test failures, not just normal running.** Check what happens when:

- a VM moves to another host (vMotion)
- a physical uplink fails
- an ESX host fails
- a VNA node fails
- the network recovers

Pay special attention to how fast the physical network settles, MAC address learning, ARP/RARP updates, whether services stay up, and how quickly traffic returns.

A connection test while everything is healthy is **not enough** to prove the design is resilient.

### 6.6. Design Considerations Summary

| Area | What you need to do |
|------|---------------------|
| VNA infrastructure | Plan where it runs, its size, capacity, availability and upgrades. |
| Physical network layout | Give every ESX host the same Layer 2 access to the external VLAN. |
| Physical network MTU | Keep the MTU the same along the whole path: more than 1600 bytes, 1700 or more recommended. |
| Distributed forwarding | Keep eligible traffic on the ESX hosts. |
| Stateful services | Size the VNA Cluster for your NAT and load balancing needs. |
| IP address management | Keep a clear, checked IP plan that can grow. |
| Scale | Watch VPC, Transit Gateway, VLAN and VNA capacity limits. |
| High availability | Build in redundancy for compute, network and VNA. |
| VM mobility | Test vMotion, MAC learning and physical network recovery. |
| Failure and recovery | Test infrastructure failures, service continuity and recovery. |
| Lifecycle | Include NSX and VNA upgrades in normal operations. |

---

## 7. Supervisor Network Requirements

This chapter lists everything you need before deploying a Supervisor with Distributed NSX VPC networking in VCF 9.1.1.

**Need level:** *Required* = must have. *Recommended* = strongly advised. *Conditional* = only in some designs (for example, only with Avi). *Optional* = use it if it helps you.

### 7.1. Management Network Requirements

| Item | What is needed | Need level |
|------|----------------|------------|
| Supervisor management IPs | **5 IPs in a row.** A three-node control plane uses them as: 3 control plane VM IPs, 1 floating management IP, 1 IP reserved for lifecycle operations. | Required |
| Management network | Select the management port group and give its subnet and default gateway. Use the matching VLAN ID if the port group is VLAN-backed. | Required |
| Management connectivity | The Supervisor must reach vCenter, the ESX hosts, NSX Manager and, if used, the Avi management network. | Required |
| DNS and NTP | Reachable DNS and NTP servers. Use the same NTP source as NSX Manager. | Required |
| Supervisor API FQDN | Set an FQDN if clients will reach the Supervisor API by name. | Optional |
| VNA management IPs | One management IP and a unique FQDN per VNA node. Static IPs or DHCP. | Required |

### 7.2. Workload Network and IP Addressing Requirements

| Item | What is needed | Need level |
|------|----------------|------------|
| Kubernetes Services CIDR | A private /16, unique to the Supervisor. Must not overlap other network ranges. | Required |
| Private Transit Gateway IP Block | A /26 or larger block for traffic between VPCs. Default: `172.31.0.0/16`. | Required |
| Private VPC CIDR | A /25 or larger block for private VPC subnets. Default: `172.30.0.0/16`. | Required |
| Avi Service Engine CIDR | With Avi, reserve a /26 inside the Private VPC CIDR for the Service Engines. | Conditional |
| External IP Block | The external VLAN subnet, or a CIDR inside it. Size it for the Supervisor API VIP, workload VIPs, NAT and public VPC subnets. | Required |

### 7.3. VPC Network Requirements

| Item | What is needed | Need level |
|------|----------------|------------|
| External VLAN and gateway | Make the dedicated external VLAN available to **every participating ESX host**. Use the physical router's gateway IP and prefix. Turn off ICMP redirects and allow forwarding back out the same VLAN. | Required |
| Distributed Transit Gateway | Attach the Distributed VLAN connection to the gateway. The physical VLAN gateway provides external routing, with no NSX Edge Cluster or Tier-0 gateway. | Required |
| ESX TEP network | Host TEPs must reach each other with an end-to-end MTU **greater than 1600 bytes**. | Required |
| NSX Project | Select the Supervisor's NSX project. The **Default** project is fine. | Required |
| VNA Cluster | A healthy, registered VNA cluster with at least one node, sized for the expected workload. | Required |
| VNA high availability | Deploy two VNA nodes. | Recommended |
| VPC Connectivity Profile | Select the Distributed Transit Gateway, External IP Block, Private Transit Gateway IP Block and VNA Cluster. Turn on Default Outbound NAT (Auto SNAT). | Required |

### 7.4. Load Balancer Network Requirements

| Item | What is needed | Need level |
|------|----------------|------------|
| Load balancer | The built-in NSX VNA load balancer for Layer 4 services, or Avi Load Balancer. | Required |
| VIP allocation | The Supervisor API VIP and workload VIPs come from the External IP Block. | Required |
| Avi integration | With Avi, register the Controller with NSX and turn on VPC mode in the Avi NSX Cloud **before** you activate the Supervisor. | Conditional |
| Avi Controller IPs | 1 management IP for a standalone Controller, or 3 node IPs and 1 cluster VIP for a three-node cluster. | Conditional |
| Avi Service Engine management | The Service Engines must reach the Controllers over the management network. | Conditional |
| Avi Service Engine data | Use the VPC Services subnet for Service Engine data traffic. | Conditional |

### 7.5. IP Addressing Requirements Summary

| Network / IP pool | How much | Scope |
|-------------------|----------|-------|
| Supervisor management network | 5 consecutive reserved management IPs | Per Supervisor |
| Supervisor workload network | 1 IP per control plane VM, plus spare capacity for rolling replacement | Supervisor system VPC |
| VNA management network | 1 management IP per VNA node | Per VNA node |
| NSX host TEP network | 1 IP per configured host TEP | Per ESX host |
| External data plane network | Dedicated VLAN subnet and physical gateway IP | Per Distributed Connection |
| External IP Block | All or part of the external VLAN subnet. Size for VIPs, NAT and public VPC subnets. Leave out IPs already in use. NSX leaves out the physical gateway IP automatically. | Per VPC Connectivity Profile |
| Private Transit Gateway IP Block | /26 or larger. Default `172.31.0.0/16`. | Per Transit Gateway |
| Private VPC CIDR | /25 or larger. Default `172.30.0.0/16`. | Per VPC |
| Supervisor Kubernetes Services CIDR | Unique, non-overlapping private /16 | Per Supervisor |
| Supervisor API VIP | 1 VIP from the External IP Block | Per Supervisor |
| VPC Default Outbound SNAT IP | 1 IP from an External IP Block when Default Outbound NAT is on | Per VPC |
| VKS cluster API VIP | 1 VIP from the External IP Block | Per VKS cluster |
| VKS control plane and worker IPs | 1 IP per node interface. Leave room for scaling and rolling upgrades. | Per VKS cluster |
| VKS Pod CIDR | Sized for the CNI and expected pod count. Must not overlap the Services CIDR or other networks the cluster must reach. | Per VKS cluster |
| VKS Services CIDR | Sized for `ClusterIP` services. Must not overlap the Pod CIDR or other networks the cluster must reach. | Per VKS cluster |
| Kubernetes `LoadBalancer` VIPs | Usually 1 VIP from the External IP Block per exposed `LoadBalancer` service | Per `LoadBalancer` service |
| Avi Controller management IPs | 1 IP standalone. For HA, 3 node IPs and 1 cluster VIP. | Per Avi deployment |
| Avi Service Engine data subnet | A /26 inside the Supervisor Private VPC CIDR when using Avi | Supervisor VPC with Avi |
| Avi Service Engine management IPs | 1 IP per Service Engine. Size the pool for the peak engine count. | Per SE management subnet |

---

## 8. Supervisor Deployment Prerequisites and Validation

These are the checks we ran and the values we found in the lab before deploying. They were captured during the **Default Transit Gateway** test run ([Chapter 11](#11-configure-distributed-connectivity-with-the-default-transit-gateway)). With the Dedicated option the lab Supervisor runs on, the gateway is `Distributed TGW` and the profile is `distributed-tgw-connectivity-profile`; every other value is the same (see [13.4](#134-review-and-activate-the-supervisor)).

| Requirement | Result / value |
|-------------|----------------|
| vCenter login | Endpoint: `https://192.168.200.40`<br>User: `administrator@vsphere.local` |
| Supervisor support | Supervisor supported: True<br>`namespaces_supported`: True<br>`namespaces_licensed`: True |
| vSphere HA and DRS | Cluster: `platformlab-cl01`<br>HA: On<br>DRS: On (Fully Automated) |
| vCenter Server address | `192.168.200.40` |
| NSX host preparation | Cluster: `platformlab-cl01`<br>Result: Successful<br>All hosts in the cluster are prepared for NSX networking. |
| VNA Cluster | Name: `vna-cl01`<br>Needed for Distributed NSX VPC Supervisor networking<br>Management IPs needed: 2<br>Management network: management VLAN |
| Distributed VLAN External Connection | Name: `distributed-vlan-connection-208`<br>Type: Distributed VLAN<br>VLAN ID: 208<br>Physical gateway: `192.168.208.1/24`<br>Attached to: Default Transit Gateway |
| Distributed Transit Gateway (DTGW) | Name: Default Transit Gateway<br>Type: Distributed<br>External connection: `distributed-vlan-connection-208` |
| External IP Block | Name: `mgmt-vpc-external`<br>CIDR: `192.168.208.0/24`<br>Depends on: the Distributed VLAN External Connection<br>Rule: must match the external connection's gateway subnet |
| Distributed VPC Connectivity Profile | Name: Default VPC Connectivity Profile<br>Profile ID: `default`<br>NSX Project: Default<br>Transit Gateway: Default Transit Gateway<br>External IP Block: `mgmt-vpc-external`<br>Private TGW IP Block: `mgmt-vpc-private-trgw`<br>VNA Cluster: `vna-cl01`<br>VNA Cluster ID: `B5F5AD6E-EA99-4930-941E-D448DEB10855`<br>North-South Services: On<br>Outbound NAT: On |

---

## 9. Network Services with VNA and Avi Load Balancer

This chapter covers a vSphere Supervisor on VCF 9.1.1 with Full Stack NSX VPC networking and a Distributed VLAN connection. Use **one** integrated load balancer for the Supervisor: the native VNA Load Balancer or VMware Avi Load Balancer.

### 9.1. Network Component Responsibilities

| Component | What it does | Need level |
|-----------|--------------|------------|
| Distributed Transit Gateway | Routes between connected VPCs and the external network. | Required |
| Distributed VLAN Connection | Connects the DTGW to the external VLAN and its physical gateway. | Required |
| Physical VLAN gateway | Routes traffic beyond the external VLAN. | Required |
| VNA Cluster | Runs stateful NAT, and hosts the native load balancer when used. | Required |
| Native VNA Load Balancer | Integrated Layer 4 load balancing for the Supervisor and VKS. | Native option |
| VMware Avi Load Balancer | Integrated load balancing, plus advanced Layer 7 features for applications set up to use them. | Avi option |
| Avi Controller | Manages Avi configuration and orchestrates the Service Engines. | Avi only |
| Avi Service Engines | Process traffic for Avi virtual services and VIPs. | Avi only |

### 9.2. Network Services Placement

| Service | Native VNA Load Balancer | VMware Avi Load Balancer |
|---------|--------------------------|--------------------------|
| Routing inside a VPC | Distributed VPC Gateway on ESX | Distributed VPC Gateway on ESX |
| Routing between VPCs | Distributed Transit Gateway | Distributed Transit Gateway |
| External routing | DTGW and physical VLAN gateway | DTGW and physical VLAN gateway |
| Default Outbound NAT (Auto-SNAT) | VNA Cluster | VNA Cluster |
| Custom stateful SNAT / DNAT | VNA Cluster, when configured | VNA Cluster, when configured |
| Stateless External IP (1:1 NAT) | ESX host data plane | ESX host data plane |
| Supervisor and VKS API VIPs | Native VNA Load Balancer | Avi Service Engines |
| Supervisor and VKS `LoadBalancer` services | Native VNA Load Balancer | Avi Service Engines |
| Layer 7 application routing | In-cluster ingress or Gateway API controller behind a Layer 4 VIP | Avi Service Engines when set up for Layer 7, for example through AKO |
| Advanced analytics, WAF and GSLB | Outside the native Layer 4 feature set | Available with the matching Avi entitlement and configuration |

### 9.3. Infrastructure Dependencies

| Component | Native VNA Load Balancer | VMware Avi Load Balancer |
|-----------|--------------------------|--------------------------|
| NSX Manager and ESX TEP network | Required | Required |
| Distributed VLAN Connection and DTGW | Required | Required |
| VPC Connectivity Profile | Required | Required |
| External and Private TGW IP Blocks | Required | Required |
| VNA Cluster and North-South Services | Required | **Required** |
| Default Outbound NAT | On for the Supervisor | On for the Supervisor |
| Load balancer infrastructure | Native load balancer on the VNA Cluster. Use two VNAs for active/standby high availability. | Avi Controller, Service Engine Group and Service Engines |
| Avi NSX integration | — | Register Avi with NSX and turn on VPC mode before Supervisor activation. |
| Avi Service Engine networking | — | Use the VPC Services subnet for data. Give the Service Engines management access to the Controller. |
| NSX Edge Cluster and Tier-0 Gateway | None for Distributed VLAN routing | None for Distributed VLAN routing |

> Use an **NSX VLAN segment** for Avi Service Engine management to keep this design Edge-free. An NSX overlay segment for Service Engine management brings in an NSX Edge Cluster and Tier-1 gateway dependency.

### 9.4. VNA Dependency When Using Avi Load Balancer

Choosing Avi does **not** remove the VNA Cluster. Keep the VNA Cluster assigned to the Supervisor's VPC Connectivity Profile, with North-South Services and Default Outbound NAT turned on. Avi Service Engines handle traffic sent to Avi VIPs. The VNA Cluster handles private workload egress that uses Auto-SNAT, and any configured stateful NAT.

**Who handles which traffic:**

| Traffic | Handled by |
|---------|------------|
| A private VKS node pulls an image from an outside registry using Default Outbound NAT | VNA Cluster – outbound SNAT |
| A client connects to a Supervisor, VKS or application VIP | Avi Service Engines – load balancing |
| A workload uses an NSX External IP | ESX host – stateless 1:1 NAT |
| Private-TGW subnets in different VPCs talk through the same DTGW | Distributed Transit Gateway – routing between VPCs |
| Workloads on different subnets in one VPC talk to each other | Distributed VPC Gateway – routing between subnets |

---

## 10. Default and Dedicated Transit Gateway Architectures

VCF 9.1.1 supports two ways to enable a vSphere Supervisor with Full Stack NSX VPC networking and a Distributed VLAN connection. Both use a Distributed Transit Gateway (DTGW), External and Private Transit Gateway IP Blocks, and a Virtual Network Appliance (VNA) Cluster.

- **Default (Chapter 11)** uses the **Setup Network Connectivity** wizard to configure the **Default Transit Gateway** and the default VPC Connectivity Profile.
- **Dedicated (Chapter 12)** uses individual vSphere Client workflows to configure a **dedicated Distributed Transit Gateway** and VPC Connectivity Profile.

With either one, check the VNA Cluster, North-South Services and Default Outbound NAT on the selected profile **before** you activate the Supervisor.

### 10.1. Configuration Comparison

| Item | Default (Chapter 11) | Dedicated (Chapter 12) |
|------|----------------------|------------------------|
| Configuration workflow | Setup Network Connectivity wizard | Individual configuration in the vSphere Client |
| Transit Gateway | Default Transit Gateway | `Distributed TGW` |
| Connection type | Distributed VLAN | Distributed VLAN |
| VPC Connectivity Profile | `default` | `distributed-tgw-connectivity-profile` |
| NSX Project | Default project | Default or a designated NSX project |
| Network Span | Default Span in this walkthrough | Default Span or a selected span |
| Distributed VLAN connection | Created through the wizard | Create, or reuse an eligible connection |
| External and Private TGW IP Blocks | Create or select in the wizard | Create or select for the profile |
| VNA Cluster | Deployed and sized through the wizard | Deploy, or reuse a compatible cluster |
| North-South Services and Auto-SNAT | Check on the default profile and turn on if needed before activation | Turn on in the selected profile before activation |
| Load balancer | Native VNA LB or Avi, see [Chapter 9](#9-network-services-with-vna-and-avi-load-balancer) | Native VNA LB or Avi, see [Chapter 9](#9-network-services-with-vna-and-avi-load-balancer) |
| Automation | Bash scripts ([Chapter 14](#14-distributed-nsx-vpc-connectivity-with-the-default-transit-gateway---lifecycle-automation)) | Bash scripts ([Chapter 15](#15-distributed-nsx-vpc-connectivity-with-a-dedicated-transit-gateway---lifecycle-automation)) and Terraform ([Chapter 18](#18-nsx-vpc-networking-and-supervisor-enablement---terraform-automation)) |
| Cleanup | Restore the earlier default configuration after checking for active consumers | Remove unused dedicated objects and keep shared dependencies |

### 10.2. Architecture Selection

| Situation | Preferred approach |
|-----------|--------------------|
| Initial setup using the project defaults | Default architecture and guided setup. |
| An existing gateway or profile is in use | Dedicated resources, if the existing settings must be kept. |
| Specific host scope or resource bindings | Dedicated architecture, to manage those settings explicitly. |
| A separate change and cleanup lifecycle | Dedicated architecture, keeping track of shared dependencies. |
| Lab, repeatable deployment or automation | Either one. Choose based on who owns the gateway and profile. |

### 10.3. Default Connectivity Architecture

Use this approach when the Default project is meant to provide connectivity for the Supervisor. The Setup Network Connectivity wizard configures the Distributed VLAN connection, links the IP blocks and deploys the VNA Cluster. Chapter 11 uses the Default Span for this deployment.

If the Default Transit Gateway or profile is already in use, review its current connection type and the VPCs that reference it before you change anything. During Supervisor activation, select the Default project and the `default` VPC Connectivity Profile.

**Deployment reference:** [Chapter 11 – Configure Distributed Connectivity with the Default Transit Gateway](#11-configure-distributed-connectivity-with-the-default-transit-gateway)

### 10.4. Dedicated Connectivity Architecture

Use this approach when the Supervisor needs a separately managed gateway and profile. Chapter 12 creates a gateway named `Distributed TGW` and configures a profile named `distributed-tgw-connectivity-profile` that references it. These names are examples used in this guide.

Create or reuse a Distributed VLAN connection, IP blocks and a compatible VNA Cluster. Confirm that the selected Network Span covers the participating vSphere clusters and that the external VLAN reaches their ESX hosts. If several DTGWs share the external VLAN, use non-overlapping allocations for public subnets and External IPs.

During Supervisor activation, select the NSX project and the dedicated profile. The same resource links can be managed with scripts or Terraform. Before cleanup, check which VPCs and other resources still reference the gateway, profile or shared dependencies.

**Deployment reference:** [Chapter 12 – Configure Distributed Connectivity with a Dedicated Transit Gateway](#12-configure-distributed-connectivity-with-a-dedicated-transit-gateway)

> **This lab's Supervisor uses the Dedicated architecture** (`Distributed TGW` and `distributed-tgw-connectivity-profile`). Both procedures were tested.

---

## 11. Configure Distributed Connectivity with the Default Transit Gateway

This chapter uses the **Setup Network Connectivity** wizard in the vSphere Client. It builds everything around the existing Default Transit Gateway and Default VPC Connectivity Profile.

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | External and Private IP Blocks | Create the External IP Block and the Private Transit Gateway IP Block. |
| 2 | Setup Network Connectivity | Run the wizard: choose Distributed VLAN, set the VLAN, gateway and IP blocks, and size and place the VNA Cluster. Then review and deploy. |
| 3 | Post-deployment | Check the new external connection and turn on Default Outbound NAT. |
| 4 | Validate | Check everything is healthy and ready for the Supervisor. |

### 11.1. Configure External and Private IP Blocks

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → IP Blocks → Add IP Address Block
```

#### 11.1.1. Configure the External IP Block

| Setting | Value |
|---------|-------|
| IP block type | VPC External IP Block |
| Action | Create new |
| Name | `mgmt-vpc-external` |
| Visibility | External |
| CIDR | `192.168.208.0/24` |

> The External IP Block must sit inside the external VLAN subnet (`192.168.208.0/24`).

#### 11.1.2. Configure the Private Transit Gateway IP Block

| Setting | Value |
|---------|-------|
| IP block type | Private – Transit Gateway IP Block |
| Action | Create new |
| Name | `mgmt-vpc-private-trgw` |
| Visibility | Private |
| CIDR | `172.21.0.0/16` |

### 11.2. Setup Network Connectivity - Guided Workflow

The wizard creates the Distributed VLAN External Connection, attaches it to the Default Transit Gateway, deploys the VNA Cluster, and updates the Default VPC Connectivity Profile.

**Where to click in the vSphere Client:**

```
Inventory → Hosts and Clusters
mgmt-vcsa.platformlab.vcf → Networks → Transit Gateways → Setup Network Connectivity → Distributed VLAN Connection
```

#### 11.2.1. Transit Gateway Connectivity

| Setting | Value |
|---------|-------|
| Gateway name | Default Transit Gateway |
| Connection type | Distributed VLAN Connection |

#### 11.2.2. External Network Connectivity

| Setting | Value |
|---------|-------|
| Connection type | Distributed VLAN Connection |
| VLAN ID | 208 |
| Gateway CIDR (IPv4) | `192.168.208.1/24` |
| VPC External IP Blocks | `mgmt-vpc-external` |
| Private – Transit Gateway IP Blocks | `mgmt-vpc-private-trgw` |

#### 11.2.3. VPC Services - Virtual Network Appliance Sizing

Pick a VNA size based on expected traffic and the services you need. **This lab uses Large.**

| Size | vCPU | Memory | Good for |
|------|------|--------|----------|
| Small | 2 | 4 GB | Small setups with little traffic. |
| Medium | 4 | 8 GB | Medium setups needing L2–L4 services and about 2–10 Gbps in total. |
| Large | 8 | 32 GB | Larger setups with more traffic and more service processing. |
| Extra Large | 16 | 64 GB | Setups needing advanced NSX services and the most capacity. |

#### 11.2.4. Configure the Virtual Network Appliance Cluster

| Setting | Value |
|---------|-------|
| VNA Cluster name | `vna-cl01` |
| Appliance size | Large |
| Number of appliances | 2 |
| vSphere cluster | `platformlab-cl01` |

#### 11.2.5. Configure the First VNA Appliance

| Setting | Value |
|---------|-------|
| Node name (FQDN) | `mgmt-nsx-vna01.platformlab.vcf` |
| vSphere cluster | `platformlab-cl01` |
| Host group affinity | No |
| Appliance size | Large |
| **Management network** | |
| IP address type | IPv4 only |
| IP assignment | Static |
| Management CIDR | `192.168.200.47/24` |
| Default gateway | `192.168.200.1` |
| Port group | `SDDC-DPortGroup-VM-Mgmt` |

#### 11.2.6. Configure the Second VNA Appliance

Clone the first appliance, then change the name and IP address.

| Setting | Value |
|---------|-------|
| Clone from | `mgmt-nsx-vna01.platformlab.vcf` |
| Node name (FQDN) | `mgmt-nsx-vna02.platformlab.vcf` |
| vSphere cluster | `platformlab-cl01` |
| Host group affinity | No |
| Appliance size | Large |
| **Management network** | |
| IP address type | IPv4 only |
| IP assignment | Static |
| Management CIDR | `192.168.200.48/24` |
| Default gateway | `192.168.200.1` |
| Port group | `SDDC-DPortGroup-VM-Mgmt` |

#### 11.2.7. Review and Deploy

Check the settings on the **Review and Deploy** page, then click **Deploy**.

| Setting | Value |
|---------|-------|
| **Transit Gateway Connectivity** | |
| Gateway name | Default Transit Gateway |
| Connection type | Distributed VLAN Connection |
| **External Network Connectivity** | |
| VLAN ID | 208 |
| Gateway CIDR (IPv4) | `192.168.208.1/24` |
| External IP Block | `mgmt-vpc-external` (`192.168.208.0/24`) |
| Private Transit Gateway IP Block | `mgmt-vpc-private-trgw` (`172.21.0.0/16`) |
| **VPC Services** | |
| VNA Cluster name | `vna-cl01` |
| VNA nodes | 2 |
| Appliance size | Large (8 vCPU, 32 GB each) |
| vSphere cluster | `platformlab-cl01` |
| **VNA Management Network** | |
| VNA appliance 01 | `mgmt-nsx-vna01.platformlab.vcf` – `192.168.200.47/24` |
| VNA appliance 02 | `mgmt-nsx-vna02.platformlab.vcf` – `192.168.200.48/24` |
| Default gateway | `192.168.200.1` |
| Port group | `SDDC-DPortGroup-VM-Mgmt` |

#### 11.2.8. What the Wizard Creates

| Component | Result |
|-----------|--------|
| Distributed VLAN External Connection | Creates `distributed-vlan-connection-208` on VLAN 208 with gateway `192.168.208.1/24`. |
| Default Transit Gateway | Attaches the new external connection to it. |
| External IP Block | Links `mgmt-vpc-external` to the Default VPC Connectivity Profile. |
| Private Transit Gateway IP Block | Links `mgmt-vpc-private-trgw` to the Default VPC Connectivity Profile. |
| VNA Cluster | Deploys `vna-cl01` with two Large appliances. |
| Default VPC Connectivity Profile | Updated with the gateway, IP blocks, VNA Cluster and network services. |
| North-South Services | Turned on. |
| Default Outbound NAT | **Off** after the wizard. You must turn it on yourself (see [11.2.10](#11210-configure-default-outbound-nat)). |

#### 11.2.9. Verify the Distributed VLAN External Connection

Open the **External Connections** page and check the connection the wizard created.

| Setting | Expected value |
|---------|----------------|
| Name | `distributed-vlan-connection-208` |
| Type | Distributed VLAN Connection |
| VLAN ID | 208 |
| Physical gateway | `192.168.208.1/24` |
| Attached Transit Gateway | Default Transit Gateway |
| Physical connectivity | Reachable from every ESX host in use |

#### 11.2.10. Configure Default Outbound NAT

Edit the Default VPC Connectivity Profile and turn on **Default Outbound NAT**.

Default Outbound NAT lets workloads on private VPC subnets reach the outside world. Their traffic leaves with an address taken from the External IP Block (source NAT, or SNAT).

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → Connectivity Profiles → default → Edit
```

| Setting | Expected value |
|---------|----------------|
| NSX Project | Default |
| VPC Connectivity Profile | `default` |
| Transit Gateway | Default Transit Gateway |
| External IP Block | `mgmt-vpc-external` |
| Private Transit Gateway IP Block | `mgmt-vpc-private-trgw` |
| VNA Cluster | `vna-cl01` |
| North-South Services | On |
| Default Outbound NAT | **On** |
| External IP Block for outbound NAT | `mgmt-vpc-external` |

### 11.3. Post-Deployment Infrastructure Validation

Check everything **before** you turn on the Supervisor. This list applies to both the Default and Dedicated options.

| Part | What to check |
|------|---------------|
| Distributed VLAN External Connection | Type, VLAN ID, physical gateway and subnet match the design. |
| External IP Block | CIDR, free addresses, fits inside the external VLAN subnet, linked to the profile. |
| Private Transit Gateway IP Block | CIDR, free addresses, linked to the profile. |
| Private VPC IP Block | CIDR, allocation and free addresses, where used. |
| VNA Cluster | Deployed, registered, healthy, with enough capacity for the stateful services. |
| Distributed Transit Gateway | Type, settings, status, and attached to the external connection. |
| VPC Connectivity Profile | Points to the right gateway, IP blocks, VNA Cluster and services. |
| North-South Services | Set up as the design requires. |
| Default Outbound NAT | Set up as the design requires. |
| Physical VLAN | The external VLAN reaches every ESX host, and the upstream gateway answers. |
| MTU | The same along the physical and NSX transport path: greater than 1600 bytes end to end (1700 or more recommended). |
| Health | No critical alarms or configuration errors. |
| Ready to go | All networking prerequisites for the Supervisor are met. |

### 11.4. Deployment Screen Captures and Visual Configuration Reference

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

---

## 12. Configure Distributed Connectivity with a Dedicated Transit Gateway

This chapter builds each part separately from its own menu in the vSphere Client. Instead of reusing the defaults, you create a **dedicated Distributed Transit Gateway** and a **dedicated VPC Connectivity Profile**. **This is the setup the lab Supervisor uses.**

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | Distributed VLAN External Connection | Create the connection with the VLAN ID, physical gateway and subnet. |
| 2 | External and Private IP Blocks | Create the External IP Block and the Private Transit Gateway IP Block. |
| 3 | VNA Cluster | Deploy the VNA Cluster and its two appliances. |
| 4 | Distributed Transit Gateway | Create the dedicated gateway and attach the external connection. |
| 5 | VPC Connectivity Profile | Create the profile with the gateway, IP blocks, VNA Cluster, North-South Services and Default Outbound NAT. |
| 6 | Validate | Check everything is healthy and ready for the Supervisor. |

### 12.1. Configure the Distributed VLAN External Connection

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
| Physical gateway | `192.168.208.1` |
| Physical gateway CIDR | `192.168.208.1/24` |
| External VLAN subnet | `192.168.208.0/24` |

### 12.2. Configure External and Private IP Blocks

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → IP Blocks → Add IP Address Block
```

#### 12.2.1. Configure the External IP Block

| Setting | Value |
|---------|-------|
| IP block type | VPC External IP Block |
| Action | Create new |
| Name | `mgmt-vpc-external` |
| Visibility | External |
| CIDR | `192.168.208.0/24` |

#### 12.2.2. Configure the Private Transit Gateway IP Block

| Setting | Value |
|---------|-------|
| IP block type | Private – Transit Gateway IP Block |
| Action | Create new |
| Name | `mgmt-vpc-private-trgw` |
| Visibility | Private |
| CIDR | `172.21.0.0/16` |

### 12.3. Deploy the Virtual Network Appliance (VNA) Cluster

**Where to click in the vSphere Client:**

```
Inventory → Hosts and Clusters
mgmt-vcsa.platformlab.vcf → Configure → Networking → VNA Clusters → Add Cluster
```

#### 12.3.1. Virtual Network Appliance Sizing

Pick a size based on expected traffic, stateful services and available resources. **This lab uses Large.**

| Size | vCPU | Memory | Good for |
|------|------|--------|----------|
| Small | 2 | 4 GB | Small setups with little traffic. |
| Medium | 4 | 8 GB | Medium setups needing L2–L4 services and about 2–10 Gbps in total. |
| Large | 8 | 32 GB | Larger setups with more traffic and more service processing. |
| Extra Large | 16 | 64 GB | Setups needing advanced NSX services and the most capacity. |

#### 12.3.2. VNA Cluster Configuration

| Setting | Value |
|---------|-------|
| VNA Cluster name | `vna-cl01` |
| Appliance size | Large |
| Number of appliances | 2 |
| vSphere cluster | `platformlab-cl01` |
| vCPU per appliance | 8 |
| Memory per appliance | 32 GB |
| Total vCPU | 16 |
| Total memory | 64 GB |

#### 12.3.3. Configure the First VNA Appliance

| Setting | Value |
|---------|-------|
| Node name (FQDN) | `mgmt-nsx-vna01.platformlab.vcf` |
| vSphere cluster | `platformlab-cl01` |
| Host group affinity | No |
| Appliance size | Large |
| **Management network** | |
| IP address type | IPv4 only |
| IP assignment | Static |
| Management CIDR | `192.168.200.47/24` |
| Default gateway | `192.168.200.1` |
| Port group | `SDDC-DPortGroup-VM-Mgmt` |

#### 12.3.4. Configure the Second VNA Appliance

| Setting | Value |
|---------|-------|
| Clone from | `mgmt-nsx-vna01.platformlab.vcf` |
| Node name (FQDN) | `mgmt-nsx-vna02.platformlab.vcf` |
| vSphere cluster | `platformlab-cl01` |
| Host group affinity | No |
| Appliance size | Large |
| **Management network** | |
| IP address type | IPv4 only |
| IP assignment | Static |
| Management CIDR | `192.168.200.48/24` |
| Default gateway | `192.168.200.1` |
| Port group | `SDDC-DPortGroup-VM-Mgmt` |

#### 12.3.5. Review and Deploy the VNA Cluster

| Setting | Value |
|---------|-------|
| VNA Cluster name | `vna-cl01` |
| Appliances | 2 |
| Appliance size | Large |
| vSphere cluster | `platformlab-cl01` |
| Datastore | As planned in the intake form |
| **Appliance 01** | `mgmt-nsx-vna01.platformlab.vcf` – `192.168.200.47/24` |
| **Appliance 02** | `mgmt-nsx-vna02.platformlab.vcf` – `192.168.200.48/24` |
| **Shared management settings** | |
| IP address type | IPv4 only |
| IP assignment | Static |
| Default gateway | `192.168.200.1` |
| Port group | `SDDC-DPortGroup-VM-Mgmt` |

### 12.4. Configure the Dedicated Distributed Transit Gateway (DTGW)

Create a new Distributed Transit Gateway that links the VPCs to the external VLAN. Attach the external connection, IP blocks and VNA Cluster you created above.

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Networks → Transit Gateways
```

#### 12.4.1. Transit Gateway Connectivity

| Setting | Value |
|---------|-------|
| Gateway name | `Distributed TGW` |
| Gateway connectivity | Distributed |
| Network Span | Default Span |
| NSX Project | Default |
| Connection type | Distributed VLAN Connection |

#### 12.4.2. External Network Connectivity

Pick the external connection from [Step 1](#121-configure-the-distributed-vlan-external-connection) and the IP blocks from [Step 2](#122-configure-external-and-private-ip-blocks).

| Setting | Value |
|---------|-------|
| External connection | Use existing |
| External connection name | `distributed-vlan-connection-208` |
| External VLAN ID | 208 |
| Physical gateway CIDR | `192.168.208.1/24` |
| VPC External IP Blocks | `mgmt-vpc-external` (`192.168.208.0/24`) |
| Private – Transit Gateway IP Blocks | `mgmt-vpc-private-trgw` (`172.21.0.0/16`) |

#### 12.4.3. VPC Services Configuration

Attach the VNA Cluster and turn on outbound NAT. With Default Outbound NAT on, private VPC subnets reach the outside world using an address from the External IP Block.

| Setting | Value |
|---------|-------|
| VNA Cluster | `vna-cl01` |
| Default Outbound NAT | On |
| External IP Block for outbound NAT | `mgmt-vpc-external` |

#### 12.4.4. Review and Create the Distributed Transit Gateway

| Setting | Value |
|---------|-------|
| Gateway name | `Distributed TGW` |
| Gateway connectivity | Distributed |
| NSX Project | Default |
| Network Span | Default Span |
| External connection | `distributed-vlan-connection-208` |
| Connection type | Distributed VLAN Connection |
| External VLAN ID | 208 |
| Physical gateway | `192.168.208.1/24` |
| External IP Block | `mgmt-vpc-external` |
| Private Transit Gateway IP Block | `mgmt-vpc-private-trgw` |
| VNA Cluster | `vna-cl01` |
| Default Outbound NAT | On |

### 12.5. Configure the Distributed VPC Connectivity Profile

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → Connectivity Profiles → Add VPC Connectivity Profile
```

#### 12.5.1. VPC Connectivity Profile Configuration

| Setting | Value |
|---------|-------|
| Profile name | `distributed-tgw-connectivity-profile` |
| NSX Project | Default |
| Transit Gateway | `Distributed TGW` |
| External IP Blocks | `mgmt-vpc-external` (`192.168.208.0/24`) |
| Private – Transit Gateway IP Blocks | `mgmt-vpc-private-trgw` (`172.21.0.0/16`) |
| **VPC Service Gateway** | |
| VNA Cluster | `vna-cl01` |
| North-South Services | On |
| Default Outbound NAT | On |
| External IP Block for outbound NAT | `mgmt-vpc-external` |
| Built-in load balancing | As chosen for your design |

#### 12.5.2. VPC Network Services - What Each Setting Does

| Setting | What it does |
|---------|--------------|
| North-South Services | Turns on the Services Gateway for connected subnets. This enables gateway services such as the North-South firewall, NAT and gateway QoS. |
| Default Outbound NAT | Lets private VPC subnets reach the outside world through automatic source NAT (SNAT). |
| External IP Block for NAT | The External IP Block that supplies the outbound NAT address. |
| Built-in load balancing | Turns on the VNA load balancer, where chosen and supported. |

### 12.6. Post-Deployment Infrastructure Validation

Check everything **before** you turn on the Supervisor.

| Part | What to check |
|------|---------------|
| Distributed VLAN External Connection | Type, VLAN ID, physical gateway and subnet match the design. |
| External IP Block | CIDR, free addresses, fits the external VLAN, reachable upstream, linked to the profile. |
| Private Transit Gateway IP Block | CIDR, free addresses, linked to the profile. |
| Private VPC IP Block | CIDR, allocation and free addresses, where used. |
| VNA Cluster | Deployed, registered, healthy and running. |
| VNA appliances | Size, management IPs, management connectivity, health and redundancy. |
| VNA capacity | Enough for the stateful services and expected traffic. |
| NSX Project | All networking resources and links are in the right project. |
| Network Span | All ESX hosts in use are inside the span. |
| Distributed Transit Gateway | Type, settings, status, and attached to the external connection. |
| VPC Connectivity Profile | Points to the dedicated gateway, IP blocks, VNA Cluster and services. |
| North-South Services | Turned on and working as designed. |
| Default Outbound NAT | Turned on and linked to the right External IP Block. |
| Built-in load balancing | Settings and capacity are correct, where used. |
| Physical VLAN | The external VLAN reaches every ESX host, and the upstream gateway answers. |
| MTU | The same along the physical and NSX transport path: greater than 1600 bytes end to end (1700 or more recommended). |
| Realization | NSX shows every resource and link as successfully realized. |
| Health | No critical alarms or configuration errors. |
| Ready to go | All networking prerequisites for the Supervisor are met. |

### 12.7. Deployment Screen Captures and Visual Configuration Reference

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

---

## 13. Enable the Supervisor in the vSphere Client

This chapter turns on the Supervisor using **VCF Networking with VPC**, on top of the distributed networking you built and checked in Chapter 11 or 12.

> **Before you start:** every distributed NSX VPC component must be deployed, set up and validated.

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | Create a vSphere Zone | Create a zone and link it to the datacenter and cluster. |
| 2 | Configure the Supervisor | Set the location, storage, management network, workload network and advanced settings. |
| 3 | Export the configuration | Save the settings for records, consistency and future use. |
| 4 | Review and activate | Check all settings, then start the deployment. |

### 13.1. Create a vSphere Zone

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

### 13.2. Configure the Supervisor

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
| 4 | Management Network | Set the network, static IP range, gateway, DNS servers, search domain and NTP servers. |
| 5 | Workload Network | Pick the NSX Project and VPC Connectivity Profile, and set the Private VPC CIDR and Service CIDR. |
| 6 | Advanced Settings | Set the control plane size, API server DNS name and configuration export. |
| 7 | Ready to Complete | Check everything, then start the deployment. |

#### 13.2.1. vCenter Server and Network

| Setting | Value |
|---------|-------|
| vCenter Server | `mgmt-vcsa.platformlab.vcf` |
| Networking | VCF Networking with VPC (recommended) |

#### 13.2.2. Supervisor Location

Name the Supervisor and pick the zone you created in [13.1](#131-create-a-vsphere-zone).

| Setting | Value |
|---------|-------|
| Deployment type | vSphere Zone deployment |
| Supervisor name | `lab-supervisor` |
| Datacenter | `platformlab-dc01` |
| vSphere Zone | `lab-zone-01` |
| Control plane high availability | On |

#### 13.2.3. Storage

| Setting | Value |
|---------|-------|
| Control plane storage policy | vSAN Default Storage Policy |
| Ephemeral disks storage policy | vSAN Default Storage Policy |
| Image cache storage policy | vSAN Default Storage Policy |

#### 13.2.4. Management Network

Set up the network the Supervisor control plane VMs use for management. The range holds **5 IPs in a row**.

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

#### 13.2.5. Workload Network

Point the Supervisor at the distributed NSX VPC networking you built. Picking the profile fills in the IP blocks for you.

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

> If you used the Default option (Chapter 11), pick the `default` VPC Connectivity Profile instead.

#### 13.2.6. Advanced Settings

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

### 13.3. Export Deployment Configuration

Turn on **Export Configuration** in the wizard and keep the file once it is ready.

The exported file is useful for documentation, keeping deployments the same, automation, troubleshooting, and building future Supervisors. This lab's export is in [`wcp-config-lab-supervisor-nsx-vpc-distributed/`](./wcp-config-lab-supervisor-nsx-vpc-distributed/).

### 13.4. Review and Activate the Supervisor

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
| VPC Connectivity Profile | `distributed-tgw-connectivity-profile` |
| External IP Block | `mgmt-vpc-external` (`192.168.208.0/24`) |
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

### 13.5. Deployment Screen Captures and Visual Configuration Reference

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

## 14. Distributed NSX VPC Connectivity with the Default Transit Gateway - Lifecycle Automation

These scripts build and tear down the **Default** option from [Chapter 11](#11-configure-distributed-connectivity-with-the-default-transit-gateway). They live in [`11-nsx-vpc-distributed-default-tgw-connectivity/`](./11-nsx-vpc-distributed-default-tgw-connectivity/).

There are two groups:

- **Deploy and check (11–15):** create the external connection, IP blocks and VNA Cluster, update the default profile, turn on the services, then check health and readiness.
- **Clean up and check (21–25):** remove everything in the right order, reset the default profile, and confirm the resources are gone. The Default Transit Gateway and Default VPC Connectivity Profile are **kept**.

Every script saves its results as JSON, so you can trace, check and repeat each run.

**Inputs.** Each script sets its inputs (names, addresses and credentials) as variables near the top. [`11-nsx-vpc-distributed-default-tgw-connectivity/Deployment-Inputs.md`](./11-nsx-vpc-distributed-default-tgw-connectivity/Deployment-Inputs.md) lists every variable with the lab value and what it means. Copy the values from your completed [intake form](#2-intake-form), and keep real passwords out of version control.

| Script | What it does |
|--------|--------------|
| **Deploy and check** | |
| [`11-add-external-connection.sh`](./11-nsx-vpc-distributed-default-tgw-connectivity/11-add-external-connection.sh) | Creates (or reuses) the Distributed VLAN External Connection, attaches it to the Default Transit Gateway, and checks the attachment. |
| [`12-add-vpc-ip-blocks.sh`](./11-nsx-vpc-distributed-default-tgw-connectivity/12-add-vpc-ip-blocks.sh) | Creates the External IP Block (used for outbound SNAT) and the Private Transit Gateway IP Block. Saves both requests and a manifest. |
| [`13-add-vna-cluster.sh`](./11-nsx-vpc-distributed-default-tgw-connectivity/13-add-vna-cluster.sh) | Creates (or reuses) the VNA Cluster, sets up its two appliances, and saves the cluster status and health. |
| [`14-add-vpc-connectivity-profile.sh`](./11-nsx-vpc-distributed-default-tgw-connectivity/14-add-vpc-connectivity-profile.sh) | Updates the default VPC Connectivity Profile with the IP blocks and VNA Cluster, turns on the service gateway and default outbound SNAT, and checks the result. |
| [`15-verify-vpc-distributed-connectivity.sh`](./11-nsx-vpc-distributed-default-tgw-connectivity/15-verify-vpc-distributed-connectivity.sh) | Reads the same-day output from scripts 11–14 and checks it against live NSX settings, realization and appliance health. |
| **Clean up and check** | |
| [`21-delete-vpc-connectivity-profile.sh`](./11-nsx-vpc-distributed-default-tgw-connectivity/21-delete-vpc-connectivity-profile.sh) | Resets the default profile: clears the IP blocks and VNA Cluster, and turns off the service gateway and outbound SNAT. Keeps the profile and its gateway link. |
| [`22-delete-vna-cluster.sh`](./11-nsx-vpc-distributed-default-tgw-connectivity/22-delete-vna-cluster.sh) | Checks nothing still uses the VNA Cluster, then removes its appliances and deletes the cluster. |
| [`23-delete-vpc-ip-blocks.sh`](./11-nsx-vpc-distributed-default-tgw-connectivity/23-delete-vpc-ip-blocks.sh) | Deletes the External and Private IP Blocks and confirms both are gone. |
| [`24-delete-external-connection.sh`](./11-nsx-vpc-distributed-default-tgw-connectivity/24-delete-external-connection.sh) | Removes the gateway attachments, deletes the external connection, and confirms it is gone. |
| [`25-verify-distributed-connectivity-reset.sh`](./11-nsx-vpc-distributed-default-tgw-connectivity/25-verify-distributed-connectivity-reset.sh) | Reads the same-day output from scripts 21–24, checks the profile reset and removals in NSX, and confirms the VNA VMs are gone from vCenter. |
| **Report** | |
| [`91-demystifying-nsx.sh`](./11-nsx-vpc-distributed-default-tgw-connectivity/91-demystifying-nsx.sh) | Read-only. Reads the settings in scripts 11–14 and reports the matching NSX objects to `output-YYYY-MM-DD/91-demystifying-nsx.txt`. |

---

## 15. Distributed NSX VPC Connectivity with a Dedicated Transit Gateway - Lifecycle Automation

These scripts build and tear down the **Dedicated** option from [Chapter 12](#12-configure-distributed-connectivity-with-a-dedicated-transit-gateway). They live in [`12-nsx-vpc-distributed-dedicated-tgw-connectivity/`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/).

There are two groups:

- **Deploy and check (11–16):** create the external connection, IP blocks, VNA Cluster, dedicated Distributed Transit Gateway and VPC Connectivity Profile. Link them, turn on stateful services and outbound SNAT, and check health, realization and readiness.
- **Clean up and check (21–26):** remove every dedicated resource in the right order and confirm it is gone.

**Inputs.** Each script sets its inputs (names, addresses and credentials) as variables near the top. [`12-nsx-vpc-distributed-dedicated-tgw-connectivity/Deployment-Inputs.md`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/Deployment-Inputs.md) lists every variable with the lab value and what it means. Copy the values from your completed [intake form](#2-intake-form), and keep real passwords out of version control.

| Script | What it does |
|--------|--------------|
| **Deploy and check** | |
| [`11-add-external-connection.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/11-add-external-connection.sh) | Creates the Distributed VLAN External Connection if it is missing. Checks the VLAN and gateway, and saves the details. |
| [`12-add-vpc-ip-blocks.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/12-add-vpc-ip-blocks.sh) | Creates or updates the External and Private Transit Gateway IP Blocks. |
| [`13-add-vna-cluster.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/13-add-vna-cluster.sh) | Creates the VNA Cluster and any missing appliances. Reports cluster and appliance health. |
| [`14-add-distributed-transit-gateway.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/14-add-distributed-transit-gateway.sh) | Creates the dedicated gateway on the Default Span and attaches the VLAN connection. If `distributed-tgw-connectivity-profile` does not exist yet, it also creates it with both IP blocks, VNA services and outbound SNAT. |
| [`15-add-vpc-connectivity-profile.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/15-add-vpc-connectivity-profile.sh) | Makes sure `distributed-tgw-connectivity-profile` matches the intended settings: creates it if missing, updates it if it differs, and changes nothing if it already matches. Run it after script 14 (it is safe to re-run) and before script 16, which reads its output. |
| [`16-verify-vpc-distributed-connectivity.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/16-verify-vpc-distributed-connectivity.sh) | Compares live NSX settings with the saved output from scripts 11–15: connection, IP blocks, gateway, attachment and profile. Also checks VNA health and realization. |
| **Clean up and check** | |
| [`21-delete-vpc-connectivity-profile.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/21-delete-vpc-connectivity-profile.sh) | Deletes `distributed-tgw-connectivity-profile` after checking no VPC uses it. |
| [`22-delete-distributed-transit-gateway.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/22-delete-distributed-transit-gateway.sh) | Checks for dependencies, deletes the profile if it still exists, then removes the VLAN attachment and the dedicated gateway. |
| [`23-delete-vna-cluster.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/23-delete-vna-cluster.sh) | Checks nothing still uses the VNA Cluster, then deletes the appliances and the cluster. |
| [`24-delete-vpc-ip-blocks.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/24-delete-vpc-ip-blocks.sh) | Deletes the External and Private IP Blocks and confirms both are gone. |
| [`25-delete-external-connection.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/25-delete-external-connection.sh) | Removes any remaining gateway attachments, then deletes the external connection. |
| [`26-verify-distributed-connectivity-reset.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/26-verify-distributed-connectivity-reset.sh) | Uses the saved cleanup plans to confirm the resources are gone from NSX and the VNA VMs are gone from vCenter. |
| **Report** | |
| [`91-demystifying-nsx.sh`](./12-nsx-vpc-distributed-dedicated-tgw-connectivity/91-demystifying-nsx.sh) | Read-only. Reads the settings in scripts 11–15 and reports the matching NSX objects to `output-YYYY-MM-DD/91-demystifying-nsx.txt`. |

---

## 16. Supervisor Enablement with NSX VPC Networking - Lifecycle Automation

These scripts manage the whole life of a Supervisor with NSX VPC networking on VCF 9.1.1. They live in [`13-supervisor-nsx-vpc-networking-enablement/`](./13-supervisor-nsx-vpc-networking-enablement/).

They fall into three groups:

- **Zone scripts (11–12):** create and delete the vSphere Zone.
- **Deploy and check scripts (13–15):** turn on the Supervisor, then check the result.
- **Remove script (21):** turn the Supervisor off.

**Deploying.** You can deploy in two ways:

- onto a vSphere Zone you created earlier, or
- straight onto a vSphere cluster.

The scripts use preset values for placement, storage policies, management network, workload network, NSX VPC connectivity and control plane size.

**Checking.** The check script compares the saved deployment output with what vCenter shows now. It confirms placement, settings, status and readiness.

**Removing.** The remove script deletes the Supervisor, its namespaces and workloads. It **keeps** the vSphere Zone. Delete the zone separately once nothing depends on it.

**Inputs.** Each script sets its inputs (names, addresses and credentials) as variables near the top. [`13-supervisor-nsx-vpc-networking-enablement/Deployment-Inputs.md`](./13-supervisor-nsx-vpc-networking-enablement/Deployment-Inputs.md) lists every variable with the lab value and what it means. Copy the values from your completed [intake form](#2-intake-form), and keep real passwords out of version control.

These scripts build on the networking created in [Chapter 14](#14-distributed-nsx-vpc-connectivity-with-the-default-transit-gateway---lifecycle-automation) or [Chapter 15](#15-distributed-nsx-vpc-connectivity-with-a-dedicated-transit-gateway---lifecycle-automation).

| Script | What it does |
|--------|--------------|
| [`11-create-supervisor-zone.sh`](./13-supervisor-nsx-vpc-networking-enablement/11-create-supervisor-zone.sh) | Creates (or reuses) the vSphere Zone and checks its link to the cluster. |
| [`12-delete-supervisor-zone.sh`](./13-supervisor-nsx-vpc-networking-enablement/12-delete-supervisor-zone.sh) | Checks no Supervisor uses the zone, unlinks the cluster, deletes the empty zone, and confirms it is gone. |
| [`13-enable-supervisor-on-zones.sh`](./13-supervisor-nsx-vpc-networking-enablement/13-enable-supervisor-on-zones.sh) | Starts turning on the Supervisor in a prepared vSphere Zone. |
| [`14-enable-supervisor-on-cluster.sh`](./13-supervisor-nsx-vpc-networking-enablement/14-enable-supervisor-on-cluster.sh) | Starts turning on the Supervisor straight on a cluster. vCenter creates a zone if needed. |
| [`15-verify-supervisor-enablement.sh`](./13-supervisor-nsx-vpc-networking-enablement/15-verify-supervisor-enablement.sh) | Compares the saved output with live vCenter placement, settings and readiness. |
| [`21-disable-supervisor.sh`](./13-supervisor-nsx-vpc-networking-enablement/21-disable-supervisor.sh) | Starts removing the Supervisor, its namespaces and workloads. Keeps the vSphere Zone. |

---

## 17. NSX, VPC, and Supervisor Reporting Scripts

These scripts write as-built reports of what is deployed. They live in [`14-supervisor-nsx-vpc-networking-documentation/`](./14-supervisor-nsx-vpc-networking-documentation/).

- **Script 01 – NSX infrastructure:** VNA clusters and appliances, plus NSX Edge clusters, Tier-0 gateways and BGP peering where they exist.
- **Script 02 – VPC networking:** each VPC's subnets, NAT rules, load balancers, transit gateways and external connections. For centralized connections it also shows the upstream Tier-0 path.
- **Script 03 – Supervisor:** the Supervisor, where it runs, its namespaces, network settings, IP allocations and the NSX VPCs behind them.

| Script | What it reports |
|--------|-----------------|
| [`01-document-nsx-configuration.sh`](./14-supervisor-nsx-vpc-networking-documentation/01-document-nsx-configuration.sh) | NSX text report and JSON inventory: VNA appliances, Edge clusters and nodes, Tier-0 gateways, BGP neighbours and peer state. |
| [`02-document-vpc-configuration.sh`](./14-supervisor-nsx-vpc-networking-documentation/02-document-vpc-configuration.sh) | Per-VPC text report: subnets, NAT, load balancers, transit gateways and external connections. |
| [`03-document-supervisor-configuration.sh`](./14-supervisor-nsx-vpc-networking-documentation/03-document-supervisor-configuration.sh) | Supervisor and namespace text report: cluster settings, namespace networks, address allocations, and the NSX network stack for each VPC. |

---

## 18. NSX VPC Networking and Supervisor Enablement - Terraform Automation

These three Terraform projects do the same work as the scripts, but as **Infrastructure as Code**. You describe what you want in files, and Terraform builds it and keeps track of it.

The networking is kept separate from the Supervisor deployment, so each project has its own state and can be managed on its own.

- **`terraform-nsx-vpc-distributed-dedicated-tgw-connectivity`** builds the shared NSX networking: the Distributed VLAN External Connection, External and Private IP Blocks, VNA Cluster and appliances, dedicated Distributed Transit Gateway, the gateway attachment, and the VPC Connectivity Profile.
- **`terraform-supervisor-nsx-vpc-networking-zones`** creates a vSphere Zone, links the cluster to it, and turns on the Supervisor using the VPC Connectivity Profile. Terraform manages **both** the zone and the Supervisor.
- **`terraform-supervisor-nsx-vpc-networking-cluster`** turns on the Supervisor straight on a cluster using the VPC Connectivity Profile. Terraform manages the Supervisor. vCenter creates the zone behind the scenes.

Together they give you a modular, repeatable setup with separate responsibilities, separate Terraform state, version-controlled settings, consistent results, clear dependencies and controlled teardown.

| Terraform project | What it does |
|-------------------|--------------|
| [`terraform-nsx-vpc-distributed-dedicated-tgw-connectivity`](./terraform-nsx-vpc-distributed-dedicated-tgw-connectivity/) | Builds the distributed VLAN connection, IP blocks, VNA Cluster, dedicated Transit Gateway, attachment and VPC Connectivity Profile. |
| [`terraform-supervisor-nsx-vpc-networking-zones`](./terraform-supervisor-nsx-vpc-networking-zones/) | Creates `zone_name`, links `cluster_name` to it, and turns on the Supervisor. Manages both the zone and the Supervisor. |
| [`terraform-supervisor-nsx-vpc-networking-cluster`](./terraform-supervisor-nsx-vpc-networking-cluster/) | Turns on the Supervisor straight on `cluster_name`. Manages the Supervisor; vCenter handles the zone. |

**How to run a Terraform project.** Each project has three wrapper scripts. They write a dated log to `output-YYYY-MM-DD/` in the project folder.

1. Install Terraform (1.7 or later for the networking project, 1.11 or later for the Supervisor projects; Python 3 is also needed for the Supervisor projects).
2. Fill in your values and passwords in `terraform.tfvars`. `terraform.tfvars` and the state files are excluded by `.gitignore`, so your credentials stay local.
3. Run `terraform init` once in the project folder.
4. Run `./01-plan.sh` and review the plan.
5. Run `./02-apply.sh`. It applies **without asking for confirmation** (`-auto-approve`), so only run it after you have reviewed the plan.
6. To remove everything, run `./03-destroy.sh`. It also runs without confirmation. In the zones project it deletes the Supervisor first, removes the cluster's zone association, then deletes the zone.

Build the networking project first, then **one** of the two Supervisor projects. Destroy in the opposite order.

---

## 19. Deployment Screenshot Index

Screenshots of every wizard page, grouped by workflow.

### 19.1. Network Connectivity - Guided Workflow (Default Transit Gateway)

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

### 19.2. Network Connectivity - Individual Configuration (Dedicated Transit Gateway)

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

### 19.3. Supervisor Enablement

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

## 20. As-Built Configuration Reports

| Report | What it found |
|--------|---------------|
| **01 – NSX Configuration**<br>[`01-nsx-configuration-report-2026-11-24-17-41-14.txt`](./14-supervisor-nsx-vpc-networking-documentation/output-2026-11-24/01-nsx-configuration-report-2026-11-24-17-41-14.txt) | NSX Manager version, transport zones, VNA health, appliance placement and service allocation.<br>`vna-cl01` was **IN_SYNC**, with both appliances **UP**: `mgmt-nsx-vna01` **ACTIVE** and `mgmt-nsx-vna02` **STANDBY**. |
| **01 – NSX Network Inventory**<br>[`01-nsx-network-inventory-2026-11-24-17-41-14.json`](./14-supervisor-nsx-vpc-networking-documentation/output-2026-11-24/01-nsx-network-inventory-2026-11-24-17-41-14.json) | Machine-readable version of the NSX report: the collected NSX objects, collection details and any issues found. |
| **02 – VPC Configuration**<br>[`02-vpc-configuration-report-2026-11-24-17-41-24.txt`](./14-supervisor-nsx-vpc-networking-documentation/output-2026-11-24/02-vpc-configuration-report-2026-11-24-17-41-24.txt) | Subnets, DHCP, gateway services, security and upstream connectivity for each VPC.<br>Both Supervisor VPCs used private CIDR `172.30.0.0/16` and reached `Distributed TGW` through `distributed-tgw-connectivity-profile`.<br>Outbound SNAT used `192.168.208.3` from `mgmt-vpc-external`. |
| **03 – Supervisor Configuration**<br>[`03-supervisor-configuration-report-2026-11-24-17-41-35.txt`](./14-supervisor-nsx-vpc-networking-documentation/output-2026-11-24/03-supervisor-configuration-report-2026-11-24-17-41-35.txt) | Supervisor status, control plane size and networks, zone placement, services and namespaces.<br>`lab-supervisor` was **RUNNING**, with Kubernetes **READY** at `192.168.208.6`.<br>Three MEDIUM control plane VMs were running in `lab-zone-01` on `platformlab-cl01`. |

The Supervisor API VIP (`192.168.208.6`) and the outbound SNAT address (`192.168.208.3`) both came from the External IP Block, and the workloads stayed on private VPC addresses. This shows the distributed networking worked as planned.

---

## 21. Glossary

| Term | Meaning |
|------|---------|
| **NSX Project** | A separate configuration space in NSX for networking and security. The Supervisor's VPCs are created inside it. The **Default** project can be used. Other projects must be created in NSX in advance. |
| **VPC (Virtual Private Cloud)** | An isolated network space with its own private subnets, routing and services. Each Supervisor namespace gets a VPC. |
| **Distributed Transit Gateway (DTGW)** | Connects VPCs to each other and to the outside world. Its routing runs on every ESX host, not on Edge nodes. |
| **Distributed VLAN External Connection** | Links the DTGW to a physical VLAN and its upstream gateway. Every ESX host connects to this VLAN directly. |
| **VNA (Virtual Network Appliance) Cluster** | Small NSX appliances that provide stateful services (NAT and the built-in load balancer) for a DTGW. Usually two nodes, one active and one standby. |
| **VPC Connectivity Profile** | Ties a project's VPCs to a Transit Gateway, IP blocks, VNA Cluster and services such as outbound NAT. |
| **External IP Blocks** | Address pools for things reachable from outside the VPC: public subnets, SNAT addresses, Kubernetes ingress addresses and `LoadBalancer` service addresses. For each namespace, the Supervisor takes one SNAT IP and one shared ingress IP, plus one IP per `LoadBalancer` service. Must not overlap the Service CIDR or private CIDRs in the same VPC. |
| **Private (Transit Gateway) IP Blocks** | Private addresses used for traffic between VPCs through the Transit Gateway. Set on the VPC Connectivity Profile. |
| **Private (VPC) CIDRs** | Address ranges for private subnets, which are reachable only inside the VPC. Must not overlap the Service CIDR or External IPs in the same VPC. At least one range must hold more than 64 addresses (a /25 or larger). |
| **Service CIDR** | Internal range for Kubernetes `ClusterIP` services. Must not overlap Supervisor management components (vCenter, NSX, ESX, DNS, NTP), and should not overlap other datacenter networks that talk to the workloads. |
| **SNAT (Source NAT)** | Replaces a workload's private source address with an external address so it can reach the outside world. |
| **North-South Services** | Turns on the VPC Services Gateway, which provides the North-South firewall, NAT and gateway QoS. |
| **Network Span** | The group of ESX hosts and clusters a Transit Gateway covers. |
| **TEP (Tunnel Endpoint)** | The address an ESX host uses to send NSX overlay (Geneve) traffic to other hosts. |

---

## 22. References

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
