<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-12-01"
description: Upgrade a VKS workload cluster from VKr 1.35.6 to 1.36.4 and the VKS Supervisor Service from 3.7.0 to 3.8.0 in VCF 9.1.1, by hand or with Bash scripts, with compatibility checks and verification.
keywords: VCF 9.1.1, vSphere Supervisor, VKS, VKr, vSphere Kubernetes Release, Supervisor Service, upgrade, ClusterClass, auto-rebasing, AddonRepositoryInstall, VCF Download Tool, Interoperability Matrix
lang: en
-->

# Upgrade the Workload Cluster VKr and the VKS Supervisor Service

This guide shows how to upgrade a **VKS workload cluster** to a newer **vSphere Kubernetes Release (VKr)** and then upgrade the **vSphere Kubernetes Service (VKS) Supervisor Service** in VMware Cloud Foundation (VCF) 9.1.1. You check the installed versions, make the target release available, confirm compatibility, run both upgrades and verify the result.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Upgrades keep running clusters on supported Kubernetes and VKS versions after they are deployed.

## Project Overview

**Deployment objective:** Move the workload cluster `dev-cluster-01` from VKr `v1.35.6+vmware.2-vkr.3` to `v1.36.4+vmware.2-vkr.3`, then move the VKS Supervisor Service from `3.7.0+v1.36` to `3.8.0+v1.37`, without rebuilding the cluster. The order follows the VKS Upgrade Planner, so each step stays inside a supported version combination.

**Project scope:** Two ways to reach the same result (the vSphere Client with `kubectl` and the VCF CLI, or Bash scripts), backed by version discovery, compatibility checks, an upgrade plan, step-by-step procedures, verification commands with real lab output and an as-built report of the Supervisor Services.

| What | Where |
|------|-------|
| **Manual steps** – find versions, sync releases, check compatibility, upgrade and verify | This guide + [screen-captures](./screen-captures) |
| **Upgrade plan** – VKS Upgrade Planner export for this upgrade path | [`vks-upgrade-plan-9.1.1.0100_v1.33.13+vmware.1-fips-vsc9.1.1.0100_3.7.0+v1.36_1.35.6.json`](./vks-upgrade-plan-9.1.1.0100_v1.33.13+vmware.1-fips-vsc9.1.1.0100_3.7.0+v1.36_1.35.6.json) |
| **DEV cluster scripts** – create contexts, upgrade the VKr, upgrade the VKS service and watch both | [`dev-cluster-01/`](./dev-cluster-01/) |
| **QA cluster scripts** – the same scripts for `qa-cluster-02` | [`qa-cluster-02/`](./qa-cluster-02/) |
| **Reporting script** – as-built report of Supervisor Services, versions and workloads | [`91-document-supervisor-services.sh`](./dev-cluster-01/91-document-supervisor-services.sh) · [`output-2026-12-01/`](./dev-cluster-01/output-2026-12-01/) |

This guide uses DEV as the worked example; QA follows the same steps with `qa-namespace` and `qa-cluster-02`. You need working contexts first; see the [VKS context guide](../42-create-vks-context/Readme.md).

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Upgrade Overview](#2-upgrade-overview)
3. [Identify Installed Versions in the vSphere Client](#3-identify-installed-versions-in-the-vsphere-client)
4. [Identify Installed Versions from the Supervisor Context](#4-identify-installed-versions-from-the-supervisor-context)
5. [Find VKS Service Packages and Workload Cluster Releases](#5-find-vks-service-packages-and-workload-cluster-releases)
6. [Verify Compatibility and Plan the Upgrade Order](#6-verify-compatibility-and-plan-the-upgrade-order)
7. [Upgrade the Workload Cluster VKr from 1.35.6 to 1.36.4](#7-upgrade-the-workload-cluster-vkr-from-1356-to-1364)
8. [Upgrade the VKS Supervisor Service from 3.7.0 to 3.8.0](#8-upgrade-the-vks-supervisor-service-from-370-to-380)
9. [Check ClusterClass Availability and Assignment](#9-check-clusterclass-availability-and-assignment)
10. [Verify VKS Add-on Repository Versions](#10-verify-vks-add-on-repository-versions)
11. [Upgrade with Scripts](#11-upgrade-with-scripts)
12. [Deployment Screenshot Index](#12-deployment-screenshot-index)
13. [References](#13-references)

---

## 1. Reference Environment

Starting versions in the lab, before the upgrade:

| Component | Version |
|-----------|---------|
| VMware Cloud Foundation | 9.1.1.0-545627-2026-09 |
| vCenter | 9.1.1.0 Build: 25712839 |
| Supervisor Release | v1.34.9+vmware.1-vsc9.1.1.0-25712839 |
| vSphere Kubernetes Service | 3.7.0-embedded+v1.36 |
| VKS Release | v1.35.6---vmware.2-vkr.3 |
| VKS Add-ons Release | 3.7.0+20260618 |

Target versions:

| Component | From | To |
|-----------|------|----|
| VKS Supervisor Service | `3.7.0+v1.36` | `3.8.0+v1.37` |
| Workload cluster VKr | `v1.35.6+vmware.2-vkr.3` | `v1.36.4+vmware.2-vkr.3` |

---

## 2. Upgrade Overview

### 2.1. What Gets Upgraded

The Supervisor runs the VKS service. The VKS service decides which VKrs and ClusterClasses the workload clusters can use.

```mermaid
flowchart TB
    VC["vCenter 9.1.1"] --> SV["Supervisor<br/>v1.34.9+vmware.1"]
    SV --> VKS["VKS Supervisor Service<br/>3.7.0 → 3.8.0"]
    CL["Kubernetes Service<br/>Content Library"] -->|VKr images| SV
    VKS --> CC["ClusterClass<br/>builtin-generic-v3.7.0 → v3.8.0"]
    VKS --> AR["Add-on repositories<br/>3.7.0 → 3.8.0"]
    CC --> DEV["dev-cluster-01<br/>VKr 1.35.6 → 1.36.4"]
    CC --> QA["qa-cluster-02<br/>VKr 1.35.6 → 1.36.4"]

    classDef platform fill:#e8f0fe,stroke:#1a73e8,color:#000
    classDef service fill:#e6f4ea,stroke:#188038,color:#000
    classDef cluster fill:#fef7e0,stroke:#f9ab00,color:#000
    class VC,SV,CL platform
    class VKS,CC,AR service
    class DEV,QA cluster
```

### 2.2. Workflow

```mermaid
flowchart LR
    A["3–4. Identify<br/>installed versions"] --> B["5. Find packages<br/>and sync VKrs"]
    B --> C["6. Check interop<br/>and plan order"]
    C --> D["7. Upgrade<br/>cluster VKr"]
    D --> E["8. Upgrade<br/>VKS service"]
    E --> F["9–10. Verify ClusterClass<br/>and add-ons"]

    classDef prep fill:#e8f0fe,stroke:#1a73e8,color:#000
    classDef change fill:#fce8e6,stroke:#d93025,color:#000
    classDef verify fill:#e6f4ea,stroke:#188038,color:#000
    class A,B,C prep
    class D,E change
    class F verify
```

The workload cluster is upgraded **first**, then the VKS service. This is the order the VKS Upgrade Planner gives for this path ([Section 6.2](#62-review-the-vks-upgrade-planner-sequence)).

---

## 3. Identify Installed Versions in the vSphere Client

### 3.1. Supervisor and vCenter

1. Go to **Supervisor Management → Supervisors → lab-supervisor → Summary**.

| Field | Value |
|-------|-------|
| Supervisor Version | v1.34.9+vmware.1-vsc9.1.1.0-25712839 |
| vCenter Version | 9.1.1 |

### 3.2. VKS Supervisor Service

1. Go to **Supervisor Management → Services → Kubernetes Service → Actions → Manage Service**.

| Field | Value |
|-------|-------|
| Service Name | Kubernetes Service |
| Install Version | 3.7.0-embedded+v1.36 |

### 3.3. DEV and QA Workload Clusters

1. Go to **Supervisor Management → Namespaces → dev-namespace → Compute → VMware Resources → Kubernetes clusters → dev-cluster-01**.
2. Repeat for **qa-namespace → … → qa-cluster-02**.

| Cluster | Namespace | Distribution Version |
|---------|-----------|----------------------|
| dev-cluster-01 | dev-namespace | v1.35.6---vmware.2-vkr.3 |
| qa-cluster-02 | qa-namespace | v1.35.6---vmware.2-vkr.3 |

---

## 4. Identify Installed Versions from the Supervisor Context

### 4.1. Supervisor Kubernetes Version

```bash
# Select the Supervisor context and print its Kubernetes version
kubectl config use-context supervisor
kubectl --context supervisor get --raw /version | jq -r '.gitVersion'
```

```text
v1.34.9+vmware.1
```

### 4.2. Installed VKS Package

```bash
# Find the VKS package install across all namespaces
kubectl get pkgi -A | grep -F svc-tkg.vsphere.vmware.com
```

```text
vmware-system-supervisor-services   svc-tkg.vsphere.vmware.com                tkg.vsphere.vmware.com                               3.7.0-embedded+v1.36         Reconcile succeeded   13h
```

```bash
# Show the VKS package install in its namespace
kubectl get pkgi svc-tkg.vsphere.vmware.com -n vmware-system-supervisor-services
```

```text
NAME                         PACKAGE NAME             PACKAGE VERSION        DESCRIPTION           AGE   PAUSED
svc-tkg.vsphere.vmware.com   tkg.vsphere.vmware.com   3.7.0-embedded+v1.36   Reconcile succeeded   13h
```

### 4.3. Workload Cluster Versions

```bash
# List all VKS clusters with the VCF CLI
vcf context use supervisor
vcf cluster list -A
```

```text
  NAME            NAMESPACE      STATUS   CONTROLPLANE  WORKERS  KUBERNETES        KUBERNETESRELEASE
  dev-cluster-01  dev-namespace  running  3/3           3/3      v1.35.6+vmware.2  v1.35.6---vmware.2-vkr.3
  qa-cluster-02   qa-namespace   running  3/3           3/3      v1.35.6+vmware.2  v1.35.6---vmware.2-vkr.3
```

```bash
# List all Cluster API clusters with kubectl
kubectl get clusters.cluster.x-k8s.io -A
```

```text
NAMESPACE       NAME             CLUSTERCLASS             AVAILABLE   CP DESIRED   CP AVAILABLE   CP UP-TO-DATE   W DESIRED   W AVAILABLE   W UP-TO-DATE   PHASE         AGE   VERSION
dev-namespace   dev-cluster-01   builtin-generic-v3.7.0   True        3            3              3               3           3             3              Provisioned   10h   v1.35.6+vmware.2
qa-namespace    qa-cluster-02    builtin-generic-v3.7.0   True        3            3              3               3           3             3              Provisioned   10h   v1.35.6+vmware.2
```

---

## 5. Find VKS Service Packages and Workload Cluster Releases

### 5.1. Find VKS Packages in the Broadcom Support Portal

1. Go to **[Broadcom Support Portal](https://support.broadcom.com/) → My Downloads → vSphere Supervisor Services → vSphere Kubernetes Service**.
2. Pick the manifest that matches how your Supervisor pulls images.

| Supervisor setup | VKS 3.7.2+v1.36 | VKS 3.8.0+v1.37 | Image source |
|------------------|-----------------|-----------------|--------------|
| Supervisor 9.1+ with VCF Software Depot configured | `vsphere-kubernetes-service-3.7.2+v1.36.yaml` | `vsphere-kubernetes-service-3.8.0+v1.37.yaml` | VCF Software Depot via `depot.kube-system.svc`. For an offline depot, upload the matching `SUPERVISOR_SERVICE_VKS` artifacts first. |
| Pulls directly from Broadcom's public registry | `vsphere-kubernetes-service-legacy-3.7.2+v1.36.yaml` | `vsphere-kubernetes-service-legacy-3.8.0+v1.37.yaml` | `projects.packages.broadcom.com`. The portal lists end of 2027 as its end-of-service date. |

| Package | Build |
|---------|-------|
| VKS 3.7.2+v1.36 | 25791361 |
| VKS 3.8.0+v1.37 | 25838319 |

### 5.2. Configure and Synchronize the Kubernetes Service Content Library

The content library delivers VKr images to the Supervisor.

1. Go to **Content Libraries → Kubernetes Service Content Library → Actions → Edit Settings**.
2. Set the subscription URL:

| Setup | Subscription URL |
|-------|------------------|
| VCF Software Depot configured | `https://fleet.platformlab.vcf/depot-service/content-gateway/PROD/COMP/VKR/lib.json` |
| No VCF Software Depot | `https://wp-content.broadcom.com/v2/latest/lib.json` |

3. Go to **Actions → Synchronize**.

**Check:** the **Last Sync** time is current.

### 5.3. List Ready and Compatible VKrs on the Supervisor

```bash
# List every VKr the Supervisor knows about
kubectl config use-context supervisor
kubectl get kubernetesreleases
```

```text
NAME                                      VERSION                                 READY   COMPATIBLE   DEACTIVATED BY   CREATED
v1.16.14---vmware.1-tkg.1.ada4837         v1.16.14+vmware.1-tkg.1.ada4837         False   False                         111s
v1.17.7---vmware.1-tkg.1.154236c          v1.17.7+vmware.1-tkg.1.154236c          False   False                         16s
v1.18.19---vmware.1-tkg.1.17af790         v1.18.19+vmware.1-tkg.1.17af790         False   False                         91s
v1.19.16---vmware.1-tkg.1.df910e2         v1.19.16+vmware.1-tkg.1.df910e2         False   False                         2m56s
v1.24.11---vmware.1-fips.1-tkg.1.ubuntu   v1.24.11+vmware.1-fips.1-tkg.1.ubuntu   False   False                         60s
v1.24.9---vmware.1-tkg.4                  v1.24.9+vmware.1-tkg.4                  False   False                         41s
v1.25.13---vmware.1-fips.1-tkg.1.ubuntu   v1.25.13+vmware.1-fips.1-tkg.1.ubuntu   False   False                         2m36s
v1.26.10---vmware.1-fips.1-tkg.1.ubuntu   v1.26.10+vmware.1-fips.1-tkg.1.ubuntu   False   False                         2m18s
v1.26.12---vmware.2-fips.1-tkg.2.ubuntu   v1.26.12+vmware.2-fips.1-tkg.2.ubuntu   False   False                         3m3s
v1.27.16---vmware.2-fips-vkr.2            v1.27.16+vmware.2-fips-vkr.2            False   False                         98s
v1.28.7---vmware.1-fips.1-tkg.1           v1.28.7+vmware.1-fips.1-tkg.1           False   False                         10s
v1.29.15---vmware.1-fips-vkr.2            v1.29.15+vmware.1-fips-vkr.2            False   False                         2m43s
v1.31.4---vmware.1-fips-vkr.3             v1.31.4+vmware.1-fips-vkr.3             False   False                         35s
v1.32.10---vmware.1-fips-vkr.2            v1.32.10+vmware.1-fips-vkr.2            False   False                         3m21s
v1.32.3---vmware.1-fips-vkr.2             v1.32.3+vmware.1-fips-vkr.2             False   False                         48s
v1.34.8---vmware.1-vkr.1                  v1.34.8+vmware.1-vkr.1                  True    True                          104s
v1.35.10---vmware.2-vkr.3                 v1.35.10+vmware.2-vkr.3                 True    True                          3m9s
v1.35.5---vmware.1-vkr.1                  v1.35.5+vmware.1-vkr.1                  True    True                          2m30s
v1.35.8---vmware.2-vkr.3                  v1.35.8+vmware.2-vkr.3                  True    True                          2m49s
v1.36.2---vmware.2-vkr.3                  v1.36.2+vmware.2-vkr.3                  True    True                          66s
v1.36.4---vmware.2-vkr.3                  v1.36.4+vmware.2-vkr.3                  True    True                          73s
v1.36.6---vmware.2-vkr.3                  v1.36.6+vmware.2-vkr.3                  True    True                          2m4s
```

The Supervisor reports 7 VKrs that are both Ready and Compatible. The newest is `v1.36.6+vmware.2-vkr.3`.

**Compatible** means the current VKS service supports the release. **Ready** means the Supervisor can use it to provision or upgrade. A VKr can be compatible and still show `Ready=False` if Broadcom deactivated it in favor of a newer patch.

| Ready | Compatible | What it means |
|-------|------------|---------------|
| True | True | Candidate for a new cluster or an upgrade. The cluster still needs a valid upgrade path and a matching OS image. |
| False | True | Supported by VKS, but unusable right now. Check the Ready condition for the reason. |
| False | False | Listed in the inventory, but unusable with your current setup. |

### 5.4. Find and Download a VKr with the VCF Download Tool

Use this path for an offline depot. Run the commands from the VCF Download Tool `bin` directory.

```bash
# List the VKrs available for VCF 9.1.1 in Broadcom's online depot
cd /data/vcf-9.1.1.0-545627-2026-09/vcf-download-tool/bin
./vcf-download-tool artifacts list --depot-download-activation-code-file=/data/downloadactivationcode.txt --vcf-version=9.1.1 --sku=VCF --component=VKR
```

```text
*********Welcome to VCF Download Tool***********

Version: 9.1.1.0.25713929
Validating depot credentials.
Depot credentials are valid.
Downloading product version catalog file.
Successfully downloaded product version catalog file.
Downloading unified release manifest file.
Successfully downloaded unified release manifest file.
--------------------------------------------------------------------------------------------------------------------------------------------------------
ID                                   | Component | Component Full Name               | Version                     | Size*      | Release Date | Type
--------------------------------------------------------------------------------------------------------------------------------------------------------
57165fa7-7b40-56ff-ae50-851e6d63787f | VKR       | VMware vSphere Kubernetes Release | 1.34.2+vmware.2-vkr.2       |   13.1 GiB | 05/12/2026   | INSTALL
186ce13a-5685-5575-b729-82eaf3f7517a | VKR       | VMware vSphere Kubernetes Release | 1.33.13+vmware.2-fips-vkr.4 |   12.7 GiB | 08/14/2026   | INSTALL
e0e0b8fb-9d16-5373-b33d-2a4980a61a3f | VKR       | VMware vSphere Kubernetes Release | 1.34.9+vmware.2-vkr.4       |   13.5 GiB | 08/14/2026   | INSTALL
98a0cce1-129a-547a-9028-d7ac3e37b5a4 | VKR       | VMware vSphere Kubernetes Release | 1.35.6+vmware.2-vkr.3       |    9.7 GiB | 08/14/2026   | INSTALL
aa2f57a3-a077-572c-bb1f-b882d4a85191 | VKR       | VMware vSphere Kubernetes Release | 1.36.2+vmware.2-vkr.3       |   11.6 GiB | 08/14/2026   | INSTALL
0db9221e-a615-51f3-bfc3-3c707853c2d4 | VKR       | VMware vSphere Kubernetes Release | 1.34.11+vmware.2-vkr.3      |   11.3 GiB | 10/23/2026   | INSTALL
adb44788-f3c7-5b37-854a-308151a663a4 | VKR       | VMware vSphere Kubernetes Release | 1.35.8+vmware.2-vkr.3       |   11.3 GiB | 10/23/2026   | INSTALL
f342356e-c1e1-5b81-9062-4bbb0958e7c6 | VKR       | VMware vSphere Kubernetes Release | 1.36.4+vmware.2-vkr.3       |   11.9 GiB | 10/23/2026   | INSTALL
4c2159c4-3c6e-5589-8f54-761e22d9d266 | VKR       | VMware vSphere Kubernetes Release | 1.37.1+vmware.4-vkr.1       |   14.0 GiB | 10/23/2026   | INSTALL
--------------------------------------------------------------------------------------------------------------------------------------------------------
9 elements
* Note: Size does not include the sizes of component OCI images.
--------------------------------------------------------------------------------------------------------------------------------------------------------
```

```bash
# Check that VKr 1.36.4+vmware.2-vkr.3 is in the online depot
./vcf-download-tool artifacts list --depot-download-activation-code-file=/data/downloadactivationcode.txt --vcf-version=9.1.1 --sku=VCF --component=VKR --component-version=1.36.4+vmware.2-vkr.3
```

```text
*********Welcome to VCF Download Tool***********

Version: 9.1.1.0.25713929
Validating depot credentials.
Depot credentials are valid.
Downloading product version catalog file.
Successfully downloaded product version catalog file.
Downloading unified release manifest file.
Successfully downloaded unified release manifest file.
--------------------------------------------------------------------------------------------------------------------------------------------------
ID                                   | Component | Component Full Name               | Version               | Size*      | Release Date | Type
--------------------------------------------------------------------------------------------------------------------------------------------------
f342356e-c1e1-5b81-9062-4bbb0958e7c6 | VKR       | VMware vSphere Kubernetes Release | 1.36.4+vmware.2-vkr.3 |   11.9 GiB | 10/23/2026   | INSTALL
--------------------------------------------------------------------------------------------------------------------------------------------------
1 element
* Note: Size does not include the sizes of component OCI images.
--------------------------------------------------------------------------------------------------------------------------------------------------
```

```bash
# Download VKr 1.36.4+vmware.2-vkr.3 and its metadata into /data/depot
./vcf-download-tool artifacts download --depot-download-activation-code-file=/data/downloadactivationcode.txt --vcf-version=9.1.1 --sku=VCF --component=VKR --component-version=1.36.4+vmware.2-vkr.3 --depot-store=/data/depot
```

```text
*********Welcome to VCF Download Tool***********

Version: 9.1.1.0.25713929
Validating depot credentials.
Depot credentials are valid.
Downloading unified release manifest file.
Successfully downloaded unified release manifest file.
Downloading product version catalog file.
Successfully downloaded product version catalog file.
Artifacts to be downloaded:
--------------------------------------------------------------------------------------------------------------------------------------------------
ID                                   | Component | Component Full Name               | Version               | Size*      | Release Date | Type
--------------------------------------------------------------------------------------------------------------------------------------------------
f342356e-c1e1-5b81-9062-4bbb0958e7c6 | VKR       | VMware vSphere Kubernetes Release | 1.36.4+vmware.2-vkr.3 |   11.9 GiB | 10/23/2026   | INSTALL
--------------------------------------------------------------------------------------------------------------------------------------------------
1 element
* Note: Size does not include the sizes of component OCI images.
--------------------------------------------------------------------------------------------------------------------------------------------------
Validating available free space.
Required disk space: 13229.9, available disk space : 214591.5
Successfully validated available free space.
Starting binaries download.
Download Progress of : photon-5-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 0.5 MB, Average Speed: 1.69 Mbps
Download Progress of : photon-5-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 74.8 MB, Average Speed: 32.19 Mbps
Download Progress of : photon-5-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 235.9 MB, Average Speed: 37.29 Mbps
Download Progress of : photon-5-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 536.9 MB, Average Speed: 37.48 Mbps
Download Progress of : photon-5-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 1144.6 MB, Average Speed: 37.74 Mbps
Download Progress of : photon-5-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 2323.9 MB, Average Speed: 37.28 Mbps
Download Progress of : ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 0.4 MB, Average Speed: 1.33 Mbps
Download Progress of : ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 68.1 MB, Average Speed: 29.91 Mbps
Download Progress of : ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 225.5 MB, Average Speed: 35.93 Mbps
Download Progress of : ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 518.1 MB, Average Speed: 36.28 Mbps
Download Progress of : ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 1129.4 MB, Average Speed: 37.30 Mbps
Download Progress of : ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 2349.9 MB, Average Speed: 37.73 Mbps
Download Progress of : ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 1.1 MB, Average Speed: 2.67 Mbps
Download Progress of : ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 70.4 MB, Average Speed: 29.04 Mbps
Download Progress of : ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 223.1 MB, Average Speed: 34.68 Mbps
Download Progress of : ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 498.6 MB, Average Speed: 34.54 Mbps
Download Progress of : ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 1068.3 MB, Average Speed: 35.10 Mbps
Download Progress of : ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 2166.3 MB, Average Speed: 34.70 Mbps
Download Progress of : ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk : 4270.1 MB, Average Speed: 34.88 Mbps
Successfully downloaded 1 artifacts binaries.
Artifacts Download Summary:
-----------------------------------------------------------------------------------------------------------
Component | Component Full Name               | Version               | Type    | OCI Image Count | Status
-----------------------------------------------------------------------------------------------------------
VKR       | VMware vSphere Kubernetes Release | 1.36.4+vmware.2-vkr.3 | INSTALL | 0               | SUCCESS
-----------------------------------------------------------------------------------------------------------
0 CANCELLED | 1 SUCCESS | 0 FAILED | 0 ALREADY_DOWNLOADED
-----------------------------------------------------------------------------------------------------------
```

```bash
# Verify the downloaded files in the local depot
find /data/depot -type f -ipath '*1.36.4*vmware.2-vkr.3*'
```

```text
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832093-ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3/ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3.cert
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832093-ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3/ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3.mf
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832093-ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3/item.json
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832093-ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3/ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3.ovf
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832093-ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3/ubuntu-2204-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832091-photon-5-amd64-v1.36.4---vmware.2-vkr.3/photon-5-amd64-v1.36.4---vmware.2-vkr.3.cert
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832091-photon-5-amd64-v1.36.4---vmware.2-vkr.3/photon-5-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832091-photon-5-amd64-v1.36.4---vmware.2-vkr.3/item.json
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832091-photon-5-amd64-v1.36.4---vmware.2-vkr.3/photon-5-amd64-v1.36.4---vmware.2-vkr.3.mf
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832091-photon-5-amd64-v1.36.4---vmware.2-vkr.3/photon-5-amd64-v1.36.4---vmware.2-vkr.3.ovf
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832089-ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3/ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3.mf
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832089-ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3/ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3.ovf
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832089-ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3/item.json
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832089-ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3/ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3-disk1.vmdk
/data/depot/PROD-9.1.1/COMP/VKR/ob-25832089-ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3/ubuntu-2404-amd64-v1.36.4---vmware.2-vkr.3.cert
```

Each VKr ships three OS images: Photon 5, Ubuntu 22.04 and Ubuntu 24.04.

### 5.5. Verify the Target VKr on the Supervisor

```bash
# Confirm the target VKr is Ready and Compatible
kubectl config use-context supervisor
kubectl get kubernetesreleases
```

```text
NAME                       VERSION                  READY   COMPATIBLE   DEACTIVATED BY   CREATED
v1.35.6---vmware.2-vkr.3   v1.35.6+vmware.2-vkr.3   True    True                          72m
v1.36.4---vmware.2-vkr.3   v1.36.4+vmware.2-vkr.3   True    True                          2m53s
```

**Check:** `v1.36.4---vmware.2-vkr.3` shows `READY=True` and `COMPATIBLE=True`.

---

## 6. Verify Compatibility and Plan the Upgrade Order

### 6.1. Check the Broadcom Interoperability Matrix

Use the [Broadcom Interoperability Matrix][interop-matrix] to confirm that the target VKS release works with your vCenter and Supervisor version, and with the target VKr.

See [`05-interoperability-result.png`](./screen-captures/05-interoperability-result.png).

### 6.2. Review the VKS Upgrade Planner Sequence

Use the [VKS Upgrade Planner][upgrade-planner] to get the order of steps. The export for this path is [`vks-upgrade-plan-9.1.1.0100_v1.33.13+vmware.1-fips-vsc9.1.1.0100_3.7.0+v1.36_1.35.6.json`](./vks-upgrade-plan-9.1.1.0100_v1.33.13+vmware.1-fips-vsc9.1.1.0100_3.7.0+v1.36_1.35.6.json).

| | vCenter | Supervisor | VKS | VKr |
|-|---------|------------|-----|-----|
| Planner input | 9.1.1.0100 | v1.33.13+vmware.1-fips-vsc9.1.1.0100 | 3.7.0+v1.36 | 1.35.6 |
| Planner target | 9.1.1.0100 | v1.33.13+vmware.1-fips-vsc9.1.1.0100 | 3.8.0+v1.37 | 1.36.4 |

> **Note:** The planner was run with Supervisor `v1.33.13` as input; the lab Supervisor is `v1.34.9`. The vCenter and Supervisor stay unchanged on this path, so the step order is the same.

```mermaid
flowchart LR
    S0["Start<br/>VKS 3.7.0+v1.36<br/>VKr 1.35.6"] -->|"Step 1<br/>Upgrade cluster VKr"| S1["VKS 3.7.0+v1.36<br/>VKr 1.36.4"]
    S1 -->|"Step 2<br/>Upgrade VKS service"| S2["Target<br/>VKS 3.8.0+v1.37<br/>VKr 1.36.4"]

    classDef start fill:#fef7e0,stroke:#f9ab00,color:#000
    classDef mid fill:#e8f0fe,stroke:#1a73e8,color:#000
    classDef done fill:#e6f4ea,stroke:#188038,color:#000
    class S0 start
    class S1 mid
    class S2 done
```

| Step | Action | Rule |
|------|--------|------|
| 1 | Upgrade the workload cluster VKr from 1.35.6 to 1.36.4 | One minor version at a time; no minor skips. |
| 2 | Upgrade the VKS Supervisor Service from 3.7.0+v1.36 to 3.8.0+v1.37 | Upgrades VKS to the requested target version. |

---

## 7. Upgrade the Workload Cluster VKr from 1.35.6 to 1.36.4

### 7.1. Review the Pre-upgrade Checks

| Pre-upgrade check | Required result |
|-------------------|-----------------|
| Current version | The cluster topology version matches the source version. |
| Cluster state | The cluster is active, with no pause or deletion in progress. |
| Reconciliation | `status.observedGeneration` equals `metadata.generation`. |
| Cluster health | Phase is `Provisioned` and `Available=True`. |
| Control plane | At least one replica is desired. All desired replicas are available and up to date. |
| Workers | At least one replica is desired. All desired replicas are available and up to date. |
| Upgrade offered | `UpdatesAvailable=True` and its message lists the exact target version. |
| Target VKr | The release matches the target and reports `Ready=True` and `Compatible=True`. |
| Patch safeguard | At patch time, `resourceVersion` still matches the revision checked above. |

The last check applies to [`03-upgrade-vks-cluster-vkr.sh`](./dev-cluster-01/03-upgrade-vks-cluster-vkr.sh); it guards against a change between the check and the patch.

### 7.2. Select the Supervisor Context

```bash
# Set the target cluster
CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01

# Refresh the login and select the Supervisor context
vcf context refresh ${CONTEXT_NAME} >/dev/null 2>&1
kubectl config use-context ${CONTEXT_NAME}
```

### 7.3. Check the Current Cluster Version and Health

```bash
# Show the cluster summary
kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} get cluster ${CLUSTER_NAME}
```

```text
NAME             CLUSTERCLASS             AVAILABLE   CP DESIRED   CP AVAILABLE   CP UP-TO-DATE   W DESIRED   W AVAILABLE   W UP-TO-DATE   PHASE         AGE   VERSION
dev-cluster-01   builtin-generic-v3.7.0   True        3            3              3               3           3             3              Provisioned   13h   v1.35.6+vmware.2
```

```bash
# Show the cluster conditions, including UpdatesAvailable
kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} describe cluster ${CLUSTER_NAME}
```

```text
        Message:               [v1.36.4+vmware.2-vkr.3]
        Status:                True
        Type:                  UpdatesAvailable
  Failure Domains:
```

```bash
# Print only the Ready, Available and UpdatesAvailable conditions
kubectl -n ${CLUSTER_NAMESPACE} get cluster ${CLUSTER_NAME} -o json |
  jq -r '.status.conditions[]? |
    select(.type == "Ready" or .type == "Available" or .type == "UpdatesAvailable") |
    "\(.type)=\(.status) \(.message // "")"'
```

```text
UpdatesAvailable=True [v1.36.4+vmware.2-vkr.3]
```

### 7.4. Confirm Eligibility for the Target VKr

`dev-cluster-01` is healthy and lists `v1.36.4+vmware.2-vkr.3` as an available upgrade.

| Check | Result |
|-------|--------|
| Cluster | dev-cluster-01 |
| ClusterClass | builtin-generic-v3.7.0 |
| Current version | v1.35.6+vmware.2 |
| Cluster health | AVAILABLE=True, PHASE=Provisioned |
| Control plane | 3 desired, 3 available, 3 up to date |
| Worker nodes | 3 desired, 3 available, 3 up to date |
| Upgrade eligibility | UpdatesAvailable=True |
| Target release | v1.36.4+vmware.2-vkr.3 is offered as an upgrade |

### 7.5. Start the Rolling Upgrade

Change `spec.topology.version` to the full VKr string. Use **one** of these methods.

```bash
# Option A: patch the cluster version
kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} patch cluster ${CLUSTER_NAME} --type=json \
  -p='[{"op":"replace","path":"/spec/topology/version","value":"v1.36.4+vmware.2-vkr.3"}]'
```

```bash
# Option B: edit the cluster manifest
kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} edit cluster ${CLUSTER_NAME}
```

```yaml
spec:
  topology:
    version: v1.36.4+vmware.2-vkr.3
```

VKS then replaces the machines one at a time: control plane first, then workers.

```mermaid
sequenceDiagram
    participant Op as Operator
    participant SV as Supervisor (Cluster API)
    participant CP as Control plane nodes
    participant W as Worker nodes
    Op->>SV: Patch spec.topology.version to v1.36.4
    SV->>CP: Create a new node, drain and delete an old one (x3)
    CP-->>SV: All control plane nodes on v1.36.4
    SV->>W: Create a new node, drain and delete an old one (x3)
    W-->>SV: All workers on v1.36.4
    SV-->>Op: Cluster Provisioned, Available=True
```

Watch the rollout with [`04-check-vks-cluster-upgrade-status.sh`](./dev-cluster-01/04-check-vks-cluster-upgrade-status.sh).

### 7.6. Verify the Cluster and Machine Versions

```bash
# Show the cluster version after the rollout
kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} get cluster ${CLUSTER_NAME}
```

```text
NAME             CLUSTERCLASS             AVAILABLE   CP DESIRED   CP AVAILABLE   CP UP-TO-DATE   W DESIRED   W AVAILABLE   W UP-TO-DATE   PHASE         AGE   VERSION
dev-cluster-01   builtin-generic-v3.7.0   True        3            3              3               3           3             3              Provisioned   15h   v1.36.4+vmware.2
```

```bash
# Check the version of every control plane and worker machine
kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} get machines -l "cluster.x-k8s.io/cluster-name=${CLUSTER_NAME}"
```

```text
NAME                                                   CLUSTER          NODE NAME                                              FAILURE DOMAIN   READY   AVAILABLE   UP-TO-DATE   PHASE     AGE   VERSION
dev-cluster-01-dev-cluster-01-np01-2k4rv-s8vtp-49mtk   dev-cluster-01   dev-cluster-01-dev-cluster-01-np01-2k4rv-s8vtp-49mtk   lab-zone-01      True    True        True         Running   36m   v1.36.4+vmware.2
dev-cluster-01-dev-cluster-01-np01-2k4rv-s8vtp-9zwvt   dev-cluster-01   dev-cluster-01-dev-cluster-01-np01-2k4rv-s8vtp-9zwvt   lab-zone-01      True    True        True         Running   43m   v1.36.4+vmware.2
dev-cluster-01-dev-cluster-01-np01-2k4rv-s8vtp-zd8mv   dev-cluster-01   dev-cluster-01-dev-cluster-01-np01-2k4rv-s8vtp-zd8mv   lab-zone-01      True    True        True         Running   38m   v1.36.4+vmware.2
dev-cluster-01-qwwj6-229s8                             dev-cluster-01   dev-cluster-01-qwwj6-229s8                             lab-zone-01      True    True        True         Running   46m   v1.36.4+vmware.2
dev-cluster-01-qwwj6-7n7n9                             dev-cluster-01   dev-cluster-01-qwwj6-7n7n9                             lab-zone-01      True    True        True         Running   52m   v1.36.4+vmware.2
dev-cluster-01-qwwj6-c2fb6                             dev-cluster-01   dev-cluster-01-qwwj6-c2fb6                             lab-zone-01      True    True        True         Running   48m   v1.36.4+vmware.2
```

**Check:** the cluster shows `v1.36.4+vmware.2`, and all six machines are `Running`, `Ready` and up to date on `v1.36.4+vmware.2`.

---

## 8. Upgrade the VKS Supervisor Service from 3.7.0 to 3.8.0

### 8.1. Select the VKS 3.8.0 Package

1. Go to **Broadcom Support Portal → My Downloads → vSphere Supervisor Services → vSphere Kubernetes Service → 3.8.0+v1.37**.
2. Download the manifest that matches your registry ([Section 5.1](#51-find-vks-packages-in-the-broadcom-support-portal)):

| Registry | Manifest |
|----------|----------|
| VCF Software Depot | `vsphere-kubernetes-service-3.8.0+v1.37.yaml`. For an offline depot, upload the matching `SUPERVISOR_SERVICE_VKS` artifacts first. |
| Broadcom public registry | `vsphere-kubernetes-service-legacy-3.8.0+v1.37.yaml` |

The lab uses the legacy manifest.

### 8.2. Register the Service Version

1. Go to **Supervisor Management → Services → Kubernetes Service → Actions → Add New Version**.
2. Select **Upload** and choose `vsphere-kubernetes-service-legacy-3.8.0+v1.37.yaml`.

**Check:** version `3.8.0+v1.37` appears under the Kubernetes Service.

### 8.3. Install the New Version on the Supervisor

1. Go to **Supervisor Management → Services → Kubernetes Service → Actions → Manage Service**.
2. Select **Install Version** and pick `3.8.0+v1.37` from the list.
3. Select the Supervisor **lab-supervisor** and finish the wizard.

Watch the upgrade with [`06-check-vks-service-upgrade-status.sh`](./dev-cluster-01/06-check-vks-service-upgrade-status.sh).

### 8.4. Verify the Installed Version and Reconciliation Status

```bash
# Refresh the login and select the Supervisor context
CONTEXT_NAME=supervisor
vcf context refresh ${CONTEXT_NAME}
vcf context use ${CONTEXT_NAME}

# List all Supervisor Service package installs
kubectl get pkgi -n vmware-system-supervisor-services
```

```text
NAME                            PACKAGE NAME                            PACKAGE VERSION           DESCRIPTION           AGE   PAUSED
kube-state-metrics              kube-state-metrics.vsphere.vmware.com   2.19.0-25482813           Reconcile succeeded   18h
svc-cci-ns.vmware.com           cci-ns.vmware.com                       9.1.2-embedded+fe6ddfd1   Reconcile succeeded   18h
svc-tkg.vsphere.vmware.com      tkg.vsphere.vmware.com                  3.8.0+v1.37               Reconcile succeeded   18h
svc-velero.vsphere.vmware.com   velero.vsphere.vmware.com               1.9.0-embedded+25647146   Reconcile succeeded   18h
```

```bash
# Show only the VKS package install
kubectl --context ${CONTEXT_NAME} -n vmware-system-supervisor-services get pkgi svc-tkg.vsphere.vmware.com
```

```text
NAME                         PACKAGE NAME             PACKAGE VERSION   DESCRIPTION           AGE   PAUSED
svc-tkg.vsphere.vmware.com   tkg.vsphere.vmware.com   3.8.0+v1.37       Reconcile succeeded   18h
```

**Check:** `svc-tkg.vsphere.vmware.com` shows `3.8.0+v1.37` and `Reconcile succeeded`.

---

## 9. Check ClusterClass Availability and Assignment

A **ClusterClass** defines how a cluster is built, configured and upgraded: control plane, workers, VM classes, Kubernetes version, networking and storage. Each VKS release adds its own ClusterClass.

With **auto-rebasing** enabled, VKS moves the cluster to the newest compatible ClusterClass and converts the cluster variables. See [Auto-Rebasing of VKS Clusters][auto-rebase].

### 9.1. List Available ClusterClasses

```bash
# List the public ClusterClasses
kubectl get clusterclass -n vmware-system-vks-public
```

```text
NAME                     VARIABLES READY   AGE
builtin-generic-v3.4.0   True              18h
builtin-generic-v3.5.0   True              18h
builtin-generic-v3.6.0   True              18h
builtin-generic-v3.7.0   True              18h
builtin-generic-v3.8.0   True              20m
```

`builtin-generic-v3.8.0` arrived with VKS 3.8.0.

### 9.2. Identify the ClusterClass Assigned to the Cluster

```bash
# Print the ClusterClass and Kubernetes version (jsonpath)
kubectl get cluster ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE} \
  -o jsonpath='ClusterClass      : {.spec.topology.classRef.name}{"\n"}Class Namespace  : {.spec.topology.classRef.namespace}{"\n"}Kubernetes Version: {.spec.topology.version}{"\n"}'
```

Before the VKr upgrade:

```text
ClusterClass      : builtin-generic-v3.7.0
Class Namespace  : vmware-system-vks-public
Kubernetes Version: v1.35.6+vmware.2
```

```bash
# Print the same fields with jq, with fallbacks for older API fields
kubectl get cluster ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE} -o json | jq -r '
    "ClusterClass       : \(.spec.topology.classRef.name // .spec.topology.class // "N/A")",
    "Class Namespace    : \(.spec.topology.classRef.namespace // .spec.topology.classNamespace // .metadata.namespace)",
    "Kubernetes Version : \(.spec.topology.version)"
  '
```

After the VKr upgrade, before the VKS upgrade:

```text
ClusterClass      : builtin-generic-v3.7.0
Class Namespace  : vmware-system-vks-public
Kubernetes Version: v1.36.4+vmware.2
```

After the VKS upgrade, auto-rebasing moved the cluster:

```text
Warning: ClusterClass builtin-generic-v3.7.0 updated to the newest compatible ClusterClass builtin-generic-v3.8.0
```

```mermaid
stateDiagram-v2
    direction LR
    A: v3.7.0 / v1.35.6
    B: v3.7.0 / v1.36.4
    C: v3.8.0 / v1.36.4
    [*] --> A
    A --> B: VKr upgrade
    B --> C: VKS 3.8.0 + auto-rebase
    C --> [*]
```

---

## 10. Verify VKS Add-on Repository Versions

The **VKS Add-on framework** installs and manages optional software inside a cluster. Each VKS release brings its own add-on repository.

```bash
# List the installed add-on repositories with the VCF CLI
vcf addon repository-install list
```

```text
  NAME                                            NAMESPACE                 ADDONREPOSITORY                     READY
  default-addon-repo-install-3.7.0-20260618       vmware-system-vks-public  builtin-addonrepository-3.7.0       True
  default-addon-repo-install-3.8.0-20261021       vmware-system-vks-public  builtin-addonrepository-3.8.0       True
  default-helm-addon-repo-install-3.8.0-20261021  vmware-system-vks-public  builtin-helm-addonrepository-3.8.0  True
```

```bash
# List the same repositories with kubectl
kubectl get addonrepositoryinstall -n vmware-system-vks-public
```

```text
NAME                                             ADDONREPOSITORY                      VERSION          READY   TARGETREPOSITORY            AGE
default-addon-repo-install-3.7.0-20260618        builtin-addonrepository-3.7.0        3.7.0+20260618   True    vks-addons-3.7.0-20260618   19h
default-addon-repo-install-3.8.0-20261021        builtin-addonrepository-3.8.0        3.8.0+20261021   True    vks-addons-3.8.0-20261021   21m
default-helm-addon-repo-install-3.8.0-20261021   builtin-helm-addonrepository-3.8.0   3.8.0+20261021   True    vks-addons-3.8.0-20261021   21m
```

**Check:** the `3.8.0+20261021` repositories, including the new Helm repository, show `READY=True`. The `3.7.0` repository stays in place. See [Creating and Updating AddonRepositoryInstalls][addon-repo].

---

## 11. Upgrade with Scripts

Each cluster folder holds the same set of scripts; the folder picks the cluster. Run them in order from the cluster folder, for example `cd dev-cluster-01 && bash ./03-upgrade-vks-cluster-vkr.sh`.

| Script | What it does |
|--------|--------------|
| [`01-create-supervisor-context.sh`](./dev-cluster-01/01-create-supervisor-context.sh) | Creates or replaces the `supervisor` context with the Supervisor API certificate, selects it and lists the Supervisor nodes. |
| [`02-create-vks-cluster-context.sh`](./dev-cluster-01/02-create-vks-cluster-context.sh) | Creates or replaces the cluster context, selects it and lists the workload nodes. |
| [`03-upgrade-vks-cluster-vkr.sh`](./dev-cluster-01/03-upgrade-vks-cluster-vkr.sh) | Runs the checks in [Section 7.1](#71-review-the-pre-upgrade-checks), then patches the cluster from `v1.35.6+vmware.2` to `v1.36.4+vmware.2-vkr.3` and exits. |
| [`04-check-vks-cluster-upgrade-status.sh`](./dev-cluster-01/04-check-vks-cluster-upgrade-status.sh) | Checks the rollout every 30 seconds. Shows node name, role, readiness and Kubernetes version, then the final cluster health. |
| [`05-upgrade-vks-service.sh`](./dev-cluster-01/05-upgrade-vks-service.sh) | Registers and activates VKS `3.8.0+v1.37` if needed, checks compatibility and submits the upgrade with the existing configuration. |
| [`06-check-vks-service-upgrade-status.sh`](./dev-cluster-01/06-check-vks-service-upgrade-status.sh) | Takes a one-time VKS health snapshot: requested and installed versions, reconciliation status, and counts of package installs, deployments, DaemonSets and pods. |
| [`91-document-supervisor-services.sh`](./dev-cluster-01/91-document-supervisor-services.sh) | Inventories Supervisor Services, versions, installs and workloads. Saves the report to `output-YYYY-MM-DD/91-document-supervisor-services.txt`. |

```mermaid
flowchart LR
    S1["01 Supervisor<br/>context"] --> S2["02 Cluster<br/>context"]
    S2 --> S3["03 Upgrade<br/>VKr"]
    S3 --> S4["04 Watch<br/>rollout"]
    S4 --> S5["05 Upgrade<br/>VKS service"]
    S5 --> S6["06 VKS health<br/>snapshot"]
    S6 --> S9["91 As-built<br/>report"]

    classDef ctx fill:#e8f0fe,stroke:#1a73e8,color:#000
    classDef change fill:#fce8e6,stroke:#d93025,color:#000
    classDef verify fill:#e6f4ea,stroke:#188038,color:#000
    class S1,S2 ctx
    class S3,S5 change
    class S4,S6,S9 verify
```

> **Note:** The VKS service is shared by the whole Supervisor. Run `05-upgrade-vks-service.sh` once, after **every** cluster is on the new VKr.

As-built reports: [DEV](./dev-cluster-01/output-2026-12-01/91-document-supervisor-services.txt) · [QA](./qa-cluster-02/output-2026-12-01/91-document-supervisor-services.txt).

---

## 12. Deployment Screenshot Index

| Step | Page | Screenshot |
|------|------|------------|
| 01 | Content library settings – no depot | [01-kubernetes-service-content-library-no-depot.png](./screen-captures/01-kubernetes-service-content-library-no-depot.png) |
| 02 | Content library settings – no depot | [02-kubernetes-service-content-library-no-depot.png](./screen-captures/02-kubernetes-service-content-library-no-depot.png) |
| 03 | Content library settings – VCF Software Depot | [03-kubernetes-service-content-library-depot.png](./screen-captures/03-kubernetes-service-content-library-depot.png) |
| 04 | Content library settings – VCF Software Depot | [04-kubernetes-service-content-library-depot.png](./screen-captures/04-kubernetes-service-content-library-depot.png) |
| 05 | Interoperability Matrix result | [05-interoperability-result.png](./screen-captures/05-interoperability-result.png) |
| 06 | VKS Upgrade Planner | [06-vks-upgrade-planner.png](./screen-captures/06-vks-upgrade-planner.png) |
| 07 | VKS Upgrade Planner | [07-vks-upgrade-panner.png](./screen-captures/07-vks-upgrade-panner.png) |
| 08 | Upgrade plan | [08-upgrade-plan.png](./screen-captures/08-upgrade-plan.png) |

---

## 13. References

**Planning and compatibility**

- [Broadcom Interoperability Matrix][interop-matrix]
- [VKS Upgrade Planner][upgrade-planner]
- [VMware vSphere Kubernetes Service 3.8: Advancing AI and Modern Workloads in Private Cloud][vks-38-blog]

**Upgrade procedures**

- [KB 455622 – How to Upgrade the vSphere Kubernetes Service (VKS) Version and Verify Compatibility][kb-455622]
- [Update a v1beta1/v1beta2 VKS Cluster by Editing the VKr Version][update-vkr]
- [Auto-Rebasing of VKS Clusters][auto-rebase]
- [Updating the vSphere Supervisor Environment][update-env]
- [Update the Supervisor][update-supervisor]
- [Deploy VKS in Air-Gapped Environments with VCF or VMware vSphere Foundation 9.1.1 and Later][airgap]

**Add-ons**

- [Creating and Updating AddonRepositoryInstalls][addon-repo]
- [Create a New AddonRepository Install Version for VKS 3.7 and Later][addon-repo-37]

**Troubleshooting**

- [KB 439327 – Newer VKS Versions Not Listed in the VKS Upgrade UI in vCenter][kb-439327]
- [KB 442742 – VKS and Other Supervisor Services Fail to Reconcile with Image Depot "depot.kube-system.svc"][kb-442742]
- [KB 460405 – Helm-Based Add-ons Fail to Install When External Access Requires an HTTPS Proxy][kb-460405]

[interop-matrix]: https://interopmatrix.broadcom.com/Interoperability?col=820,18034,18430,18431,18448,18667,18589,18562,19031,19029,19027,19025&row=2,%261794,&isHidePatch=false&isHideLegacyReleases=false
[upgrade-planner]: https://vmware.github.io/vcf-upgrade-planner/vks-upgrade-planner.html
[vks-38-blog]: https://blogs.vmware.com/cloud-foundation/2026/11/02/vks-3-8-advancing-ai-modern-workloads-private-cloud
[kb-455622]: https://knowledge.broadcom.com/external/article/455622/how-to-upgrade-the-vsphere-kubernetes-se.html
[update-vkr]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/managing-vsphere-kuberenetes-service-clusters-and-workloads/updating-tkg-service-clusters/updating-a-v1beta1-vks-cluster-by-editing-the-vkr-version.html
[auto-rebase]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/managing-vsphere-kuberenetes-service-clusters-and-workloads/provisioning-tkg-service-clusters/using-the-cluster-v1beta1-api/using-the-versioned-clusterclass/auto-rebasing-of-vks-clusters.html
[update-env]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/updating-vsphere-supervisor/updating-the-vsphere-with-tanzu-environment.html
[update-supervisor]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/updating-vsphere-supervisor/updating-the-vsphere-with-tanzu-environment/update-the-supervisor-kubernetes-version.html
[airgap]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/deploy-vks-in-airgapped-environments.html
[addon-repo]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/managing-vsphere-kuberenetes-service-clusters-and-workloads/managing-add-ons-in-vks-clusters/creating-and-updating-addonrepositoryinstalls.html
[addon-repo-37]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/managing-vsphere-kuberenetes-service-clusters-and-workloads/managing-add-ons-in-vks-clusters/creating-and-updating-addonrepositoryinstalls/create-a-new-addonrepository-install-version-for-vks-37-and-later.html
[kb-439327]: https://knowledge.broadcom.com/external/article/439327
[kb-442742]: https://knowledge.broadcom.com/external/article/442742
[kb-460405]: https://knowledge.broadcom.com/external/article/460405
