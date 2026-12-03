<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-11-30"
description: Create DEV and QA VKS clusters on a VCF 9.1.1 Supervisor with kubectl and YAML, Bash, PowerShell or CMD scripts, or Terraform, then connect to their workload Kubernetes APIs.
keywords: VCF 9.1.1, VKS, vSphere Kubernetes Service, Supervisor, Cluster API, ClusterClass, kubectl, VCF CLI, Terraform
lang: en
-->

# Create VKS Clusters

This guide shows how to create **DEV and QA VKS clusters** in vSphere Namespaces on an existing **Supervisor** in VMware Cloud Foundation (VCF) 9.1.1. Each cluster is a Cluster API **`Cluster`** resource with **three control-plane nodes** and **three workers**, and you connect to it through its own **workload Kubernetes context**.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. The VKS cluster is where you deploy the applications in the projects that follow.

## Project Overview

**Deployment objective:** Create two VKS clusters, `dev-cluster-01` in `dev-namespace` and `qa-cluster-02` in `qa-namespace`, and create a workload context for each. These clusters are the Kubernetes platform for the application projects later in the series.

**Project scope:** Three ways to reach the same configuration (kubectl with a YAML manifest, Bash/PowerShell/CMD scripts or Terraform), backed by step-by-step procedures, example manifests, validation checks and as-built reports.

| What | Where |
|------|-------|
| **Manual steps** – apply a reviewed Cluster manifest with kubectl, then check it in the vSphere Client | This guide + [`create-dev-cluster-01.yaml`](./dev-cluster-01/deployment-files/create-dev-cluster-01.yaml) · [`create-qa-cluster-02.yaml`](./qa-cluster-02/deployment-files/create-qa-cluster-02.yaml) |
| **Scripts** – create the Supervisor context, create and delete the cluster, and create the workload context with Bash, PowerShell or Windows CMD | [`dev-cluster-01/`](./dev-cluster-01/) · [`qa-cluster-02/`](./qa-cluster-02/) |
| **Terraform** – the same cluster as Infrastructure as Code, one root per cluster | [`dev-cluster-01/terraform-create-vks-cluster/`](./dev-cluster-01/terraform-create-vks-cluster/) · [`qa-cluster-02/terraform-create-vks-cluster/`](./qa-cluster-02/terraform-create-vks-cluster/) |
| **Reporting scripts** – as-built configuration, IP and troubleshooting reports of each cluster | [`91-document-vks-cluster.sh`](./dev-cluster-01/91-document-vks-cluster.sh) · [`92-document-vks-cluster-ip.sh`](./dev-cluster-01/92-document-vks-cluster-ip.sh) · [`93-troubleshoot-vks-deployment.sh`](./dev-cluster-01/93-troubleshoot-vks-deployment.sh) |
| **Screenshots and reports** – vSphere Client views, saved reports and Terraform transcripts | [Screenshots and As-Built Reports](#11-screenshots-and-as-built-reports) |

DEV is the worked example in this guide. QA uses the same steps and file names from `qa-cluster-02/`, with its own namespace, cluster name, context and Terraform state.

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Prerequisites](#2-prerequisites)
3. [VKS Provisioning Workflow](#3-vks-provisioning-workflow)
4. [Cluster Settings](#4-cluster-settings)
5. [Create a VKS Cluster with kubectl](#5-create-a-vks-cluster-with-kubectl)
6. [Create a VKS Cluster with Scripts](#6-create-a-vks-cluster-with-scripts)
7. [Create a VKS Cluster with Terraform](#7-create-a-vks-cluster-with-terraform)
8. [Verify the Cluster](#8-verify-the-cluster)
9. [Remove a VKS Cluster](#9-remove-a-vks-cluster)
10. [Troubleshooting](#10-troubleshooting)
11. [Screenshots and As-Built Reports](#11-screenshots-and-as-built-reports)
12. [References](#12-references)

---

## 1. Reference Environment

The lab values below come from the manifests, scripts and reports in this project.

| Component | Value |
|-----------|-------|
| VMware Cloud Foundation | 9.1.1.0-545627-2026-09 |
| Cluster API | `cluster.x-k8s.io/v1beta2` |
| ClusterClass | `builtin-generic-v3.7.0` in `vmware-system-vks-public` |
| VKS release | `v1.35.6---vmware.2-vkr.3` |
| Node OS / CNI | Photon / Antrea |
| Supervisor endpoint | `192.168.208.4` (set in the context scripts) |

| Target | Supervisor namespace | VKS cluster | Workload context | Workload API (2026-11-30) |
|--------|----------------------|-------------|------------------|---------------------------|
| DEV | `dev-namespace` | `dev-cluster-01` | `dev-cluster-01:dev-cluster-01` | `https://192.168.208.8:6443` |
| QA | `qa-namespace` | `qa-cluster-02` | `qa-cluster-02:qa-cluster-02` | `https://192.168.208.9:6443` |

> **Note:** These are lab values. Check the available releases, ClusterClasses and namespace capacity on your own Supervisor first.

---

## 2. Prerequisites

| Requirement | Details |
|-------------|---------|
| Supervisor | Enabled Supervisor with VKS serving `cluster.x-k8s.io/v1beta2`. See [Enable a Supervisor](../10-enable-supervisor-with-distributed-nsx-vpc/Readme.md). |
| vSphere Namespaces | `dev-namespace` and `qa-namespace`, with the VM class, storage policy and quota for six VMs each. See [Create vSphere Namespaces](../43-create-vsphere-namespace/Readme.md). |
| Operator rights | Create, read, update and delete `Cluster` resources in the namespace, and access to the new cluster. `VIEW` alone is not enough. |
| CLI tools | VCF CLI with its Kubernetes plugins and a compatible kubectl. See [Install VCF CLI and kubectl](../41-install-vcf-cli-kubectl/Readme.md). |
| Supervisor context | A context named `supervisor`. See [Create the VKS Context](../42-create-vks-context/Readme.md). |
| Bash scripts | Bash and OpenSSL (to fetch the Supervisor certificate). Reports also need jq. |
| PowerShell scripts | PowerShell **7.0+** (`pwsh`). Uses .NET for the certificate, no OpenSSL. |
| CMD scripts | `cmd.exe` with VCF CLI and kubectl in `PATH`. Skips TLS verification. |
| Terraform | Terraform **1.5.0+**, providers `hashicorp/kubernetes ~> 3.0` and `hashicorp/local ~> 2.5`. |
| Connectivity | Access to the Supervisor API and the workload cluster APIs. |

> **Note:** Pick **one** method per cluster. All methods target the same cluster names.

---

## 3. VKS Provisioning Workflow

You submit a `Cluster` resource to the Supervisor. VKS turns it into control-plane and worker VMs. When the cluster is available, you connect to its own Kubernetes API.

```mermaid
flowchart TB
    CLIENT["Workstation<br/>kubectl, scripts or Terraform<br/>(5, 6, 7)"]
    subgraph SUPERVISOR["Supervisor"]
        CLUSTER["Cluster resource<br/>dev-namespace or qa-namespace"]
        VKS["VKS reconciliation"]
        CLUSTER --> VKS
    end
    subgraph WORKLOAD["VKS workload cluster"]
        NODES["Three control-plane VMs<br/>Three worker VMs"]
        API["Workload Kubernetes API<br/>(8)"]
    end
    CLIENT -->|"Submit desired configuration"| CLUSTER
    VKS -->|"Provision"| NODES
    CLIENT -->|"Query nodes and pods"| API
    classDef platform fill:#e8f1fb,stroke:#245780,color:#142c40
    classDef workload fill:#e8f5ed,stroke:#287447,color:#173d28
    class CLUSTER,VKS platform
    class NODES,API workload
```

Use the `supervisor` context to create, change and delete clusters. Use the workload context (`dev-cluster-01:dev-cluster-01`) for nodes, pods and applications.

---

## 4. Cluster Settings

### 4.1. Cluster Specification

The manifests, the scripts' embedded YAML and the Terraform inputs all use these values.

| Setting | DEV | QA |
|---------|-----|----|
| Namespace / cluster | `dev-namespace` / `dev-cluster-01` | `qa-namespace` / `qa-cluster-02` |
| ClusterClass | `builtin-generic-v3.7.0` (`vmware-system-vks-public`) | Same |
| Kubernetes release | `v1.35.6---vmware.2-vkr.3` | Same |
| VM class / OS | `best-effort-medium` / Photon | Same |
| Storage class | `vsan-default-storage-policy` | Same |
| Control-plane / worker replicas | `3` / `3` | Same |
| Worker pool | `dev-cluster-01-np01` | `qa-cluster-02-np01` |
| Worker containerd volume | `30Gi` at `/var/lib/containerd` | Same |
| Pod / service CIDR | `10.95.0.0/16` / `10.96.0.0/12` | Same |
| CNI / service domain | Antrea / `cluster.local` | Same |
| Certificate rotation | Enabled, 90-day renewal window | Same |
| Pod Security | Restricted audit; privileged enforce and warn | Same |

The pod and service ranges must not overlap Supervisor workload networks or load balancer ranges. VKS clusters may reuse them. See the [default Cluster example][default-cluster].

### 4.2. Script Settings

Each script holds its settings at the top of the file. Replace the lab values with your own. Keep credentials local; do not commit them.

| Setting | Purpose |
|---------|---------|
| `SUPERVISOR_API_ENDPOINT` | Supervisor address for both Supervisor and workload logins. |
| `VCF_CLI_VSPHERE_USERNAME`, `VCF_CLI_VSPHERE_PASSWORD` | Credentials for the VCF CLI. |
| `CONTEXT_NAME` | Supervisor context name; default `supervisor`. |
| `CLUSTER01_NAMESPACE`, `CLUSTER01_NAME`, `CLUSTER01_MANIFEST` | Namespace, cluster name and generated manifest used to create and delete the cluster. |
| `CLUSTER_NAMESPACE`, `CLUSTER_NAME` | Target of the workload context scripts. |
| `DEPLOYMENT_FILES` | Folder for generated manifests: `deployment-files`. |
| `REQUEST_TIMEOUT`, `WAIT_TIMEOUT` | 30-second request timeout and 1,800-second wait for create or delete. |

The creation scripts write their manifest from YAML embedded in the script. To change the cluster for good, edit that YAML. For the manual path, edit the manifest in `deployment-files/`.

---

## 5. Create a VKS Cluster with kubectl

These steps create `dev-cluster-01`. Run them from this folder. For QA, use `qa-namespace`, `qa-cluster-02` and its manifest.

### 5.1. Select the Supervisor Context

```bash
# Refresh the Supervisor login
vcf context refresh supervisor

# Select the Supervisor context and confirm it
kubectl config use-context supervisor
kubectl config current-context
```

**Check:** The current context is `supervisor`. If it does not exist, run [`01-create-supervisor-context.sh`](./dev-cluster-01/01-create-supervisor-context.sh) first.

### 5.2. Check the Namespace, Release and ClusterClass

```bash
# Show namespace storage and quotas
kubectl describe namespace dev-namespace

# List the VM classes in the namespace
kubectl -n dev-namespace get virtualmachineclass

# List Kubernetes releases (use one that is Ready and Compatible)
kubectl get kr

# List the ClusterClasses
kubectl -n vmware-system-vks-public get clusterclass
```

**Check:** `best-effort-medium`, the storage class, `v1.35.6---vmware.2-vkr.3` and `builtin-generic-v3.7.0` are all present. See the [kubectl provisioning workflow][yaml-workflow].

### 5.3. Apply the Manifest

Review [`create-dev-cluster-01.yaml`](./dev-cluster-01/deployment-files/create-dev-cluster-01.yaml), then apply it.

```bash
# Submit the DEV Cluster manifest
kubectl -n dev-namespace apply -f dev-cluster-01/deployment-files/create-dev-cluster-01.yaml

# Wait up to 30 minutes for the cluster to become available
kubectl -n dev-namespace wait cluster/dev-cluster-01 --for=condition=Available=True --timeout=1800s
```

**Check:** The wait ends with `condition met`. `apply` also updates an existing cluster, so review release and sizing changes before you rerun it.

### 5.4. Create the Workload Context

Run the context script for your platform from `dev-cluster-01/`: [`04`](./dev-cluster-01/04-create-vks-cluster-context.sh) (Bash), [`14`](./dev-cluster-01/14-create-vks-cluster-context.ps1) (PowerShell) or [`24`](./dev-cluster-01/24-create-vks-cluster-context.bat) (CMD). Then go to [Verify the Cluster](#8-verify-the-cluster).

---

## 6. Create a VKS Cluster with Scripts

Run three scripts in order: **Supervisor context → create cluster → workload context**. Each script works from its own folder.

```bash
# Enter the DEV folder (use qa-cluster-02 for QA)
cd dev-cluster-01
```

| Step | Bash | PowerShell 7 | Windows CMD |
|------|------|--------------|-------------|
| 1. Supervisor context | [`01-create-supervisor-context.sh`](./dev-cluster-01/01-create-supervisor-context.sh) | [`11-create-supervisor-context.ps1`](./dev-cluster-01/11-create-supervisor-context.ps1) | [`21-create-supervisor-context.bat`](./dev-cluster-01/21-create-supervisor-context.bat) |
| 2. Create the cluster and wait | [`02-create-vks-cluster.sh`](./dev-cluster-01/02-create-vks-cluster.sh) | [`12-create-vks-cluster.ps1`](./dev-cluster-01/12-create-vks-cluster.ps1) | [`22-create-vks-cluster.bat`](./dev-cluster-01/22-create-vks-cluster.bat) |
| 3. Workload context | [`04-create-vks-cluster-context.sh`](./dev-cluster-01/04-create-vks-cluster-context.sh) | [`14-create-vks-cluster-context.ps1`](./dev-cluster-01/14-create-vks-cluster-context.ps1) | [`24-create-vks-cluster-context.bat`](./dev-cluster-01/24-create-vks-cluster-context.bat) |
| Run as | `bash ./02-create-vks-cluster.sh` | `pwsh -File ./12-create-vks-cluster.ps1` | `22-create-vks-cluster.bat` |

What the scripts do:

- **Context scripts** recreate the named context, select it and list the nodes. Bash and PowerShell fetch the Supervisor certificate and pass it with `--ca-certificate`. CMD uses `--insecure-skip-tls-verify`.
- **Creation scripts** refresh the `supervisor` login, write the manifest to `deployment-files/`, apply it and wait up to 30 minutes for `Available=True`. Each run overwrites the manifest.

> **Note:** Bash stops on the first error. PowerShell and CMD do not check every command's exit code, so read the output and check the cluster state before you continue.

---

## 7. Create a VKS Cluster with Terraform

Each cluster has its own root and state: [`dev-cluster-01/terraform-create-vks-cluster/`](./dev-cluster-01/terraform-create-vks-cluster/) and [`qa-cluster-02/terraform-create-vks-cluster/`](./qa-cluster-02/terraform-create-vks-cluster/). Each root manages two resources:

| Resource | What it is |
|----------|------------|
| `kubernetes_manifest.cluster` | The `Cluster` on the Supervisor. Waits for `Available=True`. |
| `local_file.cluster_manifest` | A copy of the YAML in the root's `deployment-files/`. |

| File | Purpose |
|------|---------|
| [`providers.tf`](./dev-cluster-01/terraform-create-vks-cluster/providers.tf) | Version constraints and the Supervisor kubeconfig connection. |
| [`variables.tf`](./dev-cluster-01/terraform-create-vks-cluster/variables.tf) | Inputs: connection, topology, sizing, CIDRs, trusted CAs and timeout. |
| [`main.tf`](./dev-cluster-01/terraform-create-vks-cluster/main.tf) | The Cluster manifest, the availability wait and the YAML file. |
| [`outputs.tf`](./dev-cluster-01/terraform-create-vks-cluster/outputs.tf) | Cluster name, namespace, manifest YAML and manifest path. |

### 7.1. Plan and Apply

Create the `supervisor` context first (section 6, step 1). Set the inputs declared in `variables.tf`, then:

```bash
# Enter the DEV root
cd dev-cluster-01/terraform-create-vks-cluster

# Download providers and check the configuration
terraform init
terraform validate

# Review the changes
terraform plan

# Apply and wait for the cluster (timeout: cluster_wait_timeout, 60m)
terraform apply
terraform output
```

**Check:** The plan adds 2 resources. The 2026-11-15 run ended with `Apply complete! Resources: 2 added, 0 changed, 0 destroyed.` Then create the workload context (section 5.4).

The Supervisor must be reachable during `plan`. Terraform does not manage a cluster created by kubectl or the scripts unless you import it.

### 7.2. Helper Scripts

Each root has three scripts that save the Terraform output to `output-YYYY-MM-DD/`.

| Script | What it does |
|--------|--------------|
| [`01-terraform-plan.sh`](./dev-cluster-01/terraform-create-vks-cluster/01-terraform-plan.sh) | Run `terraform plan`. |
| [`02-terraform-apply.sh`](./dev-cluster-01/terraform-create-vks-cluster/02-terraform-apply.sh) | Run `terraform apply -auto-approve`. |
| [`03-terraform-destroy.sh`](./dev-cluster-01/terraform-create-vks-cluster/03-terraform-destroy.sh) | Run `terraform destroy -auto-approve`. |

> **Note:** The apply and destroy scripts do not ask for confirmation.

---

## 8. Verify the Cluster

### 8.1. With kubectl

```bash
# On the Supervisor: check the Cluster, machines and VMs
kubectl config use-context supervisor
kubectl -n dev-namespace get cluster dev-cluster-01
kubectl -n dev-namespace get machines,virtualmachines

# In the workload cluster: check nodes and system pods
vcf context refresh dev-cluster-01
kubectl config use-context dev-cluster-01:dev-cluster-01
kubectl get nodes -o wide
kubectl -n kube-system get pods -o wide
```

| Check | Expected |
|-------|----------|
| Cluster condition | `Available=True` |
| Nodes | Six nodes `Ready` (three control-plane, three workers) |
| System pods | Running, including Antrea and CSI |
| Workload API | kubectl queries succeed in the workload context |

### 8.2. In the vSphere Client

| View | Path |
|------|------|
| **Inventory** | **Hosts and Clusters → *cluster* → Namespaces → dev-namespace → dev-cluster-01 → Summary** |
| **Supervisor Management** | **dev-namespace → Resources → Kubernetes service → dev-cluster-01 → Summary** |

**Check:** The cluster is **Available** and its resource pool holds six powered-on VMs.

### 8.3. Save As-Built Reports

The report scripts run from `dev-cluster-01/` and save their output to `output-YYYY-MM-DD/`. They change nothing.

| Script | What it reports |
|--------|-----------------|
| [`91-document-vks-cluster.sh`](./dev-cluster-01/91-document-vks-cluster.sh) | Configuration, network, nodes, storage, workloads and images. |
| [`92-document-vks-cluster-ip.sh`](./dev-cluster-01/92-document-vks-cluster-ip.sh) | Workload API, node, pod and service addresses, ingress and endpoints. |
| [`93-troubleshoot-vks-deployment.sh`](./dev-cluster-01/93-troubleshoot-vks-deployment.sh) | Workload checks, then Supervisor Cluster, machine, VM and event diagnostics. |

```bash
# Write the DEV IP report to output-YYYY-MM-DD/
cd dev-cluster-01
bash ./92-document-vks-cluster-ip.sh
```

Next step: deploy applications on the new clusters in the projects that follow.

---

## 9. Remove a VKS Cluster

> **Note:** Deleting a cluster removes its VMs and every workload in it. The vSphere Namespace stays.

Use the method that created the cluster. Script paths are relative to this folder; for QA, use `qa-cluster-02/`.

| Method | Command |
|--------|---------|
| Bash | `bash ./dev-cluster-01/03-delete-vks-cluster.sh` |
| PowerShell | `pwsh -File ./dev-cluster-01/13-delete-vks-cluster.ps1` |
| Windows CMD | `dev-cluster-01\23-delete-vks-cluster.bat` |
| kubectl | `kubectl -n dev-namespace delete cluster dev-cluster-01` in the `supervisor` context |
| Terraform | `terraform plan -destroy`, then `terraform destroy` in the owning root |

The delete scripts send the delete request, then wait up to 30 minutes for the cluster to go. A timeout stops the wait; it does not cancel the delete.

---

## 10. Troubleshooting

| Symptom | Check or action |
|---------|-----------------|
| Script or manifest not found | Run scripts from `dev-cluster-01/` or `qa-cluster-02/`. Manual paths start from this folder. |
| Authentication fails | Check the endpoint and credentials. Run `vcf context refresh supervisor` to see the error. |
| Certificate error | Rerun the Bash or PowerShell context script; it fetches the current certificate. |
| `Cluster` resource type not found | Select the `supervisor` context. Workload contexts do not serve this API. |
| Release, class or storage rejected | Check the namespace's VM classes, storage policy and quota, and use a Ready and Compatible release. |
| Availability wait times out | On the Supervisor, describe the Cluster and check namespace events, machines and VMs. |
| Workload context fails | Check that the Cluster is `Available` before you rerun `04`, `14` or `24`. |
| kubectl version skew warning | Use a kubectl version within one minor release of the cluster. See [Install VCF CLI and kubectl](../41-install-vcf-cli-kubectl/Readme.md). |
| Terraform cannot reach the API | Refresh the `supervisor` login; check `kubeconfig_path` and `supervisor_context`. |
| Terraform reports an existing resource | Another method owns the cluster. Import it on purpose, or manage it with the method that created it. |
| Forbidden on node or all-namespace queries | Use namespace-scoped queries, or ask for read access to nodes. |

---

## 11. Screenshots and As-Built Reports

Screenshots from 2026-11-15 show both clusters **Available** with six powered-on VMs.

| View | DEV — `dev-cluster-01` | QA — `qa-cluster-02` |
|------|------------------------|----------------------|
| **Inventory** | [![DEV inventory view](./dev-cluster-01/output-2026-11-15/dev-cluster-01-inventory-view.jpg)](./dev-cluster-01/output-2026-11-15/dev-cluster-01-inventory-view.jpg) | [![QA inventory view](./qa-cluster-02/output-2026-11-15/qa-cluster-02-inventory-view.jpg)](./qa-cluster-02/output-2026-11-15/qa-cluster-02-inventory-view.jpg) |
| **Supervisor Management** | [![DEV Supervisor management view](./dev-cluster-01/output-2026-11-15/dev-cluster-01-supervisor-management-view.jpg)](./dev-cluster-01/output-2026-11-15/dev-cluster-01-supervisor-management-view.jpg) | [![QA Supervisor management view](./qa-cluster-02/output-2026-11-15/qa-cluster-02-supervisor-management-view.jpg)](./qa-cluster-02/output-2026-11-15/qa-cluster-02-supervisor-management-view.jpg) |

| Report | What it found |
|--------|---------------|
| **DEV configuration report**<br>[`2026-11-30`](./dev-cluster-01/output-2026-11-30/vks-cluster-configuration-report—dev-cluster-01.txt) · [`2026-11-15`](./dev-cluster-01/output-2026-11-15/vks-cluster-configuration-report—dev-cluster-01.txt) | API `https://192.168.208.8:6443` on 2026-11-30. Six nodes `172.30.0.2`–`.7`, service CIDR `10.96.0.0/12`, no load balancer or ingress IPs. |
| **DEV IP report**<br>[`2026-11-30`](./dev-cluster-01/output-2026-11-30/vks-cluster-ip-report—dev-cluster-01.txt) · [`2026-11-15`](./dev-cluster-01/output-2026-11-15/vks-cluster-ip-report—dev-cluster-01.txt) | Node `/24` pod ranges carved from `10.95.0.0/16`. |
| **DEV diagnostics**<br>[`2026-11-15`](./dev-cluster-01/output-2026-11-15/vks-deployment-troubleshooting-dev-cluster-01.txt) | Supervisor Cluster conditions, machines, VMs and events. |
| **QA configuration report**<br>[`2026-11-30`](./qa-cluster-02/output-2026-11-30/vks-cluster-configuration-report—qa-cluster-02.txt) · [`2026-11-15`](./qa-cluster-02/output-2026-11-15/vks-cluster-configuration-report—qa-cluster-02.txt) | API `https://192.168.208.9:6443` on 2026-11-30. Captured during rollout: five of six nodes `Ready`. |
| **QA IP report**<br>[`2026-11-30`](./qa-cluster-02/output-2026-11-30/vks-cluster-ip-report—qa-cluster-02.txt) · [`2026-11-15`](./qa-cluster-02/output-2026-11-15/vks-cluster-ip-report—qa-cluster-02.txt) | Same network layout as DEV. |
| **QA diagnostics**<br>[`2026-11-15`](./qa-cluster-02/output-2026-11-15/vks-deployment-troubleshooting-qa-cluster-02.txt) | Supervisor Cluster conditions, machines, VMs and events. |
| **Terraform, 2026-11-15**<br>DEV: [plan](./dev-cluster-01/terraform-create-vks-cluster/output-2026-11-15/01-terraform-plan.txt) · [apply](./dev-cluster-01/terraform-create-vks-cluster/output-2026-11-15/02-terraform-apply.txt) · [destroy](./dev-cluster-01/terraform-create-vks-cluster/output-2026-11-15/03-terraform-destroy.txt)<br>QA: [plan](./qa-cluster-02/terraform-create-vks-cluster/output-2026-11-15/01-terraform-plan.txt) · [apply](./qa-cluster-02/terraform-create-vks-cluster/output-2026-11-15/02-terraform-apply.txt) · [destroy](./qa-cluster-02/terraform-create-vks-cluster/output-2026-11-15/03-terraform-destroy.txt) | `Apply complete! Resources: 2 added` (Cluster and YAML file). Later `Destroy complete! Resources: 2 destroyed.` |

---

## 12. References

- [Workflow for Provisioning VKS Clusters Using kubectl][yaml-workflow]
- [Default Cluster Example (v1beta1/v1beta2)][default-cluster]
- [VCF CLI Context Command Reference][context-reference]
- [Terraform Kubernetes Provider: Manifest Resource](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs/resources/manifest)
- [Terraform Local Provider: File Resource](https://registry.terraform.io/providers/hashicorp/local/latest/docs/resources/file)

[yaml-workflow]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/managing-vsphere-kuberenetes-service-clusters-and-workloads/provisioning-tkg-service-clusters/workflow-for-provisioning-tkg-clusters-using-kubectl.html
[default-cluster]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/managing-vsphere-kuberenetes-service-clusters-and-workloads/provisioning-tkg-service-clusters/using-the-cluster-v1beta1-api/using-the-versioned-clusterclass/v1beta1-example-default-cluster.html
[context-reference]: <https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/consumer-interfaces-in-vcf/installing-and-using-vcf-cli-v9/command-reference2/system-commands(1)/context2.html>
