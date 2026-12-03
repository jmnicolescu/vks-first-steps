<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-12-03"
description: First Steps to the VKS Journey on VCF 9.1.1, from enabling a vSphere Supervisor with Distributed NSX VPC, Centralized NSX VPC or VDS networking to users, client tools, contexts, vSphere Namespaces, VKS clusters, the first application deployments, VKS upgrades and the Contour, Istio, Prometheus, Grafana and Headlamp add-ons.
keywords: VKS, VMware Cloud Foundation, VCF 9.1.1, vSphere Supervisor, NSX VPC, Distributed Transit Gateway, Centralized Transit Gateway, VNA, NSX Edge, Tier-0, VDS, Foundation Load Balancer, vCenter SSO, VCF CLI, kubectl, kubeconfig, vSphere Namespace, VKS cluster, Cluster API, LoadBalancer Service, MongoDB, VKr, Supervisor Service, upgrade, VKS Add-ons, cert-manager, Contour, Istio, Gateway API, Prometheus, Grafana, Headlamp, Terraform, automation
lang: en
-->

# First Steps to the VKS Journey — From Deployment to Real-World Solutions

A hands-on technical journey exploring **VMware vSphere Kubernetes Service (VKS)** on VMware Cloud Foundation (VCF) 9.1.1 through deployments, configurations, integrations, automation, troubleshooting, demonstrations, Proofs of Concept (POCs) and Proofs of Value (POVs).

This is the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. The journey starts with the **vSphere Supervisor**, enabled with one of three networking models (**Distributed NSX VPC**, **Centralized NSX VPC** or **VDS networking with the Foundation Load Balancer**). It continues with the **users and roles**, the **client tools** and the **Supervisor and VKS cluster contexts** you need before you deploy or manage anything on the Supervisor or in a VKS cluster. It then creates DEV and QA **vSphere Namespaces** and **VKS clusters**, and validates them with a stateless web app and a stateful MongoDB app behind **LoadBalancer Services**. It then **upgrades** a workload cluster to a newer VKr and the VKS Supervisor Service to a newer version. It ends by installing **VKS add-ons**: a **Gateway API** ingress controller (**Contour** or **Istio**) that publishes the applications over HTTPS, **Prometheus** and **Grafana** for monitoring, and **Headlamp** as a Kubernetes web UI.

Each numbered directory is one self-contained project with its own guide, scripts and, where it applies, Terraform configurations, a planning workbook and screenshots.

## Project Overview

**Deployment objective:** Take a VCF 9.1.1 environment from a vSphere cluster with no Supervisor to DEV and QA VKS clusters that people can sign in to, run applications on, upgrade, monitor and reach over HTTPS. Every step ends with a success criterion and the evidence that proves it.

**Project scope:** Three ways to reach the same configuration (the vSphere Client and VCF CLI, scripts or Terraform), backed by a success criteria workbook, three planning workbooks, step-by-step procedures, validation checks and as-built reports.

| What | Where |
|------|-------|
| **Success criteria workbook** – tracks the 42 journey activities, a 25-step POC and a 23-step POV, with criteria, evidence and status | [`vks-journey-success-criteria-workbook.xlsx`](https://raw.githubusercontent.com/jmnicolescu/vks-first-steps/refs/heads/main/vks-journey-success-criteria-workbook.xlsx) |
| **Planning workbooks** – one intake form per Supervisor networking model | [Download the intake forms and workbooks](#download-the-intake-forms-and-workbooks) |
| **Workflow diagram** – the end-to-end order of the projects | [`vks-end-to-end-workflow.png`](./vks-end-to-end-workflow.png) |
| **Supervisor projects** – enable the Supervisor with one networking model | [`10-…`](./10-enable-supervisor-with-distributed-nsx-vpc/) · [`20-…`](./20-enable-supervisor-with-centralized-nsx-vpc/) · [`30-…`](./30-enable-supervisor-with-vds-networking/) |
| **Platform projects** – users, tools, contexts, namespaces, clusters, sample apps and upgrades | [`40-…`](./40-create-vcenter-users/) to [`47-…`](./47-upgrade-vks/) |
| **Add-on projects** – HTTPS ingress, monitoring and a web UI | [`49-…`](./49-install-vks-addon-contour/) · [`50-…`](./50-install-vks-addon-istio/) · [`51-…`](./51-install-vks-addon-prometheus/) · [`52-…`](./52-install-vks-addon-headlamp/) |

This page explains the journey, the success criteria and how to run a POC or POV. Each project guide covers its own steps.

## Contents

- [Project Overview](#project-overview)
- [The journey](#the-journey)
- [Why this repository](#why-this-repository)
- [Purpose and objectives](#purpose-and-objectives)
- [Using this series for a POC or POV](#using-this-series-for-a-poc-or-pov)
- [Reference environment](#reference-environment)
- [Choosing a networking model](#choosing-a-networking-model)
- [Download the intake forms and workbooks](#download-the-intake-forms-and-workbooks)
- [VKS add-ons](#vks-add-ons)
- [Projects](#projects)

## The journey

Work through the projects in this order:

| Step | What you do | Project |
|------|-------------|---------|
| 1 | Enable the Supervisor with **one** networking model | [10](10-enable-supervisor-with-distributed-nsx-vpc/), [20](20-enable-supervisor-with-centralized-nsx-vpc/) or [30](30-enable-supervisor-with-vds-networking/) |
| 2 | Create the vCenter SSO users and groups, and assign Supervisor and namespace roles | [40](40-create-vcenter-users/) |
| 3 | Install the VCF CLI, kubectl and the VCF CLI plugins on your workstation | [41](41-install-vcf-cli-kubectl/) |
| 4 | Create and verify Supervisor and VKS cluster contexts | [42](42-create-vks-context/) |
| 5 | Create the DEV and QA vSphere Namespaces | [43](43-create-vsphere-namespace/) |
| 6 | Create the DEV and QA VKS clusters | [44](44-create-vks-cluster/) |
| 7 | Deploy a stateless web app behind a LoadBalancer Service | [45](45-deploy-assembly-webapp-lb/) |
| 8 | Deploy a stateful MongoDB and Mongo Express app with persistent storage | [46](46-deploy-mongo-espress-lb/) |
| 9 | Upgrade the workload cluster VKr and the VKS Supervisor Service | [47](47-upgrade-vks/) |
| 10 | Publish the applications over HTTPS through Gateway API with **one** ingress add-on: Contour or Istio | [49](49-install-vks-addon-contour/) or [50](50-install-vks-addon-istio/) |
| 11 | Add monitoring with the Prometheus add-on and Grafana dashboards | [51](51-install-vks-addon-prometheus/) |
| 12 | Add a Kubernetes web UI with the Headlamp add-on | [52](52-install-vks-addon-headlamp/) |

> **Note:** Projects 10, 20 and 30 are alternatives, not a sequence. Pick one networking model with the [selection table](#choosing-a-networking-model) before you start. Switching models later means disabling the Supervisor and rebuilding its networking.
>
> Projects 49 to 52 need only the VKS clusters from project 44, and each installs every add-on it needs. Projects 49 and 50 are alternatives for application ingress; projects 51 and 52 publish their UIs through Istio. See [VKS add-ons](#vks-add-ons).

![VKS workflow showing one Supervisor networking choice (project 10, 20 or 30), projects 40 through 47 in order, then the VKS add-ons: Contour (49) or Istio (50), Prometheus and Grafana (51) and Headlamp (52).](./vks-end-to-end-workflow.png)

## Why this repository

### What problem are we solving

Getting from a VCF 9.1.1 environment to VKS clusters that run real workloads takes many steps, owned by different teams. Most first deployments stall in one of these places:

- **The networking decision comes first and is hard to undo.** Nothing in VKS works until the Supervisor does, and the Supervisor needs one of three networking models: Distributed NSX VPC, Centralized NSX VPC or VDS networking. Each needs different infrastructure (a VNA Cluster, an NSX Edge Cluster with a Tier-0, or plain VLANs) and a different load balancer. Switching models later means disabling the Supervisor and rebuilding its networking.
- **The inputs come from many teams.** Enablement needs management IPs, VLANs, IP blocks, CIDRs, gateways, DNS, NTP and MTU, plus Edge, Tier-0 and BGP settings for Centralized NSX VPC. These values are rarely in one place, and a single wrong one can block enablement.
- **Errors show up late and are hard to read.** A missing route, an MTU mismatch or an overlapping CIDR usually appears only after a long enablement task fails, and the error message rarely names the cause.
- **A running Supervisor is not yet a usable platform.** Users still need SSO accounts and the right roles, workstations need the VCF CLI and kubectl, and every task needs a working context. Until these are in place, nobody can create a namespace or a cluster.
- **Environments drift apart.** DEV and QA namespaces and clusters built by hand end up with different permissions, storage policies, quotas, VM classes or node sizes, and rebuilding them for a demo, a POC or a second site adds more differences.
- **A Running cluster doesn't prove much.** Scheduling, image pulls, persistent storage and external load balancing are only tested when a real application is deployed and reached from outside the cluster.
- **Upgrades have a strict order.** The workload cluster VKr, the VKS Supervisor Service and the Supervisor must stay within supported version combinations. Picking the wrong target or the wrong order can leave a cluster on an unsupported release.
- **Applications need more than a LoadBalancer IP.** Publishing every app on its own IP over plain HTTP does not scale, and clusters still lack HTTPS ingress, metrics and a UI that operators can use.
- **The final configuration goes unrecorded.** Teams end up with a working environment but no as-built record of how its networking, Supervisor, namespaces and clusters are configured.

### Why we are doing this

- **To make the networking choice an informed one.** The three models are documented side by side with their requirements, components, load balancers and trade-offs, so the choice is made before any configuration starts.
- **To agree on every value before building.** A planning workbook for each networking model collects all inputs up front and gives the network and platform teams one shared document to review and sign off.
- **To catch problems early.** Verification scripts check the transit gateway, VNA Cluster, Edge, Tier-0 or port groups before the Supervisor is enabled, and each later project ends with checks that confirm the result before the next one starts.
- **To make every build repeatable.** Each project gives manual steps and scripts, and the Supervisor, user, namespace, cluster and application projects also give Terraform. Matching cleanup lets you build, remove and rebuild with the same result, and DEV and QA are built from the same definitions.
- **To keep clusters current safely.** The upgrade project checks versions and compatibility first, follows the VKS Upgrade Planner order and verifies each step.
- **To finish with an operable platform.** The add-on projects install VKS-managed ingress, monitoring and a web UI the supported way, with matching values files and removal scripts.
- **To work from a tested base.** Every step was run end to end in a VCF 9.1.1 lab, and the screenshots and script output are kept next to the guides.

### What success looks like

Each criterion below summarizes one or more rows of the **Activities & Success Criteria** sheet in the [VKS journey success criteria workbook](https://raw.githubusercontent.com/jmnicolescu/vks-first-steps/refs/heads/main/vks-journey-success-criteria-workbook.xlsx). The workbook also lists the evidence to capture for each row.

**Supervisor (projects 10, 20 or 30)**

- The network and platform teams review the planning workbook and agree on the model, the transit gateway choice and the reasons for it.
- The selected network path is healthy: the VNA Cluster is in sync (10), the Edge nodes are ready and Tier-0 has its planned routes and BGP neighbors (20), or the port groups, uplink VLANs and MTU match the plan (30).
- The Supervisor reports **Running** on the selected cluster or zones, and its API answers at the planned DNS name. On VDS, both Foundation Load Balancer nodes are healthy, one active and one on standby.
- If a repeat build is in the plan, removing and re-enabling the Supervisor with the same settings returns it to **Running**.
- As-built reports record the final NSX, VPC, Supervisor and load balancer configuration.

**Access and tools (projects 40 to 42)**

- All five SSO accounts exist. **LabUsers** holds the four regular users and **LabAdministrators** the lab administrator, with propagated Administrator and Supervisor Administrator permissions.
- A regular user can list pods but cannot delete pods, read secrets, or create or delete workload clusters, shown with `kubectl auth can-i`.
- The VCF CLI, kubectl and plugins match the workstation and their checksums, and each context reaches its own Supervisor or cluster API.

**Namespaces, clusters and workloads (projects 43 to 46)**

- `dev-namespace` and `qa-namespace` show **Running** and **Active**, with Can View for LabUsers, the planned limits, storage policy and four VM classes.
- `dev-cluster-01` and `qa-cluster-02` show `Available=True`, with three Ready control-plane nodes, three Ready workers, and running Antrea and CSI pods.
- Assembly Web App is 3/3 ready and opens on its LoadBalancer IP on port 8080.
- MongoDB is 1/1 ready with a Bound 5 GiB claim, and Mongo Express is 2/2 ready and shows the database list on port 8081.

**Upgrades (project 47)**

- The VKS Upgrade Planner supports the chosen order, and the target VKr is Ready and Compatible before anything changes.
- Every machine runs the target Kubernetes version, the VKS Supervisor Service shows the target version with **Reconcile succeeded**, and the ClusterClass and add-on repository match the new release.

**Add-ons (projects 49 to 52)**

- cert-manager and Contour or Istio are **Ready**, and the Gateways are programmed with an external address.
- Assembly Web App and Mongo Express answer over HTTPS by host name, with the expected certificate and HTTP redirected to HTTPS.
- Prometheus is Ready with a Bound 30 GiB claim, one node-exporter per node and scrape jobs **UP**. Grafana has a Bound 10 GiB claim and ten dashboards showing cluster data. Both UIs open over HTTPS through their own Istio Gateways.
- Headlamp opens over HTTPS through its own Istio Gateway and accepts a time-limited service account token. With scoped access, deleting namespaces is denied.

## Purpose and objectives

**Purpose:** Take a VCF 9.1.1 environment from a vSphere cluster with no Supervisor to documented VKS clusters that people can sign in to, run applications on and upgrade. The same steps can be reused for labs, demonstrations, Proofs of Concept (POCs) and Proofs of Value (POVs).

**Approach:** Every project can be done **by hand**, step by step, so you see and understand what gets configured. Every project also offers **automation** that does the same work faster and the same way every time, and **reports** that document the result.

| What you get | How it helps you |
|--------------|------------------|
| **Manual steps** – step-by-step guides with screenshots and real lab output | Learn what each step does and why |
| **Planning workbooks** – every value collected and reviewed before you build | Avoid wrong inputs and late failures |
| **Scripts** – build, verify and remove, for Linux, macOS and Windows | Repeat a build quickly and consistently |
| **Terraform** – the same builds as Infrastructure as Code | Rebuild identical environments on demand |
| **As-built reports** – the final configuration, generated from the live environment | Keep an accurate record of what was built |

The objectives are to:

1. **Plan** the Supervisor networking and choose the right model.
2. **Enable** the Supervisor and confirm it is healthy.
3. **Grant access** to users and set up their workstations.
4. **Provision** vSphere Namespaces and VKS clusters.
5. **Validate** the clusters with real applications.
6. **Upgrade** clusters and the VKS service safely.
7. **Extend** the clusters with VKS add-ons for HTTPS ingress, monitoring and a web UI.
8. **Document** every stage with as-built reports.

## Using this series for a POC or POV

Use the **POC Steps** sheet to test a technical requirement and the **POV Steps** sheet to measure a customer outcome. Both use the same project guides and DEV and QA environments. [Download the VKS journey success criteria workbook](https://raw.githubusercontent.com/jmnicolescu/vks-first-steps/refs/heads/main/vks-journey-success-criteria-workbook.xlsx).

### How the workbook is organized

| Sheet | What it holds | How to use it |
|-------|---------------|---------------|
| **Journey** | Customer, technical contact and target environment, plus a progress roll-up for each of the 15 projects | Fill in the header once; the other sheets copy it. Read progress here. |
| **Activities & Success Criteria** | 42 activities grouped by project, each with a success criterion and the evidence to capture | Set the status of each activity and link its evidence in the last column. |
| **POC Steps** | 25 technical steps, each with a lead role, project, completion criterion and evidence | Use for a POC. Mark steps outside the agreed scope **N/A**. |
| **POV Steps** | 23 steps that measure delivery time and operator effort against a baseline | Use for a POV. Mark steps outside the agreed scope **N/A**. |

Every status cell offers the same values: **Not started**, **In progress**, **Blocked**, **Completed** and **N/A**. Each sheet calculates **Complete** as completed rows divided by applicable rows, so rows marked N/A do not count.

> **Note:** Projects 10, 20 and 30 are alternatives, and so are 49 and 50. Mark the activities of the paths you do not use **N/A**, or the Journey total can never reach 100%.

| | POC | POV |
|---|---|---|
| **Question** | Does VKS work in our environment? | Is VKS worth adopting, and what do we gain? |
| **Success criteria** | Technical, pass or fail | Technical, plus business KPIs measured against today's baseline |
| **Who builds** | Mostly the vendor or partner engineer | Mostly the customer's own team |
| **Scope** | One Supervisor networking model and the DEV and QA tests needed to answer the technical question | A representative customer QA request, a comparable baseline and the operational tasks that affect adoption |
| **Duration** | Days to about two weeks | About two to six weeks |
| **Result** | Technical readout with evidence and known gaps | Value readout with measured KPIs and an adoption decision |

Enter the customer, technical contact and target environment on **Journey**. Use **Activities & Success Criteria** for project-level results. In the POC or POV sheet, assign each applicable step to a person and link the evidence in the last column. Mark excluded steps **N/A** and record why. Each sheet calculates completion from its own applicable rows.

### Run a proof of concept

A team evaluating VKS might ask whether a QA tester can open a database-backed application over trusted HTTPS while a regular workload user has only the agreed permissions. Define the expected results before building. A working login page answers the routing question only after the tester also verifies the hostname, certificate and application behind it.

| POC steps | What to demonstrate | Evidence to review |
|---|---|---|
| 1–5 | Agree on the technical question, testers and scope. Choose distributed NSX VPC (10), centralized NSX VPC (20) or VDS (30). Enable the Supervisor and trace the selected network in the as-built report. | Dated scope, reviewed network plan, Supervisor API response and the VPC or Foundation Load Balancer report |
| 6–13 | Set up identities and trusted client access (40–42). Check namespace entitlements and cluster prerequisites (43–44), then verify both workload contexts and the regular user’s allowed and denied operations. | Group membership, certificate trust source, available release and ClusterClass, node lists and permission results |
| 14–17 | Open Assembly and Mongo Express in DEV and QA (45–46). If testing an upgrade (47), confirm eligibility before changing versions and repeat the application checks afterward. | Application URLs, endpoints, Bound database claim, upgrade planner result and post-upgrade checks |
| 18–23 | For application ingress, select Contour (49) or Istio (50) and verify redirects and route attachment. For monitoring (51) and Headlamp (52), test the documented Istio HTTPS endpoints, metrics coverage and operator rights. | Gateway and HTTPRoute conditions, client results, storage claims, dashboard data and service account permission checks |
| 24–25 | Retest failures in each required environment and decide whether the technical requirements are met. | Result for each failed check, remaining gap, owner and dated decision |

### Run a proof of value

Use a real delivery question. For example, can the customer team deliver a usable QA application within its agreed time target? Choose a comparable completed request, define the clock rules and record the baseline before the trial. Start the trial clock at request approval and stop it when the QA tester completes the agreed application task. Record later support and maintenance exercises separately.

| POV steps | What the customer team measures | Evidence to review |
|---|---|---|
| 1–5 | Agree on the decision, baseline and target. Identify the Supervisor and network services already available to each run (10, 20 or 30). | Comparable request, clock rules, starting inventory and one-time setup hours |
| 6–12 | Time sign-in (40–42), namespace and cluster readiness (43–44), sample application access (45–46) and acceptance of the customer’s QA release. | Approval and acceptance times, intermediate timestamps, waits, manual corrections and handoffs |
| 13–16 | For selected add-ons, count the external addresses used by direct Services and Gateways (49 or 50). Measure the time and help needed to investigate the QA workload in Grafana (51) or locate it in Headlamp (52). | Address counts, certificate owners, operator task results and elapsed minutes |
| 17–20 | If an upgrade is in scope (47), check application availability during maintenance. Verify an access change and have a second operator repeat the selected support task. | Maintenance duration, probe interval and failures, permission results and handover time |
| 21–23 | Compare baseline, target and actual in the same units. Explain material differences and ask the sponsor whether to extend the pilot, retest or stop. | Measurement record, unresolved gaps, sponsor decision, owner and due date |

## Reference environment

Everything in this repository was built and tested with these versions:

| Component | Version |
|-----------|---------|
| VMware Cloud Foundation | 9.1.1.0-545627-2026-09 |
| vCenter | 9.1.1.0 Build: 25712839 |
| NSX | 9.1.1.0.25691509 |
| Supervisor Release | v1.34.9+vmware.1-vsc9.1.1.0-25712839 |
| vSphere Kubernetes Service | 3.7.0-embedded+v1.36 |
| VKS Release | v1.35.6---vmware.2-vkr.3 |
| VKS Add-ons Release | 3.7.0+20260618 |

## Choosing a networking model

Use this table to choose the Supervisor networking model before you start project 10, 20 or 30.

| | Distributed NSX VPC | Centralized NSX VPC | VDS networking |
|---|---|---|---|
| **NSX required** | Yes | Yes | No |
| **Transit gateway** | Distributed (DTGW) | Centralized (CTGW) | — |
| **NSX Edge Cluster and Tier-0** | Not needed | Needed | Not needed |
| **BGP** | Not needed | Usually needed | Not needed |
| **Load balancer** | VNA Cluster | NSX Edge Load Balancer | Foundation Load Balancer |
| **Project** | [10-enable-supervisor-with-distributed-nsx-vpc](10-enable-supervisor-with-distributed-nsx-vpc/) | [20-enable-supervisor-with-centralized-nsx-vpc](20-enable-supervisor-with-centralized-nsx-vpc/) | [30-enable-supervisor-with-vds-networking](30-enable-supervisor-with-vds-networking/) |

> **Note:** Choose the networking model before any configuration starts. It decides which infrastructure you need (a VNA Cluster, an NSX Edge Cluster with a Tier-0, or plain VLANs) and which load balancer the Supervisor uses, and it is hard to change after enablement.

## Download the intake forms and workbooks

Download the success criteria workbook for every engagement, plus the **one** planning workbook that matches the networking model you chose above. Each link downloads the `.xlsx` file directly from GitHub.

| Workbook | What it is for | Download |
|----------|----------------|----------|
| **VKS journey success criteria workbook** | Tracks the 42 activities of the journey with their success criteria, the evidence to capture and their status. Includes a 25-step technical POC and a 23-step customer POV. | [vks-journey-success-criteria-workbook.xlsx](https://raw.githubusercontent.com/jmnicolescu/vks-first-steps/refs/heads/main/vks-journey-success-criteria-workbook.xlsx) |
| **Distributed NSX VPC planning workbook** | Intake form for the VLAN, IP blocks, VNA Cluster, transit gateway and Supervisor values. | [supervisor-nsx-distributed-planning-workbook.xlsx](https://raw.githubusercontent.com/jmnicolescu/vks-first-steps/refs/heads/main/10-enable-supervisor-with-distributed-nsx-vpc/supervisor-nsx-distributed-planning-workbook.xlsx) |
| **Centralized NSX VPC planning workbook** | Intake form for the IP blocks, Edge, Tier-0, BGP, transit gateway and Supervisor values. | [supervisor-nsx-centralized-planning-workbook.xlsx](https://raw.githubusercontent.com/jmnicolescu/vks-first-steps/refs/heads/main/20-enable-supervisor-with-centralized-nsx-vpc/supervisor-nsx-centralized-planning-workbook.xlsx) |
| **VDS networking planning workbook** | Intake form for the VLANs, port groups, IP ranges, Foundation Load Balancer and Supervisor values, with built-in overlap checks. | [supervisor-vds-networking-planning-workbook.xlsx](https://raw.githubusercontent.com/jmnicolescu/vks-first-steps/refs/heads/main/30-enable-supervisor-with-vds-networking/supervisor-vds-networking-planning-workbook.xlsx) |

> **Note:** Fill in and review the planning workbook with the network and platform teams before you start project 10, 20 or 30. Save a copy of the success criteria workbook for each engagement and keep the original as the template.

## VKS add-ons

Projects 49 to 52 install **VKS add-ons** on the DEV and QA clusters from project 44. Each add-on project is self-contained: it installs every add-on it needs, in order, from the Supervisor context. All four use the same cert-manager values, and projects 50 to 52 use the same Istio values.

| Step | Add-on | Type | Depends on | Used by | Projects |
|-------|--------|------|------------|---------|----------|
| — | helm-controller | VKS system add-on, preinstalled | — | Not used; cannot be deleted | — |
| 1 | cert-manager | VKS add-on | Gateway API CRDs | Installed first in every add-on project. No Issuer is created; Gateways use imported certificates. | [49](49-install-vks-addon-contour/) · [50](50-install-vks-addon-istio/) · [51](51-install-vks-addon-prometheus/) · [52](52-install-vks-addon-headlamp/) |
| 2 | Contour | VKS add-on | cert-manager, Gateway API CRDs, NSX VPC LoadBalancer | GatewayClass `contour` and the shared `contour-gateway` | [49](49-install-vks-addon-contour/) |
| 2 | Istio | VKS add-on | Gateway API CRDs, NSX VPC LoadBalancer (cert-manager optional) | GatewayClass `istio` for the application, Prometheus, Grafana and Headlamp Gateways | [50](50-install-vks-addon-istio/) · [51](51-install-vks-addon-prometheus/) · [52](52-install-vks-addon-headlamp/) |
| 3 | Prometheus | VKS add-on | StorageClass; Istio only to publish the UI | Grafana data source | [51](51-install-vks-addon-prometheus/) |
| 4 | Grafana | Helm chart, not a VKS add-on | Prometheus, StorageClass, internet access | Grafana dashboards | [51](51-install-vks-addon-prometheus/) |
| 3 | Headlamp | VKS add-on | Istio and the dedicated `headlamp-istio-gateway` | Kubernetes web UI | [52](52-install-vks-addon-headlamp/) |

Step numbers are the install order within each project. Contour and Istio are alternative Gateway API controllers: pick one per cluster for application ingress.

```mermaid
flowchart TB
    CRD["Gateway API CRDs<br/>(in the VKS cluster)"]
    LB["NSX VPC LoadBalancer"]
    SC["StorageClass<br/>vsan-default-storage-policy"]
    CM["cert-manager<br/>49 · 50 · 51 · 52"]
    CT["Contour<br/>49"]
    IST["Istio<br/>50 · 51 · 52"]
    PROM["Prometheus<br/>51"]
    GRAF["Grafana (Helm)<br/>51"]
    HL["Headlamp<br/>52"]
    CRD --> CM
    CRD --> CT
    CRD --> IST
    LB --> CT
    LB --> IST
    CM -->|"required"| CT
    CM -.->|"optional"| IST
    SC --> PROM
    SC --> GRAF
    PROM -->|"data source"| GRAF
    IST -->|"HTTPS Gateway"| PROM
    IST -->|"HTTPS Gateway"| GRAF
    IST -->|"HTTPS Gateway"| HL
    classDef base fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef addon fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    class CRD,LB,SC base;
    class CM,CT,IST,PROM,HL addon;
    class GRAF workload;
```

The release and the values file each add-on was installed with. The links show the DEV files; QA uses the same file names under `qa-cluster-02/`.

| Add-on | Version | Values file |
|--------|---------|-------------|
| cert-manager | `1.20.2+vmware.1-vks.1` | `cert-manager-data-values.yaml` — [49](49-install-vks-addon-contour/dev-cluster-01/deployment-files/cert-manager-data-values.yaml) · [50](50-install-vks-addon-istio/dev-cluster-01/deployment-files/cert-manager-data-values.yaml) · [51](51-install-vks-addon-prometheus/dev-cluster-01/deployment-files/cert-manager-data-values.yaml) · [52](52-install-vks-addon-headlamp/dev-cluster-01/deployment-files/cert-manager-data-values.yaml) |
| Contour | `1.33.4+vmware.1-vks.1` | [`contour-data-values.yaml`](49-install-vks-addon-contour/dev-cluster-01/deployment-files/contour-data-values.yaml) |
| Istio | `1.30.0+vmware.1-vks.1` | `istio-gateway-api-data-values.yaml` — [50](50-install-vks-addon-istio/dev-cluster-01/deployment-files/istio-gateway-api-data-values.yaml) · [51](51-install-vks-addon-prometheus/dev-cluster-01/deployment-files/istio-gateway-api-data-values.yaml) · [52](52-install-vks-addon-headlamp/dev-cluster-01/deployment-files/istio-gateway-api-data-values.yaml) |
| Prometheus | `3.5.3+vmware.1-vks.1` | [`prometheus-data-values.yaml`](51-install-vks-addon-prometheus/dev-cluster-01/deployment-files/prometheus-data-values.yaml) |
| Grafana (Helm) | `grafana-community/grafana`, latest at install time | [`grafana-data-values.yaml`](51-install-vks-addon-prometheus/dev-cluster-01/deployment-files/grafana-data-values.yaml) |
| Headlamp | `0.42.0+vmware.1-vks.1` | [`headlamp-data-values.yaml`](52-install-vks-addon-headlamp/dev-cluster-01/deployment-files/headlamp-data-values.yaml) |

Each add-on guide explains its values, shows the full files and lists newer releases in VKS Add-ons 3.8.0: [Contour](49-install-vks-addon-contour/Readme.md) · [Istio](50-install-vks-addon-istio/Readme.md) · [Prometheus](51-install-vks-addon-prometheus/Readme.md).

## Projects

The project directories below match the current repository. The Supervisor projects (10, 20, 30) each have a short guide for the vSphere Client steps, a detailed guide with design background, scripts and Terraform, and a planning workbook. The projects that follow (40 to 47) each have one guide with manual steps and scripts for a DEV and a QA environment, and projects 43 to 46 also have Terraform. The add-on projects (49 to 52) have manual VCF CLI steps, install and remove scripts for DEV and QA, and certificate utilities; projects 49 and 50 also have a detailed design guide.

<table>
  <thead>
    <tr>
      <th align="left" width="35%">Project name</th>
      <th align="left" width="65%">Description</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td valign="top"><strong><a href="10-enable-supervisor-with-distributed-nsx-vpc/">Enable a Supervisor with Distributed NSX VPC networking</a></strong></td>
      <td valign="top">
        <p>Enables a Supervisor with <strong>Distributed NSX VPC</strong> networking. A Distributed Transit Gateway (DTGW) connects the VPCs straight to a physical VLAN on every ESX host, and a small Virtual Network Appliance (VNA) Cluster provides NAT and load balancing. No NSX Edge Cluster, Tier-0 gateway or BGP is needed. Covers the default and a dedicated transit gateway, Supervisor enablement on a cluster or on vSphere Zones, and NSX, VPC and Supervisor as-built reports.</p>
        <p><a href="10-enable-supervisor-with-distributed-nsx-vpc/Readme.md">Short guide</a> · <a href="10-enable-supervisor-with-distributed-nsx-vpc/Readme-Detailed.md">Detailed guide</a> · <a href="https://raw.githubusercontent.com/jmnicolescu/vks-first-steps/refs/heads/main/10-enable-supervisor-with-distributed-nsx-vpc/supervisor-nsx-distributed-planning-workbook.xlsx">Download planning workbook (.xlsx)</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="20-enable-supervisor-with-centralized-nsx-vpc/">Enable a Supervisor with Centralized NSX VPC networking</a></strong></td>
      <td valign="top">
        <p>Enables a Supervisor with <strong>Centralized NSX VPC</strong> networking. All traffic in and out of the environment passes through an NSX Edge Cluster and a Tier-0 Gateway, connected to the VPCs by a Centralized Transit Gateway (CTGW). Load balancing comes from the built-in NSX Edge Load Balancer. Covers the default and a dedicated transit gateway, BGP and route advertisement, Supervisor enablement on a cluster or on vSphere Zones, and as-built reports.</p>
        <p><a href="20-enable-supervisor-with-centralized-nsx-vpc/Readme.md">Short guide</a> · <a href="20-enable-supervisor-with-centralized-nsx-vpc/Readme-Detailed.md">Detailed guide</a> · <a href="https://raw.githubusercontent.com/jmnicolescu/vks-first-steps/refs/heads/main/20-enable-supervisor-with-centralized-nsx-vpc/supervisor-nsx-centralized-planning-workbook.xlsx">Download planning workbook (.xlsx)</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="30-enable-supervisor-with-vds-networking/">Enable a Supervisor with VDS networking and Foundation Load Balancer</a></strong></td>
      <td valign="top">
        <p>Enables a Supervisor with plain <strong>vSphere Distributed Switch (VDS)</strong> networking and the built-in <strong>Foundation Load Balancer (FLB)</strong>. No NSX is needed. Covers VLAN-backed distributed port groups, MTU rules, Supervisor enablement on a cluster or on vSphere Zones, troubleshooting, and Supervisor and FLB as-built reports.</p>
        <p><a href="30-enable-supervisor-with-vds-networking/Readme.md">Short guide</a> · <a href="30-enable-supervisor-with-vds-networking/Readme-Detailed.md">Detailed guide</a> · <a href="https://raw.githubusercontent.com/jmnicolescu/vks-first-steps/refs/heads/main/30-enable-supervisor-with-vds-networking/supervisor-vds-networking-planning-workbook.xlsx">Download planning workbook (.xlsx)</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="40-create-vcenter-users/">Create vCenter Users and Assign Supervisor Roles</a></strong></td>
      <td valign="top">
        <p>Creates the vCenter <strong>Single Sign-On (SSO)</strong> users and groups used throughout the series. A lab administrator gets Administrator and Supervisor Administrator permissions, and the other users get access through the built-in vSphere Namespace roles (<strong>Can View</strong>, <strong>Can Edit</strong> and <strong>Owner</strong>), plus a Kubernetes <code>view</code> binding for read-only VKS access. Covers the vSphere Client, Bash scripts and Terraform.</p>
        <p><a href="40-create-vcenter-users/Readme.md">Guide</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="41-install-vcf-cli-kubectl/">Install the VCF CLI, kubectl and VCF CLI Plugins</a></strong></td>
      <td valign="top">
        <p>Installs the <strong>VCF Consumption CLI</strong> (<code>vcf</code>), <strong>kubectl</strong> and the <strong>VCF CLI plugins</strong> on a macOS, Linux or Windows workstation. The files come from Broadcom Support or from the Supervisor download page, and are installed by hand or with scripts. Includes helpers that find the Supervisor API endpoint from vCenter.</p>
        <p><a href="41-install-vcf-cli-kubectl/Readme.md">Guide</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="42-create-vks-context/">Create Supervisor and VKS Cluster Contexts</a></strong></td>
      <td valign="top">
        <p>Creates, selects and verifies <strong>Supervisor</strong> and <strong>VKS cluster contexts</strong> with the VCF CLI, using vCenter SSO sign-in and certificate trust. A working context is the first step before you deploy or manage anything on the Supervisor or in a VKS cluster. Covers manual steps and Bash, PowerShell 7 and Command Prompt scripts.</p>
        <p><a href="42-create-vks-context/Readme.md">Guide</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="43-create-vsphere-namespace/">Create and Configure vSphere Namespaces</a></strong></td>
      <td valign="top">
        <p>Creates the <strong>DEV and QA vSphere Namespaces</strong> on the Supervisor, each with its own <strong>permissions</strong>, <strong>storage policy</strong>, <strong>resource limits</strong> and <strong>VM classes</strong>, ready for VKS clusters. Covers the vSphere Client, Bash, PowerShell and CMD REST scripts, an optional self-service namespace template, Terraform with the vSphere or a REST provider, and as-built reports.</p>
        <p><a href="43-create-vsphere-namespace/Readme.md">Guide</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="44-create-vks-cluster/">Create VKS Clusters</a></strong></td>
      <td valign="top">
        <p>Creates the <strong>DEV and QA VKS clusters</strong> as Cluster API <code>Cluster</code> resources with three control-plane nodes and three workers, then creates a <strong>workload context</strong> for each. Covers kubectl with YAML manifests, Bash, PowerShell and CMD scripts, Terraform, and as-built, IP and troubleshooting reports.</p>
        <p><a href="44-create-vks-cluster/Readme.md">Guide</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="45-deploy-assembly-webapp-lb/">Deploy the Assembly Web App with a LoadBalancer Service</a></strong></td>
      <td valign="top">
        <p>Deploys the stateless <strong>Assembly Web App</strong> (three replicas) on the DEV and QA VKS clusters and exposes it through a Kubernetes <strong>LoadBalancer Service</strong> on TCP 8080. A working page confirms authentication, scheduling, image pulls and external load balancing end to end. Covers kubectl and YAML, Bash, PowerShell 7 and Command Prompt scripts, and Terraform.</p>
        <p><a href="45-deploy-assembly-webapp-lb/Readme.md">Guide</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="46-deploy-mongo-espress-lb/">Deploy MongoDB and Mongo Express on VKS</a></strong></td>
      <td valign="top">
        <p>Deploys a two-tier <strong>MongoDB</strong> and <strong>Mongo Express</strong> application on the DEV and QA VKS clusters. MongoDB keeps its data on a 5 GiB <strong>persistent volume</strong>, and Mongo Express publishes a web interface through a <strong>LoadBalancer Service</strong> on TCP 8081, testing storage and load balancing end to end. Covers kubectl and YAML, Bash, PowerShell 7 and Command Prompt scripts, and Terraform.</p>
        <p><a href="46-deploy-mongo-espress-lb/Readme.md">Guide</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="47-upgrade-vks/">Upgrade the Workload Cluster VKr and the VKS Supervisor Service</a></strong></td>
      <td valign="top">
        <p>Upgrades the DEV and QA <strong>VKS workload clusters</strong> from VKr 1.35.6 to <strong>1.36.4</strong>, then the <strong>VKS Supervisor Service</strong> from 3.7.0 to <strong>3.8.0</strong>, without rebuilding the clusters. Covers finding installed versions, syncing releases with the Kubernetes Service content library and the VCF Download Tool, compatibility checks with the Interoperability Matrix and the VKS Upgrade Planner, ClusterClass and add-on checks, manual steps and Bash scripts, and a Supervisor Services as-built report.</p>
        <p><a href="47-upgrade-vks/Readme.md">Guide</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="49-install-vks-addon-contour/">Install the Contour Add-on on VKS</a></strong></td>
      <td valign="top">
        <p>Installs the <strong>cert-manager</strong> and <strong>Contour</strong> add-ons on the DEV and QA VKS clusters, and creates one shared <strong>Gateway API</strong> Gateway per cluster behind a single NSX VPC LoadBalancer IP. Publishes Assembly WebApp and Mongo Express over HTTPS, with HTTP redirected to HTTPS, using a wildcard or individual TLS certificates. Covers the VCF CLI by hand, Bash scripts with the VCF CLI or kubectl, certificate utilities and as-built reports.</p>
        <p><a href="49-install-vks-addon-contour/Readme.md">Short guide</a> · <a href="49-install-vks-addon-contour/Readme-Detailed.md">Detailed guide</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="50-install-vks-addon-istio/">Install the Istio Add-on on VKS</a></strong></td>
      <td valign="top">
        <p>Installs the <strong>Istio</strong> add-on on the DEV and QA VKS clusters and uses it as a <strong>Gateway API</strong> controller, as an alternative to Contour. Publishes Assembly WebApp and Mongo Express over HTTPS through one shared Gateway or one dedicated Gateway per application, each backed by its own Envoy proxy and NSX VPC LoadBalancer IP. Covers the VCF CLI by hand, Bash scripts with the VCF CLI or kubectl, certificate utilities and as-built reports.</p>
        <p><a href="50-install-vks-addon-istio/Readme.md">Short guide</a> · <a href="50-install-vks-addon-istio/Readme-Detailed.md">Detailed guide</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="51-install-vks-addon-prometheus/">Install the Prometheus Add-on on VKS</a></strong></td>
      <td valign="top">
        <p>Installs the <strong>Prometheus</strong> add-on on the DEV and QA VKS clusters, adds <strong>Grafana</strong> with Helm, a provisioned Prometheus data source and ten dashboards, and publishes both UIs over HTTPS through dedicated <strong>Istio</strong> Gateways. Collects cluster, node, pod, storage, API server and mesh metrics, kept for seven days. Covers the VCF CLI by hand, install and remove scripts, and certificate utilities.</p>
        <p><a href="51-install-vks-addon-prometheus/Readme.md">Guide</a></p>
      </td>
    </tr>
    <tr>
      <td valign="top"><strong><a href="52-install-vks-addon-headlamp/">Install the Headlamp Add-on on VKS</a></strong></td>
      <td valign="top">
        <p>Installs the <strong>Headlamp</strong> add-on on the DEV and QA VKS clusters, publishes it over HTTPS through a dedicated <strong>Istio</strong> Gateway, and logs in with a time-limited <strong>service account token</strong> with scoped or cluster-admin rights. Gives operators a browser view of nodes, workloads, storage, networking, Gateway API resources and RBAC. Covers the VCF CLI by hand, install and remove scripts, and certificate utilities.</p>
        <p><a href="52-install-vks-addon-headlamp/Readme.md">Guide</a></p>
      </td>
    </tr>
  </tbody>
</table>
