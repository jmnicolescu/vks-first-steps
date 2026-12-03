<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: 2026-11-29
description: Detailed guide to designing and enabling a vSphere Supervisor with VDS networking and Foundation Load Balancer in VCF 9.1.1, by hand, with Bash scripts or with Terraform.
keywords: VCF 9.1.1, vSphere Supervisor, VDS networking, Foundation Load Balancer, FLB, VKS, VLAN, vSphere Zone, Terraform
lang: en
-->

# Enable a Supervisor with VDS Networking and Foundation Load Balancer

This guide shows how to enable a **Supervisor** in VMware Cloud Foundation (VCF) 9.1.1 using plain **vSphere Distributed Switch (VDS)** networking and the built-in **Foundation Load Balancer (FLB)**. No NSX is needed.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Supervisor enablement is a prerequisite for deploying VKS clusters.

For a shorter version that covers only the requirements, setup steps, screenshots and as-built reports, see the **[short guide](./Readme.md)**.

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

This detailed guide covers all of it: design choices, requirements, the manual path, troubleshooting, and how to use the scripts and Terraform. For the manual path only, see the [short guide](./Readme.md).

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Intake Form](#2-intake-form)
3. [Supervisor Networking Architecture and Load Balancer Selection](#3-supervisor-networking-architecture-and-load-balancer-selection)
4. [Supervisor Networking and Load Balancer MTU Requirements](#4-supervisor-networking-and-load-balancer-mtu-requirements)
5. [Supervisor Networking Models: Advantages, Limitations, and Requirements](#5-supervisor-networking-models-advantages-limitations-and-requirements)
6. [VDS Networking and Foundation Load Balancer: Architectural Design Considerations](#6-vds-networking-and-foundation-load-balancer-architectural-design-considerations)
7. [Supervisor and Foundation Load Balancer Network Requirements](#7-supervisor-and-foundation-load-balancer-network-requirements)
8. [Supervisor Deployment Prerequisites and Validation](#8-supervisor-deployment-prerequisites-and-validation)
9. [Configure VDS VLAN Connectivity in the vSphere Client](#9-configure-vds-vlan-connectivity-in-the-vsphere-client)
10. [Enable the Supervisor in the vSphere Client](#10-enable-the-supervisor-in-the-vsphere-client)
11. [Supervisor Deployment - Troubleshooting](#11-supervisor-deployment---troubleshooting)
12. [VDS Network Connectivity - Lifecycle Automation](#12-vds-network-connectivity---lifecycle-automation)
13. [Supervisor Enablement with VDS Networking and Foundation Load Balancer - Lifecycle Automation](#13-supervisor-enablement-with-vds-networking-and-foundation-load-balancer---lifecycle-automation)
14. [Supervisor and Foundation Load Balancer Reporting Scripts](#14-supervisor-and-foundation-load-balancer-reporting-scripts)
15. [VDS Network Connectivity and Supervisor Enablement - Terraform Automation](#15-vds-network-connectivity-and-supervisor-enablement---terraform-automation)
16. [Supervisor Deployment Screenshot Index](#16-supervisor-deployment-screenshot-index)
17. [As-Built Configuration Reports](#17-as-built-configuration-reports)
18. [References](#18-references)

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
3. Check the values against [Chapter 7](#7-supervisor-and-foundation-load-balancer-network-requirements) and [Chapter 8](#8-supervisor-deployment-prerequisites-and-validation).
4. Use the completed form as your input for the manual steps in [Chapter 9](#9-configure-vds-vlan-connectivity-in-the-vsphere-client) and [Chapter 10](#10-enable-the-supervisor-in-the-vsphere-client), or for the scripts and Terraform in Chapters 12 to 15.

The values in this guide are the lab's filled-in example.

---

## 3. Supervisor Networking Architecture and Load Balancer Selection

A Supervisor can use one of three networking models. Two of them use NSX. This chapter introduces the three models, compares them and shows which load balancers work with each. This guide covers the **VDS Networking and Foundation Load Balancer** model.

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
| VNA Cluster | Not needed | Needed for Supervisor | Not needed |
| External connection type | Centralized | Distributed VLAN | Physical VLAN |
| Transit Gateway | Centralized (CTGW) | Distributed (DTGW) | Not used |
| Workload networking | NSX overlay / VPC subnets | NSX overlay / VPC subnets | VDS VLAN port groups |
| NSX Tunnel Endpoints (TEPs) | Needed | Needed | Not needed |
| Physical network MTU | More than 1600 (1700+ recommended) | More than 1600 (1700+ recommended) | At least 1500 (1600 with FLB, see [Chapter 4](#4-supervisor-networking-and-load-balancer-mtu-requirements)) |
| Traffic in and out of the environment | Through NSX Edge nodes | Spread across ESX hosts | Through the physical network |
| Upstream routing | Tier-0 with BGP or static routes | Physical VLAN gateway | Physical VLAN gateway |
| VKS node IP addresses | Private VPC subnets | Private VPC subnets | Workload VLAN subnets |
| Outbound address translation (SNAT) | Done by NSX Edge | Done by VNA | Done outside, if needed |
| VPC network services | Built in | Built in | Not available |
| Built-in load balancer | NSX Edge Load Balancer | VNA Load Balancer | Foundation Load Balancer |
| VMware Avi Load Balancer | Works | Works | Works |
| VCF Automation can create/change/delete namespaces | Yes | Yes | **No** |

### 3.2. Load Balancer Compatibility and Selection

| Networking design | NSX Edge LB | VNA LB | Foundation LB | VMware Avi LB |
|-------------------|-------------|--------|---------------|---------------|
| Centralized NSX VPC | Yes | – | – | Yes |
| Distributed NSX VPC (VLAN) | – | Yes | – | Yes |
| **VDS Networking** | – | – | **Yes** | **Yes** |

### 3.3. Load Balancer Service Integration

Whichever load balancer you pick handles **all** load-balanced traffic for that Supervisor. You cannot mix them.

| Design | Supervisor API | Supervisor Services | VKS Cluster API | VKS LoadBalancer Services |
|--------|----------------|---------------------|-----------------|---------------------------|
| Centralized VPC + built-in LB | NSX Edge LB | NSX Edge LB | NSX Edge LB | NSX Edge LB |
| Centralized VPC + Avi | Avi SE | Avi SE | Avi SE | Avi SE |
| Distributed VPC + built-in LB | VNA LB | VNA LB | VNA LB | VNA LB |
| Distributed VPC + Avi | Avi SE | Avi SE | Avi SE | Avi SE |
| **VDS + Foundation LB** | **Foundation LB** | **Foundation LB** | **Foundation LB** | **Foundation LB** |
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
| Main purpose | Built-in L4 for centralized VPCs | Built-in L4 for distributed VPCs | **Simple L4 for VDS Supervisors** | Full enterprise load balancing |

**In short:** FLB is the simple choice. It handles basic Layer 4 load balancing and vCenter manages it for you. If you need web firewalling, Layer 7 rules, or global load balancing, use Avi instead.

### 3.5. Important Things to Know

- **Centralized VPC with Avi:** Avi does **not** remove the need for an NSX Edge Cluster and Tier-0 Gateway.
- **Distributed VPC with Avi:** Avi does **not** remove the need for a VNA Cluster. The VNA still does outbound NAT.
- **Distributed VLAN connectivity:** only the *external* connection uses a VLAN. Workloads still run on NSX overlay networks in that design.
- **Foundation Load Balancer** is only for VDS-based Supervisors.
- **Application load balancing:** the tables above describe the load balancer built into the Supervisor, not ingress controllers you deploy yourself (such as Contour or Istio).
- **Scope:** this comparison covers the three designs above. It does not cover classic NSX segment networking, distributed VXLAN connectivity, or the TEP-less VLAN-backed VPC option that is also available in VCF 9.1.1.

---

## 4. Supervisor Networking and Load Balancer MTU Requirements

The smallest MTU you need depends on both the networking design and the load balancer.

**Key point:** with VDS networking and Foundation Load Balancer, you need an MTU of **at least 1600 bytes**, even though NSX is not used. Both the VDS and the physical network must support it.

| Networking design | Load balancer | Minimum MTU |
|-------------------|---------------|-------------|
| VDS Networking | Foundation Load Balancer | **1600 bytes** |
| VDS Networking | VMware Avi Load Balancer | 1500 bytes |
| Centralized NSX VPC | NSX Edge Load Balancer | 1600+ bytes (for NSX overlay traffic) |
| Centralized NSX VPC | VMware Avi Load Balancer | 1600+ bytes (for NSX overlay traffic) |
| Distributed NSX VPC | VNA Load Balancer | 1600+ bytes (for NSX overlay traffic) |
| Distributed NSX VPC | VMware Avi Load Balancer | 1600+ bytes (for NSX overlay traffic) |

Things to remember:

- Choosing VDS networking does **not** mean a standard 1500-byte MTU is enough.
- FLB needs at least 1600 bytes on its own, with or without NSX.
- Avi with VDS networking works fine with a standard 1500-byte MTU.
- NSX VPC designs always need a larger MTU because NSX wraps traffic in extra headers (Geneve), whatever load balancer you use.
- Check that the MTU is the same along the whole path (VDS, host uplinks, physical switches) **before** you turn on the Supervisor.

---

## 5. Supervisor Networking Models: Advantages, Limitations, and Requirements

A side-by-side look at the three designs.

| Item | NSX VPC Distributed | NSX VPC Centralized | VDS Networking |
|------|---------------------|---------------------|----------------|
| **Profile** | Simple – recommended | Advanced – enterprise | Traditional – no NSX |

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
| Scale | High | High | Best for smaller setups |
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
| VCF Automation | No major limits | No major limits | **Cannot manage Supervisor namespaces** |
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
| NSX Edge Cluster | Not needed | Needed | Not needed |
| Tier-0 / Tier-0 VRF | Not needed | Needed | Not needed |
| VNA Cluster | Needed for Supervisor | Not needed | Not needed |
| Transit Gateway | Distributed | Centralized | Not used |
| External connection | Distributed VLAN connection | Centralized connection | Physical VLANs |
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
| How hard to deploy | Medium | High | **Low** |
| How much infrastructure | Medium | High | **Low** |
| Network flexibility | High | Very high | Limited |
| Workload isolation | VPC isolation | VPC isolation | VLAN isolation |
| VCF integration | High | High | Limited |
| Best for | Standard VCF and VKS setups | Complex enterprise networks | VVF, labs and smaller setups |
| Choose it when | You have a Layer 2 network | You need advanced routing or VPN | **You do not need NSX** |

---

## 6. VDS Networking and Foundation Load Balancer: Architectural Design Considerations

In this design, the Supervisor uses **VDS port groups** and **physical VLANs** for its management, workload, and external networks.

You do **not** need NSX Manager, NSX Edge nodes, VNAs, Transit Gateways, or NSX overlay networking. Your existing virtual and physical network handles connections, routing, network separation, and security.

The **Foundation Load Balancer** handles load balancing for the Supervisor, for VKS clusters, and for supported application services.

### 6.1. Foundation Load Balancer (FLB) Dependency

You no longer need NSX, but you **do** need a load balancer. FLB fills that role.

FLB provides Layer 4 load balancing using small virtual appliances. vCenter **deploys and manages them for you** when you turn on the Supervisor.

FLB can be set up in these ways:

- **One appliance**, or
- **Two appliances in Active/Standby** (high availability)
- **One-Arm** network layout, or
- **Two-Arm** network layout (see [7.4](#74-foundation-load-balancer---network-topology-comparison))

When you plan FLB, think about: where the appliances run, what size they are, how much traffic they can handle, how they stay available, how they connect to the network, how you upgrade them, and how they recover from failure.

For production, use **Active/Standby**. That way one failed appliance does not take your services down.

Treat FLB as **critical shared infrastructure**. Give it enough capacity for Supervisor services, VKS cluster API endpoints, application VIPs, and future growth.

### 6.2. Physical Network Topology and MTU Requirements

Every ESX host in the Supervisor cluster must be able to reach the management, workload, and load balancer VLANs at Layer 2.

Depending on the FLB layout you choose, you may need these networks:

- Supervisor Management Network
- Supervisor and VKS Workload Network
- FLB Management Network
- FLB Virtual Server Network
- FLB Transit Network

Some of these can share a VLAN, if your chosen layout and network design allow it.

- If your cluster spans several racks, the VLANs must reach every rack. Otherwise VMs cannot move between hosts or recover after a failure.
- If the Supervisor spans several clusters, those clusters must share the same VDS.

You do **not** need NSX TEPs, Geneve, or BGP. But FLB still needs an MTU of **at least 1600 bytes**:

- Set the VDS MTU to 1600 or more.
- Make sure the physical network carries those packets without splitting or dropping them.

When you design the physical network, check: VLAN availability, redundancy, routing, MTU consistency, IP address capacity, and VM mobility.

### 6.3. Traffic Forwarding, Load Balancing, and Network Services

The VDS and the physical network carry all workload traffic:

- The **VDS** moves traffic within a VLAN (Layer 2).
- Your **physical routers** move traffic between VLANs and out of the environment (Layer 3).

FLB load-balances traffic for:

- Supervisor Kubernetes API endpoints
- Supported Supervisor services
- VKS Kubernetes API endpoints
- Kubernetes services of type `LoadBalancer`
- Supported VM load balancing services

FLB supports One-Arm and Two-Arm layouts, so you can choose the one that fits your network separation and policies.

**What you do not get** compared with NSX VPC:

- Self-service VPC subnets
- VPC distributed routing
- Built-in outbound NAT (SNAT)
- Built-in inbound NAT (DNAT)
- VPC VPN
- NSX distributed firewall

If you need any of these, they must come from **outside**: physical or virtual firewalls, routers, or other network services.

You must also build security into the physical and virtual network design. That means VLAN separation, firewall rules, access lists, and limits on who can reach the workload networks.

**Trade-off:** dropping NSX makes the Supervisor network simpler, but you rely more on your external network for routing, security, separation, and advanced services.

### 6.4. IP Address Management and Planning

Plan your IP addresses carefully.

With NSX VPC, VKS nodes get private addresses from VPC subnets. With **VDS networking, VKS nodes take real addresses from your workload VLANs**, so they use up space on your physical network.

Plan the address ranges, subnet sizes, routing, and overlap rules for all of these:

- Supervisor Management Network
- Supervisor Management IP range
- Supervisor Workload Network
- FLB Management IP addresses
- FLB Virtual Server Network
- FLB Transit Network
- FLB VIP pool
- Supervisor Kubernetes API VIP
- VKS control plane node IPs
- VKS worker node IPs
- VKS Kubernetes API VIPs
- Kubernetes `LoadBalancer` service VIPs
- Supervisor Kubernetes Services CIDR
- VKS Pod and Services CIDRs

The workload network needs enough addresses for:

- the first Supervisor deployment
- new VKS clusters
- adding more workloads and scaling clusters
- upgrades and other lifecycle tasks

Keep **extra addresses free** for rolling upgrades, temporary replacement nodes, and future VKS clusters.

Size the **FLB VIP pool** for the number of Supervisor services, VKS cluster API endpoints, and application `LoadBalancer` services you expect.

All ranges must sit inside their subnets, be reachable, and must not overlap.

This becomes more important as you add more VKS clusters, namespaces, VMs, and apps, because every one of them takes addresses from the physical network.

### 6.5. High Availability, Scalability, and Workload Mobility

This design is only as reliable as the vSphere hosts, the VDS, the FLB appliances, and the physical network underneath.

FLB availability matters most, because the Supervisor API, VKS APIs, and application services all depend on it. For production, use the **Active/Standby** FLB option.

Plan for:

- FLB appliance redundancy
- Where the FLB appliances run
- ESX host availability
- vSphere HA and DRS settings
- Redundant physical uplinks
- Redundant physical switches
- Workload VLAN availability
- A shared VDS across all clusters in use
- Upstream gateway availability
- FLB processing capacity
- Enough workload and VIP addresses
- Failure domains

With NSX VPC, some traffic handling is spread across all ESX hosts. With FLB, **all load-balanced traffic passes through the FLB appliances**. Size them for your expected traffic, number of connections, number of virtual services, and growth.

**Test failures, not just normal running.** Check what happens when:

- a VM moves to another host (vMotion)
- a physical uplink fails
- a physical switch fails
- an ESX host fails
- an FLB appliance fails
- the upstream gateway fails
- the network recovers

Pay special attention to FLB failover, whether VIPs stay up, how fast the physical network settles, MAC address learning, ARP/RARP updates, backend connectivity, and how quickly traffic returns after a failure or move.

Include FLB upgrades in your normal vCenter and Supervisor upgrade process. The vSphere cluster must also meet the vSphere Lifecycle Manager requirements.

A connection test while everything is healthy is **not enough** to prove the design is resilient.

### 6.6. Design Considerations Summary

| Area | What you need to do |
|------|---------------------|
| Networking design | Use VDS VLAN networking, with no NSX. |
| Foundation Load Balancer | Plan where it runs, its size, capacity, availability and upgrades. |
| Load balancer layout | Choose One-Arm or Two-Arm to fit your network design. |
| Physical network layout | Give every ESX host the same Layer 2 VLAN access. |
| Physical network MTU | Check the MTU end to end against FLB needs. |
| VDS MTU | Set the VDS MTU to at least 1600 bytes. |
| Management network | Give the Supervisor and FLB appliances a reliable management network. |
| Workload network | Provide enough VLANs and routable IP addresses for workloads. |
| Traffic flow | Layer 2 through the VDS, routing through your external network. |
| External routing | Use upstream gateways for routing between VLANs and to the outside. |
| Load balancing | Give FLB enough capacity for Supervisor, VKS and app services. |
| IP address management | Keep a clear, checked IP plan that can grow. |
| Workload IP capacity | Keep enough IPs for VKS nodes, scaling and upgrades. |
| VIP capacity | Keep enough IPs for Kubernetes APIs and app services. |
| Network security | Use VLAN separation, firewall rules and external security controls. |
| Network services | Provide routing, NAT, VPN and other services from outside where needed. |
| Scale | Watch VLAN, subnet, IP and FLB capacity limits. |
| High availability | Build in redundancy for compute, network and FLB. |
| Multi-cluster | Share the VDS and VLANs across all clusters in use. |
| VM mobility | Test vMotion, MAC learning, ARP/RARP and network recovery. |
| Failure and recovery | Test FLB failover, infrastructure failures and recovery. |
| Lifecycle | Include vCenter, Supervisor, VDS and FLB upgrades in normal operations. |
| Compatibility | Check vSphere Lifecycle Manager and other prerequisites. |
| VCF Automation | Remember it cannot manage Supervisor namespaces in this design. |

---

## 7. Supervisor and Foundation Load Balancer Network Requirements

This chapter lists the network items you need before deploying a Supervisor with VDS networking and FLB in VCF 9.1.1.

### 7.1. Management Network Requirements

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

### 7.2. Workload Network Requirements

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

### 7.3. Foundation Load Balancer Network Requirements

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
| Management IP range | 1 or 2 IPs | One IP per appliance. Keep two IPs in a row for high availability. They must be inside the management subnet. (See [Chapter 11](#11-supervisor-deployment---troubleshooting): in practice the wizard needs a **wider** range.) |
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

### 7.4. Foundation Load Balancer - Network Topology Comparison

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

### 7.5. Foundation Load Balancer - Two-Arm Configuration

In Two-Arm mode, each FLB appliance has **three network interfaces**: one each for management, front-end (Virtual Server) and back-end (Transit) traffic.

| Traffic type | What it is |
|--------------|------------|
| Management | Setup, monitoring and upgrades between vCenter Server, the Supervisor and FLB. |
| Virtual Server | Client traffic arriving at the VIPs on the Virtual Server network. |
| Transit | Traffic FLB sends on to the backend workload servers through the Transit network. |

This lab uses the **Two-Arm** layout.

---

## 8. Supervisor Deployment Prerequisites and Validation

These are the checks we ran and the values we found in the lab before deploying.

| Requirement | Result / value |
|-------------|----------------|
| vCenter login | Endpoint: `https://192.168.200.40`<br>User: `administrator@vsphere.local` |
| Supervisor support | Supervisor supported: True<br>`namespaces_supported`: True<br>`namespaces_licensed`: True |
| vSphere HA and DRS | Cluster: `platformlab-cl01`<br>HA: On<br>DRS: On (Fully Automated) |
| vCenter Server address | `192.168.200.40` |
| vSphere Distributed Switch | Switch: `platformlab-cl01-vds01`<br>MTU: at least 1600 bytes (for FLB)<br>All ESX hosts in use are connected to it.<br>Check physical uplinks and VLANs. |
| Management port group | Name: `vlan195-vks-management`<br>Switch: `platformlab-cl01-vds01`<br>Port binding: Static<br>Port allocation: Elastic<br>VLAN type: VLAN<br>VLAN ID: 195<br>Used for: Supervisor and FLB management |
| Workload port group | Name: `vlan196-vks-workload`<br>Switch: `platformlab-cl01-vds01`<br>Port binding: Static<br>Port allocation: Elastic<br>VLAN type: VLAN<br>VLAN ID: 196<br>Used for: Supervisor workloads and VKS cluster nodes |
| Virtual Server port group | Name: `vlan197-vks-virtualserver`<br>Switch: `platformlab-cl01-vds01`<br>Port binding: Static<br>Port allocation: Elastic<br>VLAN type: VLAN<br>VLAN ID: 197<br>Used for: FLB virtual servers and VIPs |
| Physical VLANs | Management: 195<br>Workload: 196<br>Virtual Server: 197<br>Check the VLANs reach every ESX host.<br>Check the physical switch trunk settings. |
| Routing and reachability | Check the management, workload and Virtual Server networks can be reached.<br>Check each network's default gateway is up.<br>Check routing between VLANs and firewall rules.<br>Check outside clients can reach the VIPs. |

---

## 9. Configure VDS VLAN Connectivity in the vSphere Client

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | Physical network | Set up the management, workload and Virtual Server VLANs, with their subnets, DHCP ranges and connections. |
| 2 | vSphere Distributed Switch | Check the existing VDS: hosts, physical uplinks and MTU. |
| 3 | Distributed port groups | Create one VLAN port group each for management, workload and FLB Virtual Server. |
| 4 | Check connectivity | Check VLANs, IP addresses, DHCP, routing, MTU, and that you are ready to deploy. |

### 9.1. Configure the Physical Network Fabric

Set up these VLANs, subnets and DHCP ranges on the physical network:

| VLAN ID | Subnet | DHCP range | Used for |
|---------|--------|------------|----------|
| 195 | `192.168.195.0/24` | `192.168.195.200` – `192.168.195.249` | Supervisor and FLB management |
| 196 | `192.168.196.0/24` | `192.168.196.200` – `192.168.196.249` | Supervisor workloads and FLB transit |
| 197 | `192.168.197.0/24` | `192.168.197.200` – `192.168.197.249` | FLB Virtual Server |

> The static ranges used later (`.11`–`.199`) sit **below** the DHCP ranges (`.200`–`.249`), so they do not clash.

### 9.2. Verify the vSphere Distributed Switch Configuration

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

### 9.3. Configure the Distributed Port Groups

Create the three VLAN port groups the Supervisor and FLB need.

**Where to click in the vSphere Client:**

```
Inventory → Networking
Networking → platformlab-cl01-vds01 → New Distributed Port Group
```

#### 9.3.1. Configure the Management Distributed Port Group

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

#### 9.3.2. Configure the Workload Distributed Port Group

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

#### 9.3.3. Configure the Virtual Server Distributed Port Group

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

### 9.4. Network Connectivity - Configuration Summary

What each port group is used for:

| Port group | VLAN | Subnet | Used for |
|------------|------|--------|----------|
| `vlan195-vks-management` | 195 | `192.168.195.0/24` | Supervisor management<br>FLB management |
| `vlan196-vks-workload` | 196 | `192.168.196.0/24` | Supervisor primary workload network<br>VKS workload network<br>FLB transit network |
| `vlan197-vks-virtualserver` | 197 | `192.168.197.0/24` | FLB Virtual Server network<br>Supervisor and VKS API VIPs<br>Kubernetes `LoadBalancer` VIPs |

### 9.5. Post-Configuration Infrastructure Validation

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

## 10. Enable the Supervisor in the vSphere Client

**Overview of the steps:**

| Step | Part | What to do |
|------|------|-----------|
| 1 | Create a vSphere Zone | Create a zone and link it to the datacenter and cluster. |
| 2 | Configure the Supervisor | Set the location, storage, management network, workload network and advanced settings. |
| 3 | Export the configuration | Save the settings for records, consistency and future use. |
| 4 | Review and activate | Check all settings, then start the deployment. |

### 10.1. Create a vSphere Zone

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

### 10.2. Configure the Supervisor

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

#### 10.2.1. vCenter Server and Network

Pick the vCenter Server and the networking type.

| Setting | Value |
|---------|-------|
| vCenter Server | `mgmt-vcsa.platformlab.vcf` |
| Networking | vSphere Distributed Switch (VDS) |

#### 10.2.2. Supervisor Location

Name the Supervisor and pick the zone you created in [10.1](#101-create-a-vsphere-zone).

| Setting | Value |
|---------|-------|
| Deployment type | vSphere Zone deployment |
| Supervisor name | `lab-supervisor` |
| Datacenter | `platformlab-dc01` |
| vSphere Zone | `lab-zone-01` |
| Cluster | `platformlab-cl01` |

#### 10.2.3. Storage

Pick the storage policies for the control plane VMs, ephemeral (temporary) disks and the container image cache.

| Setting | Value |
|---------|-------|
| Control plane storage policy | vSAN Default Storage Policy |
| Ephemeral disks storage policy | vSAN Default Storage Policy |
| Image cache storage policy | vSAN Default Storage Policy |

#### 10.2.4. Management Network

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

#### 10.2.5. Workload Network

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

#### 10.2.6. Foundation Load Balancer Configuration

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

##### 10.2.6.1. Configure the Foundation Load Balancer Management Network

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

> A range of only two addresses gives an error. See [Chapter 11](#11-supervisor-deployment---troubleshooting).

##### 10.2.6.2. Configure the Foundation Load Balancer Virtual Server Network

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

##### 10.2.6.3. Configure the Foundation Load Balancer Transit Network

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

##### 10.2.6.4. Foundation Load Balancer - Network Configuration Summary

| Network | Port group | IP range |
|---------|------------|----------|
| Supervisor management | `vlan195-vks-management` | `192.168.195.11` – `192.168.195.19` |
| FLB management | `vlan195-vks-management` | `192.168.195.20` – `192.168.195.199` |
| Primary workload | `vlan196-vks-workload` | `192.168.196.11` – `192.168.196.199` |
| FLB transit | `vlan196-vks-workload` | Shared with primary workload |
| FLB Virtual Server interfaces | `vlan197-vks-virtualserver` | `192.168.197.20` – `192.168.197.29` |
| FLB VIP pool | `vlan197-vks-virtualserver` | `192.168.197.30` – `192.168.197.199` |

This Two-Arm setup uses **three port groups and three VLANs** to keep management, front-end and back-end traffic apart.

#### 10.2.7. Advanced Settings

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

### 10.3. Export Deployment Configuration

Turn on **Export Configuration** in the wizard and keep the file once it is ready.

The exported file is useful for documentation, keeping deployments the same, automation, troubleshooting, and building future Supervisors. This lab's export is in [`wcp-config-lab-supervisor-vds-networking/`](./wcp-config-lab-supervisor-vds-networking/).

### 10.4. Review and Activate the Supervisor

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

### 10.5. Deployment Screen Captures and Visual Configuration Reference

Screenshots of each wizard page, in order:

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

## 11. Supervisor Deployment - Troubleshooting

### 11.1. Foundation Load Balancer Management Network - IP Address Range Error

**Problem:** On the FLB management network page, we entered a range of only two IP addresses, one for each FLB appliance. The wizard showed an error.

**Cause:** Two appliances need two management IPs, but the wizard does not accept a range that holds **only** two addresses.

**Fix:** Make the range bigger.

| Item | Value |
|------|-------|
| Wizard page | Load Balancer – Management Network |
| Field | IP Address Range(s) |
| Range that failed | `192.168.195.20` – `192.168.195.21` |
| Range that worked | `192.168.195.20` – `192.168.195.199` |
| Fix | Widen the management IP range. |

---

## 12. VDS Network Connectivity - Lifecycle Automation

These scripts create and remove the three VLAN port groups the Supervisor and FLB need on VCF 9.1.1. They live in [`31-configure-vds-connectivity/`](./31-configure-vds-connectivity/).

There are two scripts:

- **Script 01 – create and check.** Creates the management, workload and Virtual Server port groups on the VDS, or reuses them if they already exist. It sets the VLAN IDs, static port binding, starting port count and elastic port growth. It spots clashing settings and checks the final result.
- **Script 02 – remove and check.** Checks the existing port groups and makes sure no VMs are connected to them. It then deletes the port groups and confirms they are gone. The VDS itself is **kept**.

Together they give you a repeatable, controlled way to build, check and tear down the network for automated Supervisor deployments.

| Script | What it does |
|--------|--------------|
| [`01-create-distributed-port-groups.sh`](./31-configure-vds-connectivity/01-create-distributed-port-groups.sh) | Creates the management (VLAN 195), workload (VLAN 196) and Virtual Server (VLAN 197) port groups on `platformlab-cl01-vds01`. Sets static binding, 8 starting ports and elastic allocation. Spots clashing settings and checks the final result. |
| [`02-delete-distributed-port-groups.sh`](./31-configure-vds-connectivity/02-delete-distributed-port-groups.sh) | Checks the three port groups and makes sure no VMs are attached before deleting. Watches the delete tasks, confirms removal, and keeps the VDS. |

---

## 13. Supervisor Enablement with VDS Networking and Foundation Load Balancer - Lifecycle Automation

These scripts manage the whole life of a Supervisor with VDS networking and FLB on VCF 9.1.1. They live in [`32-supervisor-vds-networking-enablement/`](./32-supervisor-vds-networking-enablement/).

They fall into three groups:

- **Zone scripts (11–12):** create and delete the vSphere Zone.
- **Deploy and check scripts (13–15):** turn on the Supervisor and FLB, then check the result.
- **Remove script (21):** turn the Supervisor off.

**Deploying.** You can deploy in two ways:

- onto a vSphere Zone you created earlier, or
- straight onto a vSphere cluster.

The scripts use preset values for placement, storage policies, management and workload networks, FLB settings, layout, IP ranges and control plane size.

**Checking.** The check script compares the saved deployment output with what vCenter shows now. It confirms placement, settings, FLB configuration, status and readiness.

**Removing.** The remove script deletes the Supervisor, including its control plane, namespaces and workloads. It **keeps** the vSphere Zone and its link to the cluster. Once the Supervisor is gone, you can delete the zone separately after checking nothing else depends on it.

These scripts build on the VDS port groups created in [Chapter 12](#12-vds-network-connectivity---lifecycle-automation).

| Script | What it does |
|--------|--------------|
| [`11-create-supervisor-zone.sh`](./32-supervisor-vds-networking-enablement/11-create-supervisor-zone.sh) | Creates `lab-zone-01` (or reuses it), links it to `platformlab-cl01`, and checks the link. |
| [`12-delete-supervisor-zone.sh`](./32-supervisor-vds-networking-enablement/12-delete-supervisor-zone.sh) | After the Supervisor is removed: unlinks the cluster, deletes the empty zone, and confirms it is gone. |
| [`13-enable-supervisor-on-zones.sh`](./32-supervisor-vds-networking-enablement/13-enable-supervisor-on-zones.sh) | Turns on a Supervisor with VDS networking and FLB in an existing zone. The deployment runs in the background. |
| [`14-enable-supervisor-on-cluster.sh`](./32-supervisor-vds-networking-enablement/14-enable-supervisor-on-cluster.sh) | Turns on a Supervisor with VDS networking and FLB straight on the cluster. vCenter creates a zone if needed. The deployment runs in the background. |
| [`15-verify-supervisor-enablement.sh`](./32-supervisor-vds-networking-enablement/15-verify-supervisor-enablement.sh) | Uses the saved output from script 13 or 14 to check the Supervisor settings, placement and FLB against what vCenter shows now. |
| [`21-disable-supervisor.sh`](./32-supervisor-vds-networking-enablement/21-disable-supervisor.sh) | Starts removing the Supervisor, its control plane, namespaces and workloads, in the background. Keeps the zone and its cluster link. |

---

## 14. Supervisor and Foundation Load Balancer Reporting Scripts

These scripts write as-built reports of what is deployed. They live in [`33-supervisor-vds-networking-documentation/`](./33-supervisor-vds-networking-documentation/).

| Script | What it reports |
|--------|-----------------|
| [`03-document-supervisor-configuration.sh`](./33-supervisor-vds-networking-documentation/03-document-supervisor-configuration.sh) | Supervisors, control plane and network settings, vSphere Zones, backing clusters, installed services, storage access and namespaces. Also includes namespace NSX VPC network details where they exist. |
| [`04-document-foundation-load-balancer-configuration.sh`](./33-supervisor-vds-networking-documentation/04-document-foundation-load-balancer-configuration.sh) | FLB settings, placement, networks, nodes and runtime details. Also covers Supervisor `LoadBalancer` services, backend endpoints, distributed switches and port groups. |

---

## 15. VDS Network Connectivity and Supervisor Enablement - Terraform Automation

These three Terraform projects do the same work as the scripts, but as **Infrastructure as Code**. You describe what you want in files, and Terraform builds it and keeps track of it.

The network setup is kept separate from the Supervisor deployment, so each project has its own state and can be managed on its own.

- **`terraform-vds-connectivity`** creates the management, workload and Virtual Server VLAN port groups on an existing VDS. It sets the VLAN IDs, static binding and elastic allocation.
- **`terraform-supervisor-vds-networking-cluster`** turns on the Supervisor with FLB straight on a cluster. It uses the port groups above and your chosen storage policy. Terraform manages the Supervisor. vCenter creates the zone behind the scenes.
- **`terraform-supervisor-vds-networking-zones`** creates a vSphere Zone, links the cluster to it, and turns on the Supervisor with FLB inside that zone. Terraform manages **both** the zone and the Supervisor, so you control exactly where things run.

Both Supervisor projects include the management and workload networks, FLB layout, IP ranges, storage policy and control plane size.

Together they give you a modular, repeatable setup with separate responsibilities, separate Terraform state, version-controlled settings, consistent results, clear dependencies and controlled teardown.

| Terraform project | What it does |
|-------------------|--------------|
| [`terraform-vds-connectivity`](./terraform-vds-connectivity/) | Creates the management, workload and Virtual Server VLAN port groups on an existing VDS, with static binding and elastic allocation. |
| [`terraform-supervisor-vds-networking-cluster`](./terraform-supervisor-vds-networking-cluster/) | Turns on a Supervisor with VDS networking and FLB straight on a cluster, using existing port groups and the chosen storage policy. |
| [`terraform-supervisor-vds-networking-zones`](./terraform-supervisor-vds-networking-zones/) | Creates a vSphere Zone, links the cluster to it, and turns on a Supervisor with VDS networking and FLB in that zone. |

---

## 16. Supervisor Deployment Screenshot Index

### 16.1. Supervisor Enablement with VDS Networking and Foundation Load Balancer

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

## 17. As-Built Configuration Reports

| Report | What it found |
|--------|---------------|
| **03 – Supervisor Configuration**<br>[`03-supervisor-configuration-report-2026-11-29-08-43-14.txt`](./33-supervisor-vds-networking-documentation/output-2026-11-29/03-supervisor-configuration-report-2026-11-29-08-43-14.txt) | Supervisor status, control plane size and networks, zone placement, services and namespaces.<br>`lab-supervisor` was **RUNNING**, with Kubernetes **READY** at `192.168.197.30`.<br>Three MEDIUM control plane VMs were running in zone `domain-c9` on `platformlab-cl01`. |
| **04 – Foundation Load Balancer Configuration**<br>[`04-foundation-load-balancer-configuration-report-2026-11-29-08-43-22.txt`](./33-supervisor-vds-networking-documentation/output-2026-11-29/04-foundation-load-balancer-configuration-report-2026-11-29-08-43-22.txt) | Load balancer placement, node interfaces, health, virtual services, backend endpoints, switches and port groups.<br>`flb-lab-supervisor` had two MEDIUM nodes, both **GREEN**, one **ACTIVE** and one **STANDBY**.<br>Two virtual services were found, on VLANs 195, 196 and 197. |

The Supervisor API got the **first address in the VIP pool** (`192.168.197.30`), which shows FLB handed out VIPs as planned.

---

## 18. References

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
