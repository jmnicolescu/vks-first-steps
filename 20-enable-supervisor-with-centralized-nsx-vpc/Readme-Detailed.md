<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: 2026-11-29
description: Detailed guide to designing and enabling a vSphere Supervisor with centralized NSX VPC networking (Centralized Transit Gateway, NSX Edge Cluster and Tier-0) in VCF 9.1.1, by hand, with Bash scripts or with Terraform.
keywords: VCF 9.1.1, vSphere Supervisor, NSX VPC, Centralized Transit Gateway, CTGW, NSX Edge, Tier-0, BGP, VPC Connectivity Profile, VKS, vSphere Zone, Terraform
lang: en
-->

# Enable a Supervisor with Centralized NSX VPC Networking

This guide shows how to enable a **Supervisor** in VMware Cloud Foundation (VCF) 9.1.1 using **centralized NSX VPC networking**. In this design, all traffic in and out of the environment passes through an **NSX Edge Cluster** and a **Tier-0 Gateway**, connected to the VPCs by a **Centralized Transit Gateway (CTGW)**. Load balancing comes from the built-in **NSX Edge Load Balancer**.

It covers two ways to build the network:

- **Default Transit Gateway**: use the guided *Setup Network Connectivity* wizard and the existing default resources.
- **Dedicated Transit Gateway**: build each part yourself, with its own transit gateway and VPC Connectivity Profile.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Supervisor enablement is a prerequisite for deploying VKS clusters.

For a shorter version that covers only the requirements, setup steps, screenshots and as-built reports, see the **[short guide](./Readme.md)**.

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

This detailed guide covers all of it: design choices, requirements, the manual path for both Transit Gateway options, and how to use the scripts and Terraform. For the manual path only, see the [short guide](./Readme.md).

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Intake Form](#2-intake-form)
3. [Supervisor Networking Architecture and Load Balancer Selection](#3-supervisor-networking-architecture-and-load-balancer-selection)
4. [NSX VPC Networking Architecture: Centralized vs. Distributed Connectivity](#4-nsx-vpc-networking-architecture-centralized-vs-distributed-connectivity)
5. [Supervisor Networking Models: Advantages, Limitations, and Requirements](#5-supervisor-networking-models-advantages-limitations-and-requirements)
6. [Centralized Transit Gateway: Architectural Design Considerations](#6-centralized-transit-gateway-architectural-design-considerations)
7. [Supervisor Network Requirements](#7-supervisor-network-requirements)
8. [Supervisor Deployment Prerequisites and Validation](#8-supervisor-deployment-prerequisites-and-validation)
9. [NSX Edge Network Services and Load Balancing](#9-nsx-edge-network-services-and-load-balancing)
10. [Default and Dedicated Transit Gateway Architectures](#10-default-and-dedicated-transit-gateway-architectures)
11. [Configure Centralized Connectivity with the Default Transit Gateway](#11-configure-centralized-connectivity-with-the-default-transit-gateway)
12. [Configure Centralized Connectivity with a Dedicated Transit Gateway](#12-configure-centralized-connectivity-with-a-dedicated-transit-gateway)
13. [Enable the Supervisor in the vSphere Client](#13-enable-the-supervisor-in-the-vsphere-client)
14. [Centralized Connectivity with the Default Transit Gateway - Lifecycle Automation](#14-centralized-connectivity-with-the-default-transit-gateway---lifecycle-automation)
15. [Centralized Connectivity with a Dedicated Transit Gateway - Lifecycle Automation](#15-centralized-connectivity-with-a-dedicated-transit-gateway---lifecycle-automation)
16. [Supervisor Enablement with Centralized NSX VPC Networking - Lifecycle Automation](#16-supervisor-enablement-with-centralized-nsx-vpc-networking---lifecycle-automation)
17. [NSX, VPC, and Supervisor Reporting Scripts](#17-nsx-vpc-and-supervisor-reporting-scripts)
18. [Centralized Connectivity and Supervisor Enablement - Terraform Automation](#18-centralized-connectivity-and-supervisor-enablement---terraform-automation)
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
3. Check the values against [Chapter 7](#7-supervisor-network-requirements) and [Chapter 8](#8-supervisor-deployment-prerequisites-and-validation).
4. Use the completed form as your input for the manual steps in Chapters [11](#11-configure-centralized-connectivity-with-the-default-transit-gateway), [12](#12-configure-centralized-connectivity-with-a-dedicated-transit-gateway) and [13](#13-enable-the-supervisor-in-the-vsphere-client), or for the scripts and Terraform in Chapters 14 to 18.

The values in this guide are the lab's filled-in example.

---

## 3. Supervisor Networking Architecture and Load Balancer Selection

A Supervisor can use one of three networking models. Two of them use NSX. This chapter introduces the three models, compares them and shows which load balancers work with each. This guide covers the **Centralized NSX VPC** model.

| Networking model | What it is | What it does |
|------------------|------------|--------------|
| **Centralized NSX VPC Networking** | NSX VPCs on the NSX overlay, connected to the outside through a **Centralized Transit Gateway (CTGW)** that runs on an **NSX Edge Cluster** and a **Tier-0 (or Tier-0 VRF) gateway**. | Traffic in and out of the environment passes through the Edge nodes, which talk to your routers with BGP or static routes. The Edge nodes provide NAT and the built-in NSX Edge load balancer (or you use Avi). Works on Layer 2 or Layer 3 fabrics and supports advanced routing and VPN, but needs more NSX infrastructure. |
| **Distributed NSX VPC Networking** | NSX VPCs on the NSX overlay, connected to the outside through a **Distributed Transit Gateway (DTGW)** and a **Distributed VLAN External Connection**. A small **VNA Cluster** provides the stateful services. | Every ESX host sends traffic straight onto an external VLAN, and your physical VLAN gateway does the routing. The VNA Cluster provides outbound NAT and the built-in Layer 4 load balancer (or you use Avi). No NSX Edge Cluster, Tier-0 gateway or BGP. The external VLAN must reach every ESX host. |
| **VDS Networking and Foundation Load Balancer** | A Supervisor without NSX. The control plane and VKS nodes sit on **vSphere Distributed Switch (VDS) port groups** backed by physical VLANs. | Your physical network does all routing, and the VKS nodes use routable VLAN addresses. The **Foundation Load Balancer** (or Avi) provides the Layer 4 VIPs for the Supervisor and VKS. There are no VPCs or NAT, and VCF Automation cannot manage the Supervisor namespaces. The simplest option, suited to VVF, labs and smaller setups. |

### 3.1. Supervisor Networking Architecture Comparison

| Item | Centralized NSX VPC | Distributed NSX VPC (VLAN) | VDS Networking |
|------|---------------------|----------------------------|----------------|
| NSX Manager | Needed | Needed | Not needed |
| NSX Edge Cluster | **Needed** | Not needed | Not needed |
| Tier-0 / Tier-0 VRF Gateway | **Needed** | Not needed | Not needed |
| VNA Cluster | Not needed | Needed for Supervisor | Not needed |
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
| **Centralized NSX VPC** | **Yes** | – | – | **Yes** |
| Distributed NSX VPC (VLAN) | – | Yes | – | Yes |
| VDS Networking | – | – | Yes | Yes |

### 3.3. Load Balancer Service Integration

Whichever load balancer you pick handles **all** load-balanced traffic for that Supervisor. You cannot mix them.

| Design | Supervisor API | Supervisor Services | VKS Cluster API | VKS LoadBalancer Services |
|--------|----------------|---------------------|-----------------|---------------------------|
| **Centralized VPC + built-in LB** | **NSX Edge LB** | **NSX Edge LB** | **NSX Edge LB** | **NSX Edge LB** |
| Centralized VPC + Avi | Avi SE | Avi SE | Avi SE | Avi SE |
| Distributed VPC + built-in LB | VNA LB | VNA LB | VNA LB | VNA LB |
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
| Main purpose | **Built-in L4 for centralized VPCs** | Built-in L4 for distributed VPCs | Simple L4 for VDS Supervisors | Full enterprise load balancing |

### 3.5. Important Things to Know

- **Centralized VPC with Avi:** Avi does **not** remove the need for an NSX Edge Cluster and Tier-0 Gateway. The Edges still do routing and outbound NAT (see [9.4](#94-nsx-edge-dependency-when-using-avi-load-balancer)).
- **Distributed VPC with Avi:** Avi does **not** remove the need for a VNA Cluster.
- **Distributed VLAN connectivity:** only the *external* connection uses a VLAN. Workloads still run on NSX overlay networks in that design.
- **Foundation Load Balancer** is only for VDS-based Supervisors.
- **Application load balancing:** the tables above describe the load balancer built into the Supervisor, not ingress controllers you deploy yourself (such as Contour or Istio).
- **Scope:** this comparison covers the three designs above. It does not cover classic NSX segment networking, distributed VXLAN connectivity, or the TEP-less VLAN-backed VPC option that is also available in VCF 9.1.1.

---

## 4. NSX VPC Networking Architecture: Centralized vs. Distributed Connectivity

An NSX VPC can reach the outside world in two ways:

- **Centralized:** traffic leaves through NSX Edge nodes and a Tier-0 gateway, which talk to your routers (usually with BGP).
- **Distributed:** every ESX host connects straight to an external VLAN. Your physical VLAN gateway does the routing. No Edge nodes or Tier-0 are needed.

This guide covers the **centralized** model.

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

**In short:** centralized connectivity needs more infrastructure (an Edge Cluster, a Tier-0 and usually BGP). In exchange, it gives you full routing control, works on Layer 2 or Layer 3 fabrics, and runs every VPC network service on the Edges without a VNA Cluster.

---

## 5. Supervisor Networking Models: Advantages, Limitations, and Requirements

A side-by-side look at the three designs.

| Item | NSX VPC Distributed | NSX VPC Centralized | VDS Networking |
|------|---------------------|---------------------|----------------|
| **Profile** | Simple – recommended | **Advanced – enterprise** | Traditional – no NSX |

### Advantages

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
| Scale | High | High – Edges can scale out | Best for smaller setups |
| Security | Isolated private workload networks | Isolated private workload networks | Uses your existing physical security |
| High availability | Easy multi-cluster setup | Easy multi-cluster setup | Standard vSphere HA |
| Day-to-day work | Less NSX to look after | More design freedom | Familiar vSphere networking |

### Limitations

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
| Network services | No built-in VPN | More dependencies | No VPC subnets, routes or NAT |
| Scale | Limited by L2 network design | Need to plan Edge capacity | Limited by subnet size |
| High availability | VNA must be resilient | Edge must be resilient | All clusters must share the VDS |
| Day-to-day work | Look after NSX and VNA | Look after NSX, Edge and routing | Look after VLANs and IP pools |

### Requirements

| Item | NSX VPC Distributed | NSX VPC Centralized | VDS Networking |
|------|---------------------|---------------------|----------------|
| NSX Manager | Needed | Needed | Not needed |
| NSX host preparation | Needed | Needed | Not needed |
| NSX overlay networking | Needed | Needed | Not needed |
| Host TEPs | Needed | Needed | Not needed |
| NSX Edge Cluster | Not needed | **Needed** | Not needed |
| Tier-0 / Tier-0 VRF | Not needed | **Needed** | Not needed |
| VNA Cluster | Needed for Supervisor | Not needed | Not needed |
| Transit Gateway | Distributed | **Centralized** | Not used |
| External connection | Distributed VLAN connection | **Centralized connection** | Physical VLANs |
| Connectivity profile | Needed | Needed | Not used |
| External IP blocks | Needed | Needed | Not used |
| Private IP blocks | Needed | Needed | Not used |
| Physical network | Layer 2 VLANs | Layer 2 or Layer 3 | Layer 2 VLANs |
| Physical network MTU | At least 1700 bytes | At least 1700 bytes | At least 1500 bytes (1600 with FLB) |
| External VLAN access | On every ESX host used | On NSX Edge uplinks | On every ESX host used |
| Management network | Management VLAN and VDS port group | Management VLAN and VDS port group | Management VLAN and VDS port group |
| Workload network | NSX VPC private subnets | NSX VPC private subnets | Workload VLAN and VDS port group |
| Upstream gateway | Physical VLAN gateway | Tier-0 plus upstream router | Physical VLAN gateway |
| BGP | Not needed | Recommended | Not needed |
| Outbound NAT | Done by VNA | Done by NSX Edge | Done outside, if needed |
| Built-in load balancer | VNA Load Balancer | NSX Edge Load Balancer | Foundation Load Balancer |
| IP address planning | Management, TEP, private and external pools | Management, TEP, private, external and Edge uplink pools | Management, workload and VIP pools |

### Which one to choose

| Item | NSX VPC Distributed | NSX VPC Centralized | VDS Networking |
|------|---------------------|---------------------|----------------|
| How hard to deploy | Medium | **High** | Low |
| How much infrastructure | Medium | **High** | Low |
| Network flexibility | High | **Very high** | Limited |
| Workload isolation | VPC isolation | VPC isolation | VLAN isolation |
| VCF integration | High | High | Limited |
| Best for | Standard VCF and VKS setups | **Complex enterprise networks** | VVF, labs and smaller setups |
| Choose it when | You have a Layer 2 network | **You need advanced routing or VPN** | You do not need NSX |

---

## 6. Centralized Transit Gateway: Architectural Design Considerations

In this design, VPC workloads reach the outside world through this path:

```
VPC Gateway → Centralized Transit Gateway → Tier-0 Gateway → upstream physical router
               (all hosted on the NSX Edge Cluster)
```

Traffic between workloads inside the NSX environment still runs on the ESX hosts. Only traffic going **in or out** passes through the Edges.

### 6.1. NSX Edge Cluster and Tier-0 Gateway Dependency

The Centralized Transit Gateway **needs** an NSX Edge Cluster and an upstream Tier-0 (or Tier-0 VRF) Gateway. Unlike the distributed design, traffic in and out is handled by the Edges, not by the ESX hosts.

The Edge Cluster provides:

- central routing
- outbound NAT (SNAT) and inbound NAT (DNAT)
- the built-in NSX load balancer

When you plan the Edges, think about: where they run, what size they are, how much traffic they can carry, how they stay available, how you upgrade them, and how they recover from failure.

Treat the Edge Cluster as **critical shared infrastructure**. Give it enough processing power, bandwidth and redundancy for today's workloads and for growth.

> Choosing VMware Avi Load Balancer does **not** remove the need for the Edge Cluster or the Tier-0 Gateway.

### 6.2. Physical Network Topology and Routing Requirements

The centralized design works with both **Layer 2 and Layer 3** physical networks. This makes it a good fit for large, multi-rack sites.

You do **not** need the same external VLAN on every workload host. But the external VLANs **must** reach the hosts and network ports that run the NSX Edge appliances.

Plan these parts of the physical network:

- management network connections
- ESX host and Edge Tunnel Endpoint (TEP) connections
- Edge uplink VLANs and distributed port groups
- Tier-0 external interfaces and upstream routing
- BGP or static routing
- redundancy and a consistent MTU

Host TEPs and Edge TEPs must reach each other end to end with an MTU of **at least 1700 bytes**. A larger MTU, such as 9000 bytes, is fine if every device on the path supports it. The lab uses 9000.

If you use BGP, also plan: routing policies, route redistribution, AS numbers, route advertisement and BFD.

### 6.3. Centralized Traffic Forwarding and Stateful Services

The design is a **hybrid**:

- Traffic **inside** the environment (east-west) is handled on the ESX hosts where possible.
- Traffic **in and out** (north-south) goes through the NSX Edges.

The path out is: VPC Gateway → Centralized Transit Gateway → Tier-0 (or Tier-0 VRF) Gateway → physical network. Depending on the subnet type and the services you turn on, traffic may also pass through the **VPC Service Gateway**, which also runs on the Edges.

SNAT, DNAT and load balancing all add work for the Edges. Size them for total throughput, number of connections, NAT sessions, load balancer capacity, and the fact that traffic is concentrated on a few nodes.

**Pick the Centralized Transit Gateway HA mode to match the services you need:**

| HA mode | What it gives you | Limitation |
|---------|-------------------|------------|
| **Active/Standby** | Supports stateful services. **Needed when Default Outbound NAT is on** in the VPC Connectivity Profile. | Only one Edge forwards at a time. |
| Active/Active | More routing throughput and scale. | Some stateful services, including Default Outbound NAT, do not work. |

The Centralized Transit Gateway HA mode and the Tier-0 HA mode are **separate settings**. Decide each one on its own. The lab uses Active/Standby for both.

### 6.4. IP Address Management and Planning

Plan your IP addresses carefully. Think about address ranges, routing and overlap for all of these:

- ESX host TEP networks and IP pools
- NSX Edge management networks
- NSX Edge TEP networks and IP pools
- Tier-0 external uplink networks
- External IP blocks
- Public VPC subnets
- Private VPC CIDRs and subnets
- Private Transit Gateway IP blocks
- Supervisor and VKS Kubernetes Service CIDRs
- Load balancer virtual IP addresses (VIPs)

**Key difference from the distributed design:** the External IP Block does **not** need to sit inside the Tier-0 uplink subnet. Instead, the physical network must be able to **reach** those addresses through the Tier-0 Gateway, either by BGP advertisement or static routes.

All ranges must follow the overlap, subnet and routing rules. A wrong address or a missing route can break connections even when the NSX settings look correct.

IP planning gets more important as you add NSX Projects, VPCs, Transit Gateways, Tier-0 Gateways and shared Edge Clusters.

### 6.5. High Availability and Workload Mobility

The path in and out depends on the Edge Cluster, the Centralized Transit Gateway, the Tier-0 Gateway and the upstream routers. Build redundancy into each of them, as well as into ESX hosts and physical uplinks. Place the Edges so that a single failure (a host, a rack, a switch) does not take them all down.

**Test failures, not just normal running.** Check what happens when:

- a VM moves to another host (vMotion)
- a physical uplink fails
- an ESX host fails
- an NSX Edge appliance fails
- the Centralized Transit Gateway fails over
- the Tier-0 Gateway fails over
- a BGP session drops and routes have to settle again
- an upstream router fails
- stateful services (NAT, load balancing) have to recover

Pay special attention to: how fast routing settles, BFD (where used), asymmetric routing, whether NAT sessions survive, whether load balancing stays up, and how quickly traffic returns.

Make sure the Edges that **survive** a failure or a maintenance window can still carry all the traffic and services.

A connection test while everything is healthy is **not enough** to prove the design is resilient.

### 6.6. Design Considerations Summary

| Area | What you need to do |
|------|---------------------|
| NSX Edge infrastructure | Plan where the Edges run, their size, capacity, availability and upgrades. |
| Tier-0 Gateway | Provide resilient external routing through a Tier-0 or Tier-0 VRF Gateway. |
| Physical network layout | Support Layer 2 or Layer 3 networks with the right Edge uplink connections. |
| Physical network MTU | Keep the MTU the same across the NSX transport network and the physical network. |
| TEP connectivity | Make sure host TEPs and Edge TEPs can reach each other end to end. |
| External routing | Set up upstream routing, route redistribution and route advertisement. |
| BGP and BFD | Plan routing neighbors, how fast routes settle and how failures are detected. |
| Central traffic path | Remember that all traffic in and out passes through the Edges. |
| Stateful services | Size the Edges for NAT and load balancing. |
| Gateway HA | Pick the CTGW and Tier-0 HA modes to match the services you need. |
| Load balancer | Pick the built-in NSX load balancer or VMware Avi to fit your workloads. |
| IP address management | Keep a clear, checked IP and routing plan that can grow. |
| Scale | Watch VPC, Transit Gateway, Tier-0 and Edge Cluster limits. |
| High availability | Build in redundancy for compute, Edges, physical network and routing. |
| Workload mobility | Test vMotion, overlay connectivity and network services. |
| Routing symmetry | Watch for asymmetric routing and upstream stateful firewalls. |
| Failure and recovery | Test Edge failover, route recovery and service continuity. |
| Lifecycle | Include NSX, Edge and routing upgrades in normal operations. |

---

## 7. Supervisor Network Requirements

This chapter lists the network items you need before deploying a Supervisor with centralized NSX VPC networking in VCF 9.1.1 (Full Stack NSX VPC with Centralized Connectivity).

**What the labels mean:** *Required* = must have. *Recommended* = strongly advised, especially for production. *Conditional* = only in some designs (for example, Avi or BGP). *Optional* = use it if your design needs it.

### 7.1. Management Network Requirements

| Item | Need | What is needed |
|------|------|----------------|
| Supervisor management IPs | Required | **5 IPs in a row** for a three-node control plane: 3 for the control plane VMs, 1 floating management IP, 1 spare for lifecycle operations. |
| Management network | Required | Pick the management VDS port group and give its subnet and default gateway. Use the matching VLAN ID if the port group is VLAN-backed. |
| Management connectivity | Required | The Supervisor must reach vCenter, the ESX hosts and NSX Manager. The Edges need management connectivity too, and Avi management must be reachable if you use it. |
| DNS and NTP | Required | Reachable DNS and NTP servers. Use the **same NTP source as NSX Manager**. Set DNS search domains where needed. |
| Supervisor API FQDN | Optional | A DNS name, if clients will reach the Supervisor API by name. |
| NSX Edge management IPs | Required | One management IP and a unique FQDN per Edge node, plus the management port group and default gateway. |

### 7.2. Workload Network and IP Addressing Requirements

| Item | Need | What is needed |
|------|------|----------------|
| Kubernetes Services CIDR | Required | A private /16, unique to the Supervisor, that does not overlap with any other network. |
| Private Transit Gateway IP Block | Required | A /26 or larger block for traffic between VPCs. The default is `172.31.0.0/16`. These prefixes stay **internal** in this design. |
| Private VPC CIDR | Required | A /25 or larger block for private VPC subnets. The default is `172.30.0.0/16`. Size it for your workloads and growth. |
| Avi Service Engine CIDR | Conditional | With Avi, reserve a /26 inside the Private VPC CIDR for the Service Engines. |
| External IP Block | Required | A separate block routed through the Tier-0 Gateway. Size it for Supervisor and VKS API VIPs, workload VIPs, NAT and any public VPC subnets. |
| Address checks | Required | Check for overlaps and keep spare capacity for scaling and rolling upgrades. Use separate ranges for VKS pods and services. |

### 7.3. VPC Network Requirements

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

### 7.4. Load Balancer Network Requirements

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

### 7.5. IP Addressing Requirements Summary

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

## 8. Supervisor Deployment Prerequisites and Validation

These are the checks we ran and the values we found in the lab before deploying the Supervisor. Names match the [as-built reports](#20-as-built-configuration-reports).

| Requirement | Result / value |
|-------------|----------------|
| vCenter login | Endpoint: `https://192.168.200.40`<br>User: `administrator@vsphere.local` |
| Supervisor support | Supervisor supported: True<br>`namespaces_supported`: True<br>`namespaces_licensed`: True |
| vSphere HA and DRS | Cluster: `platformlab-cl01`<br>HA: On<br>DRS: On (Fully Automated) |
| vCenter Server address | `192.168.200.40` |
| NSX host preparation | Cluster: `platformlab-cl01`<br>Result: Successful<br>All hosts in the cluster are prepared for NSX. |
| NSX transport network | Host and Edge TEPs must reach each other.<br>MTU must be the same end to end.<br>MTU check: Required |
| NSX Edge Cluster | Name: `mgmt-nsx-eg-cl01`<br>Needed for centralized NSX VPC networking.<br>Result: Edge Cluster found. |
| Tier-0 Gateway | Name: `T0-MGMT`<br>Edge Cluster: `mgmt-nsx-eg-cl01`<br>Provides centralized external connectivity.<br>External routing: BGP<br>Result: Tier-0 Gateway found. |
| Centralized External Connection | Name: `T0-MGMT`<br>Type: Centralized<br>Upstream gateway: `T0-MGMT`<br>Links the transit gateway to the physical network.<br>Result: Centralized External Connection found. |
| Centralized Transit Gateway (CTGW) | Name: `Centralized TGW` (ID `mgmt-vpc-centralized-tgw`)<br>Type: Centralized<br>External connection: `T0-MGMT`<br>HA mode: Active/Standby<br>Edge Cluster: `mgmt-nsx-eg-cl01` |
| External IP Block | Name: `mgmt-vpc-external`<br>CIDR: `10.55.16.0/20`<br>Depends on: Centralized External Connection<br>Used for Supervisor and VKS API VIPs, service VIPs and NAT.<br>Must be reachable through the Tier-0 Gateway.<br>Advertised upstream by BGP. |
| Private Transit Gateway IP Block | Name: `mgmt-vpc-private-trgw`<br>CIDR: `172.21.0.0/16`<br>Private addresses for transit gateway connectivity.<br>Linked to the VPC Connectivity Profile. |
| Centralized VPC Connectivity Profile | Name: `mgmt-vpc-centralized`<br>NSX Project: Default<br>Transit Gateway: `Centralized TGW`<br>External IP Block: `mgmt-vpc-external`<br>Private TGW IP Block: `mgmt-vpc-private-trgw`<br>Edge Cluster: `mgmt-nsx-eg-cl01`<br>North-South Services: On<br>Default Outbound NAT: On<br>Result: valid VPC Connectivity Profile found. |

> These values are from the **dedicated transit gateway** build ([Chapter 12](#12-configure-centralized-connectivity-with-a-dedicated-transit-gateway)), which is what the lab Supervisor runs on. If you use the **default transit gateway** build ([Chapter 11](#11-configure-centralized-connectivity-with-the-default-transit-gateway)), you check the `Default Transit Gateway` and the `default` VPC Connectivity Profile instead.

---

## 9. NSX Edge Network Services and Load Balancing

This chapter covers a vSphere Supervisor on VCF 9.1.1 with Full Stack NSX VPC and centralized connectivity.

- The **Centralized Transit Gateway (CTGW)** routes between the VPCs attached to it and sends external traffic to the Tier-0 Gateway.
- Eligible traffic **inside** a VPC is still forwarded on the ESX hosts (distributed).
- The Supervisor can use either the **built-in NSX Edge VPC Load Balancer** or **VMware Avi Load Balancer**. Both still use the NSX Edges for central routing and stateful network services.

### 9.1. Network Component Responsibilities

| Component | What it does | Need |
|-----------|--------------|------|
| Centralized Transit Gateway | Routes between VPCs attached to the same gateway and sends external traffic to the Tier-0. | Required |
| Centralized External Connection | Links the CTGW to a Tier-0 Gateway or Tier-0 VRF. | Required |
| NSX Edge Cluster | Hosts the central gateway functions, NAT, and the built-in Layer 4 load balancer when you pick it. | Required |
| Tier-0 Gateway | Connects the NSX networks to the upstream routers. | Required |
| VPC Service Gateway | Runs the VPC's stateful services on the NSX Edge nodes. | Required |
| Built-in NSX Edge VPC Load Balancer | Layer 4 load balancing for the Supervisor and VKS. | Built-in LB only |
| VMware Avi Load Balancer | Load balancing, plus optional Layer 7 application delivery. | Avi only |
| Avi Controller | Configures virtual services and manages the Service Engines. | Avi only |
| Avi Service Engines | Carry the traffic for Avi virtual services and VIPs. | Avi only |
| Upstream physical router | Routes traffic to and from the Tier-0 uplinks. | Required |

The CTGW and the VPC Service Gateway are **separate** logical parts, both hosted on the Edges. Their active copies may sit on **different** Edge nodes. (The lab report shows exactly this: the CTGW is active on Edge 1, while the VPC gateways are active on Edge 0.)

### 9.2. Network Services Placement

Where each service runs, with each load balancer choice:

| Network service | Built-in NSX Edge VPC LB | VMware Avi Load Balancer |
|-----------------|--------------------------|--------------------------|
| Routing inside a VPC | Distributed VPC Gateway on the ESX hosts | Distributed VPC Gateway on the ESX hosts |
| Routing between VPCs | CTGW on the NSX Edges | CTGW on the NSX Edges |
| External routing | CTGW and Tier-0 on the NSX Edges | CTGW and Tier-0 on the NSX Edges |
| Auto-SNAT for Private-VPC subnets | VPC Service Gateway on the NSX Edges | VPC Service Gateway on the NSX Edges |
| Auto-SNAT for Private-TGW subnets | CTGW on the NSX Edges | CTGW on the NSX Edges |
| Custom stateful SNAT / DNAT | NSX Edges, at the gateway where it is configured | NSX Edges, at the gateway where it is configured |
| External IP (1:1 NAT) | NSX External IP mapping | NSX External IP mapping |
| Supervisor and VKS API VIPs | Built-in NSX Edge VPC LB | Avi Service Engines |
| Supervisor and VKS `LoadBalancer` services | Built-in NSX Edge VPC LB | Avi Service Engines |
| Layer 7 application routing | In-cluster ingress or Gateway API controller behind a Layer 4 VIP | Avi Service Engines, when Layer 7 virtual services are configured |
| Advanced analytics, WAF and GSLB | Not part of the built-in LB | Avi, with the right license and configuration |

For traffic that uses **Default Outbound NAT** (Auto-SNAT), the source subnet type decides where the translation happens:

| Subnet type | SNAT done by |
|-------------|--------------|
| Private-VPC subnet | The VPC Service Gateway |
| Private-TGW subnet | The Centralized Transit Gateway |

In both cases, the Tier-0 then routes the translated traffic to the upstream physical network.

### 9.3. Infrastructure Dependencies

| Component | Built-in NSX Edge VPC LB | VMware Avi Load Balancer |
|-----------|--------------------------|--------------------------|
| NSX Manager and overlay networking | Required, including host and Edge TEP connectivity | Required, including host and Edge TEP connectivity |
| NSX Edge Cluster and CTGW | Required | Required |
| Centralized External Connection | Required | Required |
| Tier-0 uplinks and upstream routing | Required | Required |
| VPC Connectivity Profile and IP blocks | Required. Pick the External and Private TGW IP Blocks. | Required. Pick the External and Private TGW IP Blocks. |
| North-South Services and Auto-SNAT | Turn both on before you turn on the Supervisor. | Turn both on before you turn on the Supervisor. |
| Integrated load balancer | Built-in load balancer on the NSX Edges | Avi Controller, Service Engine Group and Service Engines |
| Avi NSX integration | — | Register Avi with NSX and turn on VPC mode before you turn on the Supervisor. |
| Avi Service Engine networking | — | Management access to the Controller. Data traffic uses the VPC Services subnet. |

> In VCF 9.1 the CTGW and the Tier-0 have **separate** HA settings. Set **both** to **Active/Standby** for the Supervisor design in this guide. Use BGP or supported static routes on the Tier-0 uplinks, and check that the upstream routers route the External IP Block back. The centralized design uses the NSX Edges for these services and does **not** need a VNA.

### 9.4. NSX Edge Dependency When Using Avi Load Balancer

Avi Service Engines handle the connections to Avi VIPs. The NSX Edge Cluster still hosts the CTGW, the Tier-0 and the VPC Service Gateway, which do the routing and stateful NAT. Keep **North-South Services** and **Default Outbound NAT** turned on in the Supervisor's VPC Connectivity Profile.

| Traffic with Avi | Handled by |
|------------------|------------|
| A VKS node on a Private-VPC subnet pulls an image from an outside registry | The VPC Service Gateway does Auto-SNAT. |
| A workload on a Private-TGW subnet reaches an outside network with Auto-SNAT | The CTGW does Auto-SNAT. |
| A client connects to a Supervisor API, VKS API or app VIP | Avi Service Engines load-balance the connection. |
| Workloads on Private-TGW subnets in different VPCs talk through the same CTGW | The CTGW routes between the VPCs. |
| Outside routers learn VPC routes through BGP | The Tier-0 advertises the configured VPC routes. |

---

## 10. Default and Dedicated Transit Gateway Architectures

In VCF 9.1.1 you can build centralized NSX VPC networking in two ways:

- **Default (guided workflow):** reuse the existing **Default Transit Gateway** and **default VPC Connectivity Profile**, and let the *Setup Network Connectivity* wizard build the rest. See [Chapter 11](#11-configure-centralized-connectivity-with-the-default-transit-gateway).
- **Dedicated (individual configuration):** build or reuse each part yourself from the vSphere Client and NSX Manager menus, including a **dedicated Centralized Transit Gateway** and its **own VPC Connectivity Profile**. See [Chapter 12](#12-configure-centralized-connectivity-with-a-dedicated-transit-gateway).

Both give the Supervisor everything it needs: NSX Edges, Edge Cluster, Tier-0, external routing, Centralized External Connection, IP blocks, transit gateway and VPC network services. They differ in **how** you build them, **who owns** the resources, how **flexible** they are, how the parts are **linked**, and how you **run and tear them down**.

### 10.1. Default vs. Dedicated Connectivity Architecture – Configuration Comparison

| Item | Default (guided wizard) – Chapter 11 | Dedicated (individual menus) – Chapter 12 |
|------|--------------------------------------|-------------------------------------------|
| How you configure it | *Setup Network Connectivity* wizard | Separate configuration menus |
| Approach | Guided, all in one | One part at a time |
| Transit gateway name | `Default Transit Gateway` | `Centralized TGW` |
| Transit gateway type | Existing default resource | Its own, dedicated resource |
| Transit gateway connectivity | Centralized | Centralized |
| Transit gateway HA mode | Active/Standby (reference design) | Active/Standby (reference design) |
| VPC Connectivity Profile | `default` | `mgmt-vpc-centralized` |
| Profile type | Existing default profile | Its own, dedicated profile |
| NSX Project | Default | Default, or one you choose |
| Network span | Default Span | Default, or one you choose |
| NSX Edge Cluster | Built by the wizard | Built separately, or reused |
| Edge appliance size | Set in the wizard | Set separately |
| Edge TEP IP pool | Picked in the wizard | Set up separately, or reused |
| Edge uplink port groups | Set in the wizard | Set up separately, or reused |
| Tier-0 Gateway | Built by the wizard | Built separately, or reused |
| External routing – BGP / BFD | Set in the wizard | Set separately |
| Centralized External Connection | Built by the wizard | Built separately, or reused |
| External IP Block | Created first, then linked | Created separately, or reused |
| Private TGW IP Block | Created first, then linked | Created separately, or reused |
| Links between parts | Done by the wizard | Done by you, one by one |
| North-South Services | Checked and set after deployment | Full control |
| Default Outbound NAT | Checked and set after deployment | Set when you create the profile |
| Built-in load balancing | Per your load balancer choice | Per your load balancer choice |
| Flexibility | Standard workflow | More advanced options |
| Resource separation | Shares the default gateway and profile | Own gateway and profile |
| Lifecycle | Shared with the default resources | Gateway and profile managed on their own |
| Complexity | Lower | Higher |
| Effort to set up | Less | More |
| Automation | Scripts for deploy and reset | Scripts for deploy and cleanup |
| Cleanup | **Reset** the default gateway and profile | **Delete** the dedicated gateway and profile |
| Checking the result | Required | Required |
| Supervisor enablement | Supported | Supported |

### 10.2. Architecture Selection – Deployment Considerations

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

### 10.3. Default Connectivity Architecture

The default approach uses the existing **Default Transit Gateway** and **default VPC Connectivity Profile** to make deployment simpler.

The guided *Setup Network Connectivity* wizard does it all in one place: deploys the NSX Edge appliances, builds the Edge Cluster, sets up transport networking, builds the Tier-0 Gateway and external routing, creates the Centralized External Connection, and links the IP blocks.

After the wizard finishes, you review the default VPC Connectivity Profile and set the IP blocks, Edge Cluster, North-South Services and Default Outbound NAT.

This lowers the setup complexity and effort while still giving the Supervisor the centralized network it needs.

When you tear it down, the system's Default Transit Gateway and default profile are **kept**. Their settings are **reset**, not deleted.

**Best for:** first VCF deployments, new environments, standard designs, labs, proofs of concept, and anywhere you do not need a dedicated transit gateway or profile.

---

## 11. Configure Centralized Connectivity with the Default Transit Gateway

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
| CIDR | `10.55.16.0/20` |

#### 11.1.2. Configure the Private Transit Gateway IP Block

| Setting | Value |
|---------|-------|
| IP block type | Private – Transit Gateway IP Block |
| Action | Create new |
| Name | `mgmt-vpc-private-trgw` |
| Visibility | Private |
| CIDR | `172.21.0.0/16` |

### 11.2. Setup Network Connectivity – Guided Workflow

**Where to click in the vSphere Client:**

```
Inventory → Hosts and Clusters
Hosts and Clusters → mgmt-vcsa.platformlab.vcf → Networks → Transit Gateways → Setup Network Connectivity
```

#### 11.2.1. Transit Gateway Connectivity

| Setting | Value |
|---------|-------|
| Gateway name | `Default Transit Gateway` |
| Network span | Default Span |
| Gateway connectivity | Centralized |
| Connection type | Centralized Connection |

#### 11.2.2. NSX Edge Appliance Sizing

The lab uses **Large**.

| Size | vCPU | Memory | Disk | Best for |
|------|------|--------|------|----------|
| Small | 2 | 4 GB | 200 GB | Small setups with little traffic. |
| Medium | 4 | 8 GB | 200 GB | Medium setups that need Layer 2 to Layer 4 services. |
| **Large** | **8** | **32 GB** | **200 GB** | Larger setups with more traffic and more network services. |
| Extra Large | 16 | 64 GB | 200 GB | Setups that need advanced NSX services and more processing power. |

#### 11.2.3. Configure the NSX Edge Cluster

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

#### 11.2.4. Configure the First NSX Edge Appliance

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

#### 11.2.5. Configure the Second NSX Edge Appliance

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

#### 11.2.6. Configure NSX Edge Appliance Credentials

Turn off automatic password generation if you want to set and manage the Edge passwords yourself.

| Setting | Value |
|---------|-------|
| Auto-generate passwords | Off |
| Password setting | Set passwords |
| Root password | *[stored securely]* |
| Admin password | *[stored securely]* |
| Audit password | *[stored securely]* |

#### 11.2.7. Workload Domain Connectivity – Tier-0 Gateway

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

#### 11.2.8. Configure Tier-0 External Uplinks and BGP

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

#### 11.2.9. VPC Network Configuration

Pick the IP blocks you created in [11.1](#111-configure-external-and-private-ip-blocks).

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

#### 11.2.10. Review and Deploy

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

### 11.3. Post-Deployment Infrastructure Validation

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

### 11.4. Deployment Screen Captures and Visual Configuration Reference

See [19.1](#191-network-connectivity---guided-workflow) for screenshots of each wizard page.

---

## 12. Configure Centralized Connectivity with a Dedicated Transit Gateway

This approach uses the separate vSphere Client and NSX Manager menus to build each part of the centralized NSX VPC network yourself. Compared with the guided wizard in [Chapter 11](#11-configure-centralized-connectivity-with-the-default-transit-gateway), it gives you full control over placement, Edges, transport networking, routing, transit gateway links and VPC network services.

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

### 12.1. Configure External and Private IP Blocks

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → IP Blocks → Add IP Address Block
```

#### 12.1.1. Configure the External IP Block

| Setting | Value |
|---------|-------|
| IP block type | VPC External IP Block |
| Name | `mgmt-vpc-external` |
| Visibility | External |
| CIDR | `10.55.16.0/20` |

#### 12.1.2. Configure the Private Transit Gateway IP Block

| Setting | Value |
|---------|-------|
| IP block type | Private – Transit Gateway IP Block |
| Name | `mgmt-vpc-private-trgw` |
| Visibility | Private |
| CIDR | `172.21.0.0/16` |

### 12.2. Configure the Edge TEP IP Address Pool

**Where to click in NSX Manager:**

```
Networking → IP Address Pools → Add IP Address Pool
```

Create a new IP pool for Edge tunnel endpoints, or reuse an existing TEP pool that has enough free addresses. Plan **two TEP addresses per Edge**. The lab reuses the host TEP pool `platformlab-cl01-tep01` on VLAN 204.

### 12.3. Configure Edge Uplink Distributed Port Groups

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → platformlab-cl01-vds01 → Distributed Port Group → New Distributed Port Group
```

#### 12.3.1. Distributed Port Group Configuration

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

#### 12.3.2. Edge Uplink Teaming Configuration

Make a **different** VDS uplink active on each port group, with the other as standby.

| Edge uplink | Edge interface | Active uplink | Standby uplink |
|-------------|----------------|---------------|----------------|
| Edge uplink 01 | fp-eth0 | uplink0 | uplink1 |
| Edge uplink 02 | fp-eth1 | uplink1 | uplink0 |

### 12.4. Deploy the NSX Edge Cluster

**Where to click in the vSphere Client:**

```
Inventory → Hosts and Clusters
Hosts and Clusters → mgmt-vcsa.platformlab.vcf → Configure → Networking → Edge Clusters → Add Cluster
```

#### 12.4.1. NSX Edge Cluster Configuration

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

#### 12.4.2. NSX Edge Appliance Configuration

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

### 12.5. Configure the Tier-0 Gateway and External Routing

**Where to click in NSX Manager:**

```
Networking → Tier-0 Gateways → Add Gateway
```

The Tier-0 Gateway connects the centralized NSX VPC network to the physical network.

#### 12.5.1. Tier-0 Gateway Configuration

| Setting | Value |
|---------|-------|
| Tier-0 Gateway name | `T0-MGMT` |
| NSX Edge Cluster | `mgmt-nsx-eg-cl01` |
| HA mode | Active/Standby |
| External routing | BGP |
| Local BGP AS number | 65033 |
| BGP | On |

#### 12.5.2. Tier-0 External Interfaces and BGP Configuration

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

### 12.6. Configure the Centralized External Connection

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

### 12.7. Configure the NSX Project and Network Span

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

### 12.8. Configure the Centralized Transit Gateway (CTGW)

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Networks → Transit Gateways
```

#### 12.8.1. Transit Gateway Configuration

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

#### 12.8.2. Associate the Centralized External Connection

Attach the Centralized External Connection from [12.6](#126-configure-the-centralized-external-connection) to `Centralized TGW`.

### 12.9. Configure the Centralized VPC Connectivity Profile

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → Virtual Private Clouds → Configure → Settings → Connectivity Profiles → Add VPC Connectivity Profile
```

#### 12.9.1. VPC Connectivity Profile Configuration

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

#### 12.9.2. VPC Network Services – Configuration Overview

| Service | What it does |
|---------|--------------|
| North-South Services | Turns on the VPC Service Gateway and its central services, such as the gateway firewall and NAT. |
| Default Outbound NAT | Lets private VPC workloads reach the outside by translating their source address (SNAT). |
| External IP Block for NAT | The External IP Block that supplies the SNAT addresses. |
| Built-in load balancing | NSX load balancing on the Edge Cluster, when you pick it as the Supervisor load balancer. |

### 12.10. Post-Deployment Infrastructure Validation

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

### 12.11. Deployment Screen Captures and Visual Configuration Reference

See [19.2](#192-network-connectivity---individual-configuration) for screenshots.

---

## 13. Enable the Supervisor in the vSphere Client

This uses the vSphere Client to turn on a Supervisor with **VCF Networking with VPC**, on top of the centralized NSX VPC network you built in Chapter 11 or 12.

**Before you start:** every centralized NSX VPC networking part must be deployed, set up and checked.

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
| 4 | Management Network | Set the network, static IP range, gateway, DNS servers, search domains and NTP servers. |
| 5 | Workload Network | Pick the NSX Project and the centralized VPC Connectivity Profile. Set the private VPC CIDR and the Service CIDR. |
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
| Control plane high availability | On (3 control plane VMs) |

#### 13.2.3. Storage

| Setting | Value |
|---------|-------|
| Control plane storage policy | vSAN Default Storage Policy |
| Ephemeral disks storage policy | vSAN Default Storage Policy |
| Image cache storage policy | vSAN Default Storage Policy |

#### 13.2.4. Management Network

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

#### 13.2.5. Workload Network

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

> If you built the network with the **default transit gateway** ([Chapter 11](#11-configure-centralized-connectivity-with-the-default-transit-gateway)), pick the `default` VPC Connectivity Profile here instead.

The private VPC CIDR, the Service CIDR and the External IP Block must **not overlap** each other.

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

The exported file is useful for documentation, keeping deployments the same, automation, troubleshooting, and building future Supervisors. This lab's export is in [`wcp-config-lab-supervisor-nsx-vpc-centralized/`](./wcp-config-lab-supervisor-nsx-vpc-centralized/).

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

### 13.5. Deployment Screen Captures and Visual Configuration Reference

See [19.3](#193-supervisor-enablement) for screenshots of each wizard page.

---

## 14. Centralized Connectivity with the Default Transit Gateway - Lifecycle Automation

These scripts build, check and tear down centralized NSX VPC networking using the **Default Transit Gateway**. They live in [`21-configure-centralized-default-transit-gateway-connectivity/`](./21-configure-centralized-default-transit-gateway-connectivity/). Inputs are listed in [`Deployment-Inputs.md`](./21-configure-centralized-default-transit-gateway-connectivity/Deployment-Inputs.md).

They fall into two groups:

- **Deploy and check (11–15):** create the IP blocks, the Edge uplink port groups, the Edge Cluster with its Tier-0 and BGP, and the connectivity profile. Then compare what is live with what was sent.
- **Clean up and check (21–25):** remove everything in reverse order, then confirm it is gone. The system's Default Transit Gateway and default profile are **reset**, not deleted.

| Script | What it does |
|--------|--------------|
| **Deploy and check** | |
| [`11-create-vpc-ip-blocks.sh`](./21-configure-centralized-default-transit-gateway-connectivity/11-create-vpc-ip-blocks.sh) | Creates or updates the External IP Block and the Private Transit Gateway IP Block. |
| [`12-create-edge-uplink-port-groups.sh`](./21-configure-centralized-default-transit-gateway-connectivity/12-create-edge-uplink-port-groups.sh) | Creates two VLAN trunk port groups on the existing VDS, with opposite active and standby uplinks. Checks they were created and reports their network IDs. |
| [`13-deploy-edge-cluster.sh`](./21-configure-centralized-default-transit-gateway-connectivity/13-deploy-edge-cluster.sh) | Deploys two Large NSX Edges and their Edge Cluster. Sets up the external VLAN segment, an Active/Standby Tier-0, BGP peering and the Centralized External Connection. Sets up the Default Transit Gateway and adds the IP blocks to the default VPC Connectivity Profile. |
| [`14-create-vpc-connectivity-profile.sh`](./21-configure-centralized-default-transit-gateway-connectivity/14-create-vpc-connectivity-profile.sh) | Creates or updates the `mgmt-vpc-centralized` profile on the Default Transit Gateway. Links the IP blocks and Edge Cluster, and turns on North-South Services and Default Outbound NAT. |
| [`15-check-vpc-centralized-connectivity.sh`](./21-configure-centralized-default-transit-gateway-connectivity/15-check-vpc-centralized-connectivity.sh) | Compares live NSX and vCenter settings with the saved output of scripts 11–14. Checks Edge readiness, realization, links between parts, and that BGP is up on both Edges. |
| **Clean up and check** | |
| [`21-remove-vpc-connectivity-profile.sh`](./21-configure-centralized-default-transit-gateway-connectivity/21-remove-vpc-connectivity-profile.sh) | Checks the NSX Project has no VPCs. Removes `mgmt-vpc-centralized` and clears the IP block links from the default profile. |
| [`22-remove-edge-cluster.sh`](./21-configure-centralized-default-transit-gateway-connectivity/22-remove-edge-cluster.sh) | Removes the centralized settings and external connection from the Default Transit Gateway. Then removes the Tier-0, external VLAN segment, Edge Cluster, Edges and uplink profile. |
| [`23-remove-edge-uplink-port-groups.sh`](./21-configure-centralized-default-transit-gateway-connectivity/23-remove-edge-uplink-port-groups.sh) | Checks no VMs are still attached, then deletes both Edge uplink port groups and confirms the vCenter tasks finished. |
| [`24-remove-vpc-ip-blocks.sh`](./21-configure-centralized-default-transit-gateway-connectivity/24-remove-vpc-ip-blocks.sh) | Deletes the two IP blocks once nothing uses them, then confirms they are gone from NSX. |
| [`25-verify-centralized-connectivity-reset.sh`](./21-configure-centralized-default-transit-gateway-connectivity/25-verify-centralized-connectivity-reset.sh) | Checks every cleanup target recorded by scripts 21–24. Confirms removal from NSX and vCenter, and lists anything still present or still being deleted. |

---

## 15. Centralized Connectivity with a Dedicated Transit Gateway - Lifecycle Automation

These scripts do the same job as [Chapter 14](#14-centralized-connectivity-with-the-default-transit-gateway---lifecycle-automation), but build a **dedicated** Centralized Transit Gateway (`Centralized TGW`, ID `mgmt-vpc-centralized-tgw`) and its own profile. They live in [`22-configure-centralized-dedicated-transit-gateway-connectivity/`](./22-configure-centralized-dedicated-transit-gateway-connectivity/). Inputs are listed in [`Deployment-Inputs.md`](./22-configure-centralized-dedicated-transit-gateway-connectivity/Deployment-Inputs.md).

On cleanup, the dedicated gateway and profile are **deleted**. The system defaults are left alone.

| Script | What it does |
|--------|--------------|
| **Deploy and check** | |
| [`11-create-vpc-ip-blocks.sh`](./22-configure-centralized-dedicated-transit-gateway-connectivity/11-create-vpc-ip-blocks.sh) | Creates or updates the External IP Block and the Private Transit Gateway IP Block. |
| [`12-create-edge-uplink-port-groups.sh`](./22-configure-centralized-dedicated-transit-gateway-connectivity/12-create-edge-uplink-port-groups.sh) | Creates two VLAN trunk port groups with opposite active and standby uplinks. Checks they were created and reports their vCenter network IDs. |
| [`13-deploy-edge-cluster.sh`](./22-configure-centralized-dedicated-transit-gateway-connectivity/13-deploy-edge-cluster.sh) | Deploys two NSX Edges and their Edge Cluster. Sets up the Tier-0, external interfaces, BGP and the Centralized External Connection. Creates the dedicated Centralized Transit Gateway and connects it to the Tier-0. |
| [`14-create-vpc-connectivity-profile.sh`](./22-configure-centralized-dedicated-transit-gateway-connectivity/14-create-vpc-connectivity-profile.sh) | Creates or updates the `mgmt-vpc-centralized` profile. Links the dedicated transit gateway, both IP blocks and the Edge Cluster. |
| [`15-check-vpc-centralized-connectivity.sh`](./22-configure-centralized-dedicated-transit-gateway-connectivity/15-check-vpc-centralized-connectivity.sh) | Compares live NSX and vCenter settings with the saved output of scripts 11–14. Checks Edge readiness, Edge Cluster health, BGP sessions and gateway realization. |
| **Clean up and check** | |
| [`21-remove-vpc-connectivity-profile.sh`](./22-configure-centralized-dedicated-transit-gateway-connectivity/21-remove-vpc-connectivity-profile.sh) | Checks the NSX Project has no VPCs. Removes the named profile and clears the lab IP block links from the system default profile. |
| [`22-remove-edge-cluster.sh`](./22-configure-centralized-dedicated-transit-gateway-connectivity/22-remove-edge-cluster.sh) | Checks the NSX Project has no VPCs. Removes the dedicated transit gateway, its connection to the Tier-0, the lab routing parts, the Edge Cluster and the Edges. |
| [`23-remove-edge-uplink-port-groups.sh`](./22-configure-centralized-dedicated-transit-gateway-connectivity/23-remove-edge-uplink-port-groups.sh) | Checks no VMs are still attached, then deletes both Edge uplink port groups and confirms the vCenter tasks finished. |
| [`24-remove-vpc-ip-blocks.sh`](./22-configure-centralized-dedicated-transit-gateway-connectivity/24-remove-vpc-ip-blocks.sh) | Deletes the two IP blocks once nothing uses them, and waits for NSX to confirm. |
| [`25-verify-centralized-connectivity-reset.sh`](./22-configure-centralized-dedicated-transit-gateway-connectivity/25-verify-centralized-connectivity-reset.sh) | Checks every cleanup target recorded by scripts 21–24. Confirms the NSX resources and vCenter port groups are gone. |

---

## 16. Supervisor Enablement with Centralized NSX VPC Networking - Lifecycle Automation

These scripts manage the whole life of a Supervisor with centralized NSX VPC networking. They live in [`23-supervisor-nsx-vpc-centralized-enablement/`](./23-supervisor-nsx-vpc-centralized-enablement/). Inputs are listed in [`Deployment-Inputs.md`](./23-supervisor-nsx-vpc-centralized-enablement/Deployment-Inputs.md).

They fall into three groups:

- **Zone scripts (11–12):** create and delete the vSphere Zone.
- **Deploy scripts (21–22):** turn on the Supervisor, either in a zone or straight on the cluster.
- **Remove script (23):** turn the Supervisor off.

The scripts use the `mgmt-vpc-centralized` profile, private CIDR `172.30.0.0/16` and Service CIDR `10.199.0.0/16`. They build on the network from [Chapter 14](#14-centralized-connectivity-with-the-default-transit-gateway---lifecycle-automation) or [Chapter 15](#15-centralized-connectivity-with-a-dedicated-transit-gateway---lifecycle-automation).

| Script | What it does |
|--------|--------------|
| [`11-create-supervisor-zone.sh`](./23-supervisor-nsx-vpc-centralized-enablement/11-create-supervisor-zone.sh) | Creates `lab-zone-01` (or reuses it), links it to the cluster if needed, and checks the cluster is its only member. |
| [`12-delete-supervisor-zone.sh`](./23-supervisor-nsx-vpc-centralized-enablement/12-delete-supervisor-zone.sh) | Checks no Supervisor uses the zone or cluster, unlinks the cluster if needed, deletes the empty zone, and confirms it is gone. |
| [`21-enable-supervisor-on-zones.sh`](./23-supervisor-nsx-vpc-centralized-enablement/21-enable-supervisor-on-zones.sh) | Checks the existing zone holds only the chosen cluster, then turns on the Supervisor with centralized NSX VPC networking. |
| [`22-enable-supervisor-on-cluster.sh`](./23-supervisor-nsx-vpc-centralized-enablement/22-enable-supervisor-on-cluster.sh) | Turns on the Supervisor with centralized NSX VPC networking straight on the cluster. vCenter creates a zone if needed. |
| [`23-disable-supervisor.sh`](./23-supervisor-nsx-vpc-centralized-enablement/23-disable-supervisor.sh) | Finds the Supervisor by name and starts removing its control plane, namespaces, workloads and settings, in the background. |

---

## 17. NSX, VPC, and Supervisor Reporting Scripts

These scripts write as-built reports of what is deployed. They live in [`24-supervisor-nsx-vpc-networking-documentation/`](./24-supervisor-nsx-vpc-networking-documentation/).

There are three reports:

- **NSX infrastructure (01):** Edge clusters and nodes, Tier-0 gateways, BGP neighbors and BGP status. VNA clusters too, where they exist.
- **VPC networking (02):** each VPC's subnets, NAT rules, load balancers, transit gateways and external connections. For centralized connections, it also shows the upstream Tier-0.
- **Supervisor (03):** the Supervisor, where it runs, its namespaces, network settings, IP allocations and the NSX VPC parts behind it.

| Script | What it reports |
|--------|-----------------|
| [`01-document-nsx-configuration.sh`](./24-supervisor-nsx-vpc-networking-documentation/01-document-nsx-configuration.sh) | Text report and JSON inventory: VNA appliances, Edge clusters and nodes, Tier-0 gateways, BGP neighbors, and BGP state per Edge. |
| [`02-document-vpc-configuration.sh`](./24-supervisor-nsx-vpc-networking-documentation/02-document-vpc-configuration.sh) | Per-VPC text report: subnets, NAT, load balancers, transit gateways and external connections, including the upstream Tier-0 path. |
| [`03-document-supervisor-configuration.sh`](./24-supervisor-nsx-vpc-networking-documentation/03-document-supervisor-configuration.sh) | Supervisor and namespace text report: cluster settings, namespace networks, address allocations, and the NSX network stack for each VPC used. |

---

## 18. Centralized Connectivity and Supervisor Enablement - Terraform Automation

These four Terraform projects do the same work as the scripts, but as **Infrastructure as Code**. You describe what you want in files, and Terraform builds it and keeps track of it.

The network setup is kept separate from the Supervisor deployment, so each project has its own state and can be managed on its own. Each project has its own `Readme.md`, `Deployment-Inputs.md`, and `01-plan.sh`, `02-apply.sh` and `03-destroy.sh` wrappers.

| Terraform project | What it does |
|-------------------|--------------|
| [`terraform-configure-centralized-transit-gateway-connectivity`](./terraform-configure-centralized-transit-gateway-connectivity/) | Builds centralized connectivity with a dedicated Centralized Transit Gateway. Uses the NSX and vSphere providers, plus REST calls and Python helpers for objects the native providers do not cover. |
| [`terraform-configure-centralized-transit-gateway-connectivity-native`](./terraform-configure-centralized-transit-gateway-connectivity-native/) | Builds the same dedicated `Centralized TGW` (`mgmt-vpc-centralized-tgw`), its profile and Tier-0 attachment using **only** the native NSX (`vmware/nsxt`) and vSphere (`vmware/vsphere`) providers. |
| [`terraform-supervisor-nsx-vpc-centralized-enablement-on-cluster`](./terraform-supervisor-nsx-vpc-centralized-enablement-on-cluster/) | Turns on the Supervisor straight on an existing cluster. Terraform owns the Supervisor; the cluster and NSX network stay outside its control. |
| [`terraform-supervisor-nsx-vpc-centralized-enablement-on-zones`](./terraform-supervisor-nsx-vpc-centralized-enablement-on-zones/) | Creates a vSphere Zone, links the cluster to it, and turns on the Supervisor in that zone. Terraform owns **both** the zone and the Supervisor. |

> **Use only one connectivity project per environment.** The mixed and native connectivity projects manage the same kind of objects with separate state. Do not apply one over resources the other manages. Check each project's `Readme.md` for its tested status before you use it.

---

## 19. Deployment Screenshot Index

The screenshots go with the steps in Chapters 11, 12 and 13.

### 19.1. Network Connectivity - Guided Workflow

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

### 19.2. Network Connectivity - Individual Configuration

| Step | Page | Screenshot |
|------|------|------------|
| 01 | Create External IP Block | [01-add-ip-block-external.png](./screen-captures/connectivity-individual-configuration/01-add-ip-block-external.png) |
| 02 | Create Private IP Block | [02-add-ip-block-private.png](./screen-captures/connectivity-individual-configuration/02-add-ip-block-private.png) |
| 15 | NSX – Centralized Transit Gateway | [15-nsx-centralized-tgw.png](./screen-captures/connectivity-individual-configuration/15-nsx-centralized-tgw.png) |

### 19.3. Supervisor Enablement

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

## 20. As-Built Configuration Reports

Reports from the lab, taken on 2026-11-25 with the scripts in [Chapter 17](#17-nsx-vpc-and-supervisor-reporting-scripts). They show the **dedicated transit gateway** build.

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

## 21. Glossary

| Term | Meaning |
|------|---------|
| **NSX Project** | A separate space in NSX for networking and security settings. The Supervisor creates its namespace VPCs inside it. A vSphere admin must create custom projects in NSX in advance; the **Default** project already exists. |
| **VPC Connectivity Profile** | Settings for a project that say which transit gateway, IP blocks, Edge Cluster and network services (such as NAT) new VPCs use. |
| **External IP Blocks** | NSX address blocks that supply public subnets, SNAT addresses, and IPs for Kubernetes Ingresses and `LoadBalancer` services. Public subnets can be reached from outside the VPC. SNAT lets workloads on private subnets reach outside networks. The Supervisor gives each namespace one SNAT IP and one shared ingress IP, and each `LoadBalancer` service its own IP. Must not overlap the Service CIDR or private CIDRs in the same VPC. |
| **Private (Transit Gateway) IP Blocks** | Private address blocks linked to the VPC Connectivity Profile. Used for Private-TGW subnets and traffic between VPCs. Not advertised to the physical network. |
| **Private (VPC) CIDRs** | Address ranges for private subnets, which can only be reached inside the VPC. Must not overlap the Service CIDR or External IPs in the same VPC. At least one range must be bigger than 64 addresses (/25 or larger). |
| **Service CIDR** | Internal range for Kubernetes `ClusterIP` services. Must not overlap the management parts (vCenter, NSX, ESX hosts, DNS, NTP), and should not overlap other data center networks that talk to workloads. |
| **Centralized Transit Gateway (CTGW)** | Connects VPCs to each other and, through the Centralized External Connection, to the Tier-0 Gateway. Runs on the NSX Edge Cluster. |
| **Centralized External Connection** | The link between a Centralized Transit Gateway and a Tier-0 (or Tier-0 VRF) Gateway. |
| **Tier-0 Gateway** | The NSX router that connects NSX networks to the physical network, usually with BGP. |
| **VPC Service Gateway** | Per-VPC stateful services (NAT, gateway firewall, load balancing) hosted on the Edges. Turned on by *North-South Services*. |
| **TEP (Tunnel Endpoint)** | The address on a host or Edge that sends and receives NSX overlay (Geneve) traffic. |
| **BFD** | Bidirectional Forwarding Detection: a fast check that spots a failed routing neighbor in under a second. |

---

## 22. References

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
