<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-11-30"
description: Create and configure DEV and QA vSphere Namespaces on a VCF 9.1.1 Supervisor with the vSphere Client, Bash, PowerShell or CMD scripts, a self-service template, or Terraform.
keywords: VCF 9.1.1, vSphere Namespace, Supervisor, VKS, REST API, Namespace Service, self-service namespace, Terraform
lang: en
-->

# Create and Configure vSphere Namespaces

This guide shows how to create **DEV and QA vSphere Namespaces** on an existing **Supervisor** in VMware Cloud Foundation (VCF) 9.1.1. Each namespace gets its **permissions**, **storage policy**, **resource limits** and **VM classes**, so an authorized administrator can provision VKS clusters in it.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. A vSphere Namespace is the resource and access boundary in which you create VKS clusters.

## Project Overview

**Deployment objective:** Create two vSphere Namespaces, `dev-namespace` and `qa-namespace`, on `lab-supervisor`, each with its own access, storage, quotas and VM classes. The namespace is where you deploy and operate VMware vSphere Kubernetes Service (VKS) clusters.

**Project scope:** Three ways to reach the same configuration (the vSphere Client, Bash/PowerShell/CMD scripts or Terraform), plus an optional self-service template workflow, backed by step-by-step procedures, configuration examples, validation checks and as-built reports.

| What | Where |
|------|-------|
| **Manual steps** – step-by-step vSphere Client walkthrough with screenshots | This guide + [`dev-namespace-view.jpg`](./dev-namespace/output-2026-11-18/dev-namespace-view.jpg) · [`qa-namespace-view.jpg`](./qa-namespace/output-2026-11-18/qa-namespace-view.jpg) |
| **REST scripts** – create and remove a namespace with Bash, PowerShell or Windows CMD | [`dev-namespace/`](./dev-namespace/) · [`qa-namespace/`](./qa-namespace/) |
| **Self-service scripts** – activate the namespace template, then create namespaces with kubectl | [`dev-namespace/using-a-namespace-template/`](./dev-namespace/using-a-namespace-template/) · [`qa-namespace/using-a-namespace-template/`](./qa-namespace/using-a-namespace-template/) |
| **Terraform** – the same build as Infrastructure as Code, with the native vSphere provider or a REST provider | [`terraform-create-vsphere-namespace/`](./dev-namespace/terraform-create-vsphere-namespace/) · [`terraform-create-vsphere-namespace-restapi/`](./dev-namespace/terraform-create-vsphere-namespace-restapi/) |
| **Reporting scripts** – as-built reports of each namespace | [`dev-namespace/91-document-namespace-configuration.sh`](./dev-namespace/91-document-namespace-configuration.sh) · [`qa-namespace/91-document-namespace-configuration.sh`](./qa-namespace/91-document-namespace-configuration.sh) |
| **Example requests** – the generated REST, template and kubectl payloads | [`dev-namespace/deployment-files/`](./dev-namespace/deployment-files/) · [`using-a-namespace-template/deployment-files/`](./dev-namespace/using-a-namespace-template/deployment-files/) |

DEV is the worked example in this guide. QA uses the same steps, with its own name, folder and Terraform state.

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Prerequisites](#2-prerequisites)
3. [Namespace Settings and Permissions](#3-namespace-settings-and-permissions)
4. [Create a Namespace in the vSphere Client](#4-create-a-namespace-in-the-vsphere-client)
5. [Create a Namespace with Scripts](#5-create-a-namespace-with-scripts)
6. [Self-Service Namespace Template (Optional)](#6-self-service-namespace-template-optional)
7. [Create a Namespace with Terraform](#7-create-a-namespace-with-terraform)
8. [Verify the Namespace](#8-verify-the-namespace)
9. [Remove a Namespace](#9-remove-a-namespace)
10. [Troubleshooting](#10-troubleshooting)
11. [Screenshots and As-Built Reports](#11-screenshots-and-as-built-reports)
12. [References](#12-references)

---

## 1. Reference Environment

The lab values below come from the namespace reports in this project.

| Component | Value |
|-----------|-------|
| VMware Cloud Foundation | 9.1.1 |
| vCenter | `mgmt-vcsa.platformlab.vcf` |
| Supervisor | `lab-supervisor` |
| Datacenter / cluster | `platformlab-dc01` / `platformlab-cl01` |
| vSphere Zone | `lab-zone-01` |
| Network provider | `NSX_VPC` (one VPC created per namespace) |
| Kubernetes Service library | `Kubernetes Service Content Library` |

| Target | Namespace | VKS cluster created next |
|--------|-----------|--------------------------|
| DEV | `dev-namespace` | `dev-cluster-01` |
| QA | `qa-namespace` | `qa-cluster-02` |

---

## 2. Prerequisites

| Requirement | Details |
|-------------|---------|
| Supervisor | VCF 9.1.1 with an enabled Supervisor, working workload networking, storage policies and VM classes. |
| Users and groups | `LabUsers` and `LabAdministrators` exist in `vsphere.local`. See [Create vCenter Users](../40-create-vcenter-users/Readme.md). |
| Operator rights | Inventory read and namespace management on the Supervisor. |
| Bash scripts | Bash 3.2+, curl 7.76+, jq and tee. |
| PowerShell scripts | PowerShell **7.4+** (`pwsh`). Windows PowerShell 5.1 does not work. |
| CMD scripts | curl.exe and jq.exe. The scripts install them with WinGet if missing. |
| Self-service scripts | VCF CLI, kubectl and a context named `supervisor`. See [Install VCF CLI and kubectl](../41-install-vcf-cli-kubectl/Readme.md) and [Create the VKS Context](../42-create-vks-context/Readme.md). |
| Terraform | Terraform **1.10.0** or later, and access to download providers. |
| Connectivity | HTTPS to vCenter; access to the Supervisor API for kubectl. |

> **Note:** Pick **one** method per namespace. All methods target the same names. A creation script does not update a namespace that already exists.

---

## 3. Namespace Settings and Permissions

### 3.1. Lab Settings

Each script holds its own settings at the top of the file. For Terraform, set the inputs declared in `variables.tf`. Replace the lab values with your own.

| Setting | DEV | QA |
|---------|-----|----|
| Namespace name and description | `dev-namespace` | `qa-namespace` |
| Storage policy | `vSAN Default Storage Policy` | Same |
| CPU limit | `68110` MHz (68.11 GHz) | Same |
| Memory limit | `307200` MiB (300 GiB) | Same |
| Storage limit (total and per policy) | `512000` MiB (500 GiB) | Same |
| VM classes | `best-effort-small`, `best-effort-medium`, `best-effort-large`, `best-effort-xlarge` | Same |
| Direct access | `vsphere.local` / `LabUsers` / `GROUP` / `VIEW` | Same |

The CPU limit is a fixed lab value. The scripts do not recalculate it. They also skip certificate checks (`curl -k`, `-SkipCertificateCheck`, `insecure_tls = true`); change this if you use trusted certificates.

### 3.2. Who Gets Which Permission

| Principal | Role | Where it is set |
|-----------|------|-----------------|
| `LabAdministrators` | Supervisor Administrator | Inherited from `lab-supervisor`. Not created here. |
| `LabUsers` | **Can View** (`VIEW`) | Directly on each namespace, by the UI, the REST scripts and Terraform. |
| `LabAdministrators` | May create self-service namespaces | On the namespace template (scripts 30/32). |
| Self-service creator | Owner | On the namespace they create. |

The REST request grants access with this fragment:

```json
{
  "access_list": [
    { "domain": "vsphere.local", "subject": "LabUsers", "subject_type": "GROUP", "role": "VIEW" }
  ]
}
```

`VIEW` gives read access only. Use an administrator for VKS lifecycle tasks. To change access later, use **Supervisor Management → Namespaces → *namespace* → Permissions**, or change `namespace_access` in the Terraform root that owns the namespace.

---

## 4. Create a Namespace in the vSphere Client

These steps create `dev-namespace`. Repeat them with `qa-namespace` for QA.

### 4.1. Start the Wizard

1. Sign in to the vSphere Client.
2. Go to **Supervisor Management → Namespaces → New Namespace**.
3. Select **lab-supervisor**.

### 4.2. Name, Network and Zone

| Field | Value |
|-------|-------|
| **Name** | `dev-namespace` |
| **Network** | Keep the Supervisor's NSX VPC defaults. Override only with a planned network design. |
| **Zone** | `lab-zone-01` |
| **Description** | `dev-namespace` |

Click **Finish**.

**Check:** **dev-namespace → Summary** shows **Config Status: Running**.

### 4.3. Grant Read Access

1. Open **Permissions → Add Permissions**.
2. Select domain **vsphere.local** and group **LabUsers**.
3. Select role **Can View** and save.

**Check:** `LabUsers` appears with **Can View**, defined on **This object**.

### 4.4. Assign Storage

1. On **Summary**, open the **Storage** card and click **Add Storage**.
2. Select **vSAN Default Storage Policy** and save.

**Check:** The policy is listed. A matching Kubernetes StorageClass is created.

### 4.5. Set Resource Limits

On **Summary → Capacity and Usage**, click **Edit Limits**. Check the unit before each value.

| Limit | Value |
|-------|-------|
| **CPU** | 68.11 GHz |
| **Memory** | 300 GB |
| **Storage** (total) | 500 GB |
| **vSAN Default Storage Policy** | 500 GB |

Set both the total storage limit and the per-policy limit; they are separate settings.

### 4.6. Add VM Classes

1. On **Summary**, open **VM Service → Manage VM Classes**.
2. Select `best-effort-small`, `best-effort-medium`, `best-effort-large` and `best-effort-xlarge`.

**Check:** **VM Service** shows **4 Associated VM Classes**.

---

## 5. Create a Namespace with Scripts

The REST scripts send one `POST /api/vcenter/namespaces/instances` request to vCenter. They save the request in `deployment-files/` and do not wait for the namespace to finish. Edit the settings at the top of the script first.

| Script | Platform | Run from `dev-namespace/` |
|--------|----------|---------------------------|
| [`01-create-vsphere-namespace.sh`](./dev-namespace/01-create-vsphere-namespace.sh) | macOS / Linux | `bash ./01-create-vsphere-namespace.sh` |
| [`11-create-vsphere-namespace.ps1`](./dev-namespace/11-create-vsphere-namespace.ps1) | PowerShell 7.4+ | `pwsh -File ./11-create-vsphere-namespace.ps1` |
| [`21-create-vsphere-namespace.bat`](./dev-namespace/21-create-vsphere-namespace.bat) | Windows CMD | `21-create-vsphere-namespace.bat` |

```bash
# Enter the DEV folder
cd dev-namespace

# Create the namespace through the vCenter REST API
bash ./01-create-vsphere-namespace.sh
```

For QA, run the same file from `qa-namespace/`. Then follow [Verify the Namespace](#8-verify-the-namespace).

---

## 6. Self-Service Namespace Template (Optional)

> **Note:** The self-service API is deprecated from vSphere API 9.1.0.0. Broadcom recommends VCF Automation for new self-service use cases.

The template is shared by DEV and QA on the same Supervisor. Activate it once. It lets `LabAdministrators` create namespaces; it does not grant `LabUsers` any role.

### 6.1. Activate the Template

In the vSphere Client:

1. Select **lab-supervisor → Configure → Supervisor → General → Namespace Service**.
2. Turn **Status** on.
3. Enter the limits, storage policy and VM classes from [Lab Settings](#31-lab-settings).
4. Under **Permissions**, add **vsphere.local** / **LabAdministrators**.
5. Review and click **Done**.

**Check:** The template is **Active**.

Or run a script from `dev-namespace/using-a-namespace-template/`:

| Script | What it does |
|--------|--------------|
| [`30-create-namespace-template.sh`](./dev-namespace/using-a-namespace-template/30-create-namespace-template.sh) · [`32-create-namespace-template.ps1`](./dev-namespace/using-a-namespace-template/32-create-namespace-template.ps1) | Configure and activate the template. |
| [`31-deactivate-namespace-template.sh`](./dev-namespace/using-a-namespace-template/31-deactivate-namespace-template.sh) · [`33-deactivate-namespace-template.ps1`](./dev-namespace/using-a-namespace-template/33-deactivate-namespace-template.ps1) | Stop new self-service namespaces. Existing ones stay. |

### 6.2. Create a Namespace from the Template

Sign in as a member of `LabAdministrators`.

```bash
# Refresh and select the Supervisor context
vcf context refresh supervisor
vcf context use supervisor

# Create the namespace from the active template
kubectl create namespace dev-namespace
```

The same is scripted in [`41-create-vsphere-namespace-kubectl.sh`](./dev-namespace/using-a-namespace-template/41-create-vsphere-namespace-kubectl.sh) and [`43-create-vsphere-namespace-kubectl.ps1`](./dev-namespace/using-a-namespace-template/43-create-vsphere-namespace-kubectl.ps1). Add `LabUsers` with **Can View** afterwards if needed.

---

## 7. Create a Namespace with Terraform

Each namespace has two Terraform roots. Use only one of them per namespace.

| Root | How it works | Best for |
|------|--------------|----------|
| [`terraform-create-vsphere-namespace/`](./dev-namespace/terraform-create-vsphere-namespace/) | `vsphere_namespace` resource, plus REST calls for access and quotas (3 resources). | Native provider, VM Service content libraries. |
| [`terraform-create-vsphere-namespace-restapi/`](./dev-namespace/terraform-create-vsphere-namespace-restapi/) | One `restapi_object` holds the full namespace request, including access and quotas. | One resource; manages the description too. |

Each root has `providers.tf`, `variables.tf`, `main.tf` and `outputs.tf`; the native root adds `auth.tf`. Both open a vCenter session for you and close it after use.

### 7.1. Plan and Apply

Set the inputs declared in `variables.tf`, then:

```bash
# Enter the DEV native root
cd dev-namespace/terraform-create-vsphere-namespace

# Download providers and check the configuration
terraform init
terraform validate

# Review the changes
terraform plan

# Apply, then show the outputs
terraform apply
terraform output
```

**Check:** The plan creates only the intended namespace. After apply, wait for the namespace to reach `RUNNING`.

### 7.2. Helper Scripts

Each root also has three scripts that save the Terraform output to `output-YYYY-MM-DD/`.

| Script | What it does |
|--------|--------------|
| [`01-terraform-plan.sh`](./dev-namespace/terraform-create-vsphere-namespace/01-terraform-plan.sh) | Run `terraform plan`. |
| [`02-terraform-apply.sh`](./dev-namespace/terraform-create-vsphere-namespace/02-terraform-apply.sh) | Run `terraform apply -auto-approve`. |
| [`03-terraform-destroy.sh`](./dev-namespace/terraform-create-vsphere-namespace/03-terraform-destroy.sh) | Run `terraform destroy -auto-approve`. |

> **Note:** The apply and destroy scripts do not ask for confirmation.

---

## 8. Verify the Namespace

### 8.1. In the vSphere Client

Open **Supervisor Management → Namespaces → dev-namespace**.

| Check | Expected |
|-------|----------|
| **Status** | Config Status **Running**, Kubernetes Status **Active** |
| **Permissions** | `LabUsers` with **Can View** |
| **Storage** | `vSAN Default Storage Policy`, limit 500 GiB |
| **Capacity and Usage** | CPU 68.11 GHz, memory 300 GiB, storage 500 GiB |
| **VM Service** | 4 VM classes |
| **Zone** | `lab-zone-01` |

### 8.2. With kubectl

Use the Supervisor context, not a VKS cluster context.

```bash
# Select the Supervisor context
vcf context use supervisor

# Check the namespace and its VM classes
kubectl get namespace dev-namespace
kubectl -n dev-namespace get virtualmachineclass
```

### 8.3. Save an As-Built Report

```bash
# Write the namespace report to output-YYYY-MM-DD/
bash ./dev-namespace/91-document-namespace-configuration.sh
```

The report lists placement, quotas, storage, access, VM classes, content libraries and network settings. It changes nothing.

Next step: [Create VKS Clusters](../44-create-vks-cluster/Readme.md).

---

## 9. Remove a Namespace

> **Note:** Removing a namespace deletes everything in it, without a prompt. Remove its VKS clusters first.

Use the method that created the namespace. Commands run from this folder; for QA, use `qa-namespace/`.

| Method | Command |
|--------|---------|
| Bash | `bash ./dev-namespace/02-remove-vsphere-namespace.sh` |
| PowerShell | `pwsh -File ./dev-namespace/12-remove-vsphere-namespace.ps1` |
| Windows CMD | `dev-namespace\22-remove-vsphere-namespace.bat` |
| Self-service (Bash) | `bash ./dev-namespace/using-a-namespace-template/42-remove-vsphere-namespace-kubectl.sh` |
| Self-service (PowerShell) | `pwsh -File ./dev-namespace/using-a-namespace-template/44-remove-vsphere-namespace-kubectl.ps1` |
| Terraform | `terraform plan -destroy`, then `terraform destroy` in the owning root |
| vSphere Client | **Supervisor Management → Namespaces → *namespace* → Delete** |

Storage policies, VM classes and the Supervisor are not affected.

---

## 10. Troubleshooting

| Symptom | Check or action |
|---------|-----------------|
| Namespace already exists | Creation scripts do not update it. Manage it with the method that created it. |
| Lookup returns nothing | Check the vCenter, datacenter, cluster and storage-policy names. |
| Authentication fails | Check credentials and vCenter access. For kubectl, refresh the `supervisor` context. |
| PowerShell rejects a parameter | Use `pwsh` 7.4 or later. |
| CMD cannot find curl or jq | Check WinGet, internet access and `PATH`. |
| `kubectl create namespace` is forbidden | Check that the template is active and the user is in `LabAdministrators`. |
| Namespace stays `CONFIGURING` | Check namespace events, network, storage policy and VM classes in the vSphere Client. |
| `LabUsers` cannot create a VKS cluster | Expected: `VIEW` is read-only. Use an administrator. |
| VM class or StorageClass missing | Check the namespace's VM classes and storage policy. |
| Terraform wants to create a duplicate | Check you are in the root that owns the namespace. Don't use both roots. |
| Cannot add a namespace permission | The group may already have a higher inherited role. See [KB 452923](https://knowledge.broadcom.com/external/article/452923/unable-to-add-permission-to-namespaces.html). |

---

## 11. Screenshots and As-Built Reports

| DEV — `dev-namespace` | QA — `qa-namespace` |
|-----------------------|---------------------|
| [![DEV namespace Summary](./dev-namespace/output-2026-11-18/dev-namespace-view.jpg)](./dev-namespace/output-2026-11-18/dev-namespace-view.jpg) | [![QA namespace Summary](./qa-namespace/output-2026-11-18/qa-namespace-view.jpg)](./qa-namespace/output-2026-11-18/qa-namespace-view.jpg) |

| Report | What it found |
|--------|---------------|
| **DEV namespace report**<br>[`2026-11-30`](./dev-namespace/output-2026-11-30/dev-namespace-report.txt) · [`2026-11-18`](./dev-namespace/output-2026-11-18/dev-namespace-report.txt) | `dev-namespace` was **RUNNING** in `lab-zone-01`.<br>CPU 68110 MHz, memory 300 GiB, storage 500 GiB; `LabUsers` with `VIEW`; four VM classes; NSX VPC networking. |
| **QA namespace report**<br>[`2026-11-30`](./qa-namespace/output-2026-11-30/qa-namespace-report.txt) · [`2026-11-18`](./qa-namespace/output-2026-11-18/qa-namespace-report.txt) | Same settings for `qa-namespace`. The report title line still reads `dev-namespace`; the fields below it are QA's. |
| **Native Terraform, 2026-11-15**<br>DEV: [plan](./dev-namespace/terraform-create-vsphere-namespace/output-2026-11-15/01-terraform-plan.txt) · [apply](./dev-namespace/terraform-create-vsphere-namespace/output-2026-11-15/02-terraform-apply.txt) · [destroy](./dev-namespace/terraform-create-vsphere-namespace/output-2026-11-15/03-terraform-destroy.txt)<br>QA: [plan](./qa-namespace/terraform-create-vsphere-namespace/output-2026-11-15/01-terraform-plan.txt) · [apply](./qa-namespace/terraform-create-vsphere-namespace/output-2026-11-15/02-terraform-apply.txt) · [destroy](./qa-namespace/terraform-create-vsphere-namespace/output-2026-11-15/03-terraform-destroy.txt) | `Apply complete! Resources: 3 added` (namespace, permission, quota). Later destroyed. |
| **REST Terraform, 2026-11-15**<br>DEV: [plan](./dev-namespace/terraform-create-vsphere-namespace-restapi/output-2026-11-15/01-terraform-plan.txt) · [apply](./dev-namespace/terraform-create-vsphere-namespace-restapi/output-2026-11-15/02-terraform-apply.txt) · [destroy](./dev-namespace/terraform-create-vsphere-namespace-restapi/output-2026-11-15/03-terraform-destroy.txt)<br>QA: [plan](./qa-namespace/terraform-create-vsphere-namespace-restapi/output-2026-11-15/01-terraform-plan.txt) · [apply](./qa-namespace/terraform-create-vsphere-namespace-restapi/output-2026-11-15/02-terraform-apply.txt) · [destroy](./qa-namespace/terraform-create-vsphere-namespace-restapi/output-2026-11-15/03-terraform-destroy.txt) | `Apply complete! Resources: 1 added`. Later destroyed. |

---

## 12. References

- [Create and Configure a vSphere Namespace on the Supervisor](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/configuring-and-managing-vsphere-namespaces/create-and-configure-a-vsphere-namespace.html)
- [Associate a VM Class with a Namespace](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vvs/1-0/associate-a-vm-class-with-a-namespace-in-vsphere-with-tanzu.html)
- [Create and Configure a Self-Service Namespace Template](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/configuring-and-managing-vsphere-namespaces/provision-a-self-service-namespace/create-and-configure-a-self-service-namespace.html)
- [Create a Self-Service Namespace](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/configuring-and-managing-vsphere-namespaces/provision-a-self-service-namespace/create-a-self-service-namespace.html)
- [Delete a Self-Service Namespace](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/configuring-and-managing-vsphere-namespaces/provision-a-self-service-namespace/delete-a-self-service-namespace.html)
- [Deactivate a Self-Service Namespace](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/configuring-and-managing-vsphere-namespaces/provision-a-self-service-namespace/deactivate-a-self-service-namespace.html)
- [Broadcom KB 452923: Unable to Add Permission to Namespaces](https://knowledge.broadcom.com/external/article/452923/unable-to-add-permission-to-namespaces.html)
- [vSphere 9.1 API: Namespace Instances](https://developer.broadcom.com/xapis/vsphere-automation-api/9.1/vcenter-namespaces/vcenter-namespaces-instances/)
- [vSphere 9.1 API: Namespace Self-Service](https://developer.broadcom.com/xapis/vsphere-automation-api/9.1/vcenter-namespaces/vcenter-namespaces-namespace-self-service/)
- [Terraform vSphere Provider: Namespace Resource](https://registry.terraform.io/providers/vmware/vsphere/2.17.1/docs/resources/namespace)
- [Terraform REST API Provider: Object Resource](https://registry.terraform.io/providers/Mastercard/restapi/2.0.1/docs/resources/object)
- [Terraform RESTful Provider](https://registry.terraform.io/providers/magodo/restful/0.25.2/docs)
