<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-11-30"
description: Create vCenter SSO users and groups, assign Supervisor administrator permissions, and configure read-only VKS access in VCF 9.1.1 using the vSphere Client, Bash or Terraform.
keywords: VCF 9.1.1, vCenter, Supervisor, VKS, SSO, users, groups, permissions, Terraform, Kubernetes RBAC
lang: en
-->

# Create vCenter Users and Assign Supervisor Roles

This guide shows how to create the local vCenter **Single Sign-On (SSO)** users and groups used throughout the lab in VMware Cloud Foundation (VCF) 9.1.1. A lab administrator gets **Administrator** and **Supervisor Administrator** permissions. Every other user gets access through one of the three built-in **vSphere Namespace roles**:

| vSphere Client option | vCenter role | Access on Supervisor | Access inside VKS clusters |
|-----------------------|--------------|----------------------|----------------------------|
| **Can View** | Namespaces View | Read-only access to resources in the assigned namespace, including VKS cluster objects. | No access granted by this role. |
| **Can Edit** | Namespaces Edit | Create, update and delete workload resources, including VKS clusters in the assigned namespace. | Automatically grants `cluster-admin` in every VKS cluster in that namespace. |
| **Owner** | Namespaces Owner | Includes Edit access. Also grants privileges to delete the assigned namespace and modify its permissions, subject to vCenter authorization. | Same `cluster-admin` access as Can Edit. |

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. These accounts are used by the later VKS context, namespace and workload guides.

## Project Overview

**Deployment objective:** Create five SSO users and two lab groups in `vsphere.local`, make `labadministrator` a vCenter and Supervisor administrator, and map each regular user to a vSphere Namespace role: `labuser-ns-view` → Namespaces View, `labuser-ns-edit` → Namespaces Edit, `labuser-ns-owners` → Namespaces Owner, and `labuser` → Namespaces View plus a Kubernetes `view` binding for read-only workload access.

**Project scope:** Three ways to reach the same configuration (the vSphere Client, Bash scripts or Terraform), backed by step-by-step procedures, configuration examples, validation checks and recorded Terraform runs.

| What | Where |
|------|-------|
| **Manual steps** – step-by-step vSphere Client walkthrough for users, groups and permissions | This guide |
| **Bash scripts** – create and remove the users, groups, memberships and inventory permissions | [`01-create-vcenter-users.sh`](./01-create-vcenter-users.sh) · [`02-delete-vcenter-users.sh`](./02-delete-vcenter-users.sh) |
| **Terraform** – the same users, groups and permissions as Infrastructure as Code, with plan, apply and destroy runners | [`terraform-create-vcenter-users/`](./terraform-create-vcenter-users/) |
| **Recorded runs** – plan, apply and destroy logs and state exports from the lab | [`terraform-create-vcenter-users/output-2026-11-30/`](./terraform-create-vcenter-users/output-2026-11-30/) |

The accounts created:

| SSO sign-in | Direct SSO group memberships | vCenter role |
|-------------|------------------------------|--------------|
| `labuser@vsphere.local` | `LabUsers` | Namespaces View (Can View) + Kubernetes `view` |
| `labuser-ns-view@vsphere.local` | `LabUsers` | Namespaces View (Can View) |
| `labuser-ns-edit@vsphere.local` | `LabUsers` | Namespaces Edit (Can Edit) |
| `labuser-ns-owners@vsphere.local` | `LabUsers` | Namespaces Owner (Owner) |
| `labadministrator@vsphere.local` | `LabAdministrators`, `Administrators`, `SupervisorProviderAdministrators` | Administrator + Supervisor Administrator |

DEV is the worked example for workload access; repeat it for QA with its own namespace and cluster context. Choose **one management method per resource**. These steps configure access to existing infrastructure; they do not create the Supervisor, vSphere namespaces or VKS clusters.

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Prerequisites](#2-prerequisites)
3. [Users, Groups, Roles and Permissions](#3-users-groups-roles-and-permissions)
4. [Create Users and Permissions in the vSphere Client](#4-create-users-and-permissions-in-the-vsphere-client)
5. [Configure Read-Only VKS Access](#5-configure-read-only-vks-access)
6. [Create Users with Bash](#6-create-users-with-bash)
7. [Create Users with Terraform](#7-create-users-with-terraform)
8. [Verify the Deployment](#8-verify-the-deployment)
9. [Clean Up](#9-clean-up)
10. [Troubleshooting](#10-troubleshooting)
11. [Recorded Output](#11-recorded-output)
12. [References](#12-references)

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


## 2. Prerequisites

| Requirement | Details |
|-------------|---------|
| Platform | VCF 9.1.1 vCenter with an enabled Supervisor and its inventory folder. |
| Account | An SSO administrator allowed to manage users, groups and inventory permissions, including permissions on the Supervisor folder. |
| Existing groups and roles | The `Administrators` and `SupervisorProviderAdministrators` groups, and the Administrator and Supervisor Administrator roles. The Provider group must already hold its permission on the Supervisor. |
| Connectivity | HTTPS and DNS to vCenter. Workload access also needs the VKS cluster's Kubernetes API. |
| vSphere Client method | A browser. No CLI needed. |
| Bash method | Bash 3.2+, `govc` and `awk` on macOS or Linux. |
| Terraform method | Terraform >= 1.10.0. Providers `vmware/vsphere 2.17.1` and `magodo/restful 0.25.2`. No `govc` needed. |
| Workload access | `kubectl` and administrator contexts for existing VKS clusters. See the [CLI installation guide](../41-install-vcf-cli-kubectl/Readme.md) and [context guide](../42-create-vks-context/Readme.md). |

---

## 3. Users, Groups, Roles and Permissions

### 3.1. Key Terms

A **user** signs in, a **group** holds users, a **role** is a set of privileges, and a **permission** assigns a role to a user or group on one object. Membership and permissions are separate: adding someone to a group gives them only the permissions that group already has. See [How Permissions Work in Supervisor][supervisor-permissions].

| Term | Example in this project |
|------|-------------------------|
| SSO domain | `vsphere.local` |
| User | `labadministrator@vsphere.local` |
| Group | `LabAdministrators` contains `labadministrator` |
| Role | Supervisor Administrator |
| Permission | `LabAdministrators` + Supervisor Administrator + `lab-supervisor` folder + propagate |

> **Watch the names:** `Administrators` is an SSO **group**; `Administrator` is an inventory **role**. `SupervisorProviderAdministrators` is a group; `SupervisorProviderAdministrator` is a role.

### 3.2. Users and Their vCenter Roles

VCF 9.1 has three built-in roles for a vSphere Namespace on Supervisor — Can View, Can Edit and Owner — described in the [table at the top of this guide](#create-vcenter-users-and-assign-supervisor-roles) ([How Permissions Work in Supervisor][supervisor-permissions], [KB 424897][kb-vks-permissions]).

[`01-create-vcenter-users.sh`](./01-create-vcenter-users.sh) creates the five users in `LAB_USERS`. Each regular user is mapped to one of these roles; the administrator uses inventory roles:

| SSO user | vCenter role | vSphere Client option | Purpose |
|----------|--------------|-----------------------|---------|
| `labuser` | Namespaces View (through `LabUsers`) + Kubernetes `view` | Can View | Read application resources in the [read-only VKS example](#5-configure-read-only-vks-access). |
| `labuser-ns-view` | Namespaces View | Can View | Test read-only namespace access. |
| `labuser-ns-edit` | Namespaces Edit | Can Edit | Test VKS cluster lifecycle and `cluster-admin` access. |
| `labuser-ns-owners` | Namespaces Owner | Owner | Test namespace ownership on top of Edit access. |
| `labadministrator` | Administrator + Supervisor Administrator (through `LabAdministrators`) | — | Manage vCenter inventory, the Supervisor and SSO identities. |

Sign in with the full `user@domain` name. The scripts and Terraform create the users; the namespace roles are assigned on each vSphere namespace (**Supervisor Management → Namespaces → *namespace* → Permissions → Add Permissions**). Permissions add up: all four regular users also get the Can View grant given to `LabUsers`, so their effective access is the higher of the two.

### 3.3. Groups

| SSO group | Direct members | What it is for |
|-----------|----------------|----------------|
| `LabUsers` | `labuser`, `labuser-ns-view`, `labuser-ns-edit`, `labuser-ns-owners` | Regular users; receives namespace and Kubernetes grants. |
| `LabAdministrators` | `labadministrator` | Receives Administrator at `/` and Supervisor Administrator on the Supervisor folder. |
| `Administrators` *(existing)* | `labadministrator` | Built-in SSO administration group. |
| `SupervisorProviderAdministrators` *(existing)* | `labadministrator` | Provider access, through the group's existing Supervisor permission. |

`labadministrator` is added **directly** to all three administrator groups; `LabAdministrators` is not nested inside the shared groups.

### 3.4. Roles

The vSphere Client shows display labels. Terraform matches the label returned by the API; Bash uses the internal name.

| Role (display label) | Internal name | Scope | Used here |
|----------------------|---------------|-------|-----------|
| Administrator | `Admin` | vCenter inventory at the assigned object | `LabAdministrators` at the root |
| Supervisor Administrator | `SupervisorAdministrator` | Supervisor, its configuration, services and permissions | `LabAdministrators` on the Supervisor folder |
| Supervisor Provider Administrator | `SupervisorProviderAdministrator` | Provider administration of Supervisor resources | Through existing group membership |
| Supervisor Operations Administrator | `SupervisorOperationsAdministrator` | Supervisor operations and observability | Not used |
| Namespaces Owner / Edit / View | `NamespacesOwner` / `NamespacesEdit` / `NamespacesView` | vSphere namespace access (see [3.2](#32-users-and-their-vcenter-roles)) | Configured separately |

Review installed roles under **Administration → Access Control → Roles**.

### 3.5. Permissions Configured

| Principal | Role | Object | Propagate | Set by |
|-----------|------|--------|-----------|--------|
| `LabAdministrators` | Supervisor Administrator | `/platformlab-dc01/vm/Namespaces/lab-supervisor` | Yes | This project — **first** |
| `LabAdministrators` | Administrator | vCenter inventory root `/` | Yes | This project — **second** |
| `SupervisorProviderAdministrators` | Supervisor Provider Administrator | Supervisor folder | Existing | Prerequisite; only membership changes here |
| `LabUsers` | Can View (Namespaces View) | `dev-namespace`, `qa-namespace` | Namespace | Namespace configuration ([section 5](#5-configure-read-only-vks-access)) |
| `labuser-ns-view` / `labuser-ns-edit` / `labuser-ns-owners` | Can View / Can Edit / Owner | Test vSphere namespace | Namespace | Namespace configuration ([section 3.2](#32-users-and-their-vcenter-roles)) |

The root entry is an **inventory permission on the vCenter object**, not a Global Permission. No custom role is created and no user gets a direct permission.

### 3.6. Supervisor Access vs. Workload Access

| Scope | What the user manages | Example |
|-------|-----------------------|---------|
| **Supervisor / vSphere namespace** | The VKS cluster object: create, resize, upgrade, delete. | `dev-cluster-01` in `dev-namespace` |
| **Inside a VKS cluster** | Applications and Kubernetes resources. | Pods in the cluster's `default` namespace |

A vSphere namespace and a Kubernetes namespace inside a VKS cluster are different objects. Supervisor Administrator is for Supervisor management, not for regular application users. See [KB 436055][kb-supervisor] and [KB 445832][kb-inventory-rbac].

### 3.7. Choose the Namespace Permission

Use the [namespace roles table](#32-users-and-their-vcenter-roles) and the [VKS namespace permissions guide][vks-namespace-permissions]:

- **Can View** gives no access inside VKS clusters; add a Kubernetes RoleBinding ([section 5.3](#53-grant-kubernetes-view-inside-the-cluster)).
- **Can Edit is enough to create a VKS cluster.** Owner is not required.
- Can Edit also allows **deleting** clusters; there is no "use but not delete" option at this level.
- Assign under **Supervisor Management → Namespaces → *namespace* → Permissions → Add Permissions**.

### 3.8. What Each User Can Do

| Operation | `LabUsers` (Can View + `view`) | `labadministrator` |
|-----------|--------------------------------|--------------------|
| Sign in through the Supervisor | Yes, via Can View on DEV/QA | Yes |
| Read VKS cluster objects | Yes, in the assigned namespaces | Yes |
| Create, resize, upgrade or delete VKS clusters | No | Yes, with namespace write access |
| Read pods, deployments, services in `default` | Yes | Per its Kubernetes permissions |
| Create, change or delete applications | No | Per its Kubernetes permissions |
| Read Secrets, manage RBAC, list nodes | No | Per its Kubernetes permissions |
| Create a self-service vSphere namespace | No | Yes, through the `LabAdministrators` template grant |
| Manage vCenter, the Supervisor and SSO | No | Yes |

---

## 4. Create Users and Permissions in the vSphere Client

```mermaid
flowchart TB
    subgraph SSO["vCenter Single Sign-On"]
        LOGIN["4.1 Sign in<br/>Open Users and Groups"] --> USERS["4.2 Create all five users"]
        USERS --> GROUPS["4.3 Create both lab groups<br/>Add each user to its group"]
    end
    subgraph INVENTORY["vCenter inventory permissions — keep this order"]
        SUP["4.4 Supervisor folder<br/>LabAdministrators: Supervisor Administrator"]
        ROOT["4.5 vCenter inventory root<br/>LabAdministrators: Administrator"]
        SUP -->|"Then"| ROOT
    end
    GROUPS --> SUP
    ROOT --> SHARED["4.6 Add labadministrator to<br/>Administrators and SupervisorProviderAdministrators"]
    SHARED --> CHECK["Verify, then continue with section 5"]
    classDef identity fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef permission fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef result fill:#eaf7ee,stroke:#318453,color:#153d24;
    class LOGIN,USERS,GROUPS,SHARED identity;
    class SUP,ROOT permission;
    class CHECK result;
```

### 4.1. Sign In and Open Users and Groups

1. Open `https://mgmt-vcsa.platformlab.vcf/ui` and sign in as `administrator@vsphere.local`.
2. Go to **Menu → Administration → Single Sign On → Users and Groups**.
3. Open **Users** and select the **vsphere.local** domain.

**Check:** **Add** is available. See [Add vCenter Single Sign-On Users][add-users].

### 4.2. Create the Five Users

Click **Add**, fill in the fields and save. Repeat for each account.

| Field | Value |
|-------|-------|
| User name | `labuser`, `labuser-ns-view`, `labuser-ns-edit`, `labuser-ns-owners`, `labadministrator` (no domain suffix) |
| Password | An initial password that meets the SSO password policy |
| First name / Last name / Email / Description | As appropriate |

**Check:** all five accounts appear on the **Users** tab.

### 4.3. Create the Lab Groups

1. Open **Groups → Create Group** (some builds show **Add**).
2. Enter the name and a description.
3. Under **Add Members**, select **vsphere.local**, search for each member and select it.
4. Click **Done**. Repeat for the second group.

| Group | Members |
|-------|---------|
| `LabUsers` | `labuser`, `labuser-ns-view`, `labuser-ns-edit`, `labuser-ns-owners` |
| `LabAdministrators` | `labadministrator` |

For an existing group, select it and click **Edit** to add missing members. See [Add a Group][add-group] and [Add Members][add-members].

### 4.4. Assign Supervisor Administrator on the Supervisor Folder

1. Go to **Menu → VMs and Templates** and expand **platformlab-dc01 → Namespaces → lab-supervisor**.
2. Select the folder, open **Permissions** and click **Add Permission**.
3. Set the values below and save.

| Field | Value |
|-------|-------|
| Domain | `vsphere.local` |
| User / group | `LabAdministrators` |
| Role | **Supervisor Administrator** |
| Propagate to children | **Enabled** |

> **Order matters:** assign this **before** root Administrator. A fresh-group lab test failed with root first and succeeded with Supervisor first. See [KB 415200][kb-supervisor-admin].

### 4.5. Assign Administrator at the vCenter Root

1. Select the top-level **vCenter Server** object.
2. Open **Permissions → Add Permission**.
3. Choose `vsphere.local`, group `LabAdministrators`, role **Administrator**, and enable **Propagate to children**. Save.

**Check:** `LabAdministrators` has Administrator on the vCenter object and Supervisor Administrator on the Supervisor folder.

### 4.6. Add the Administrator to the Shared Groups

In **Users and Groups → Groups**, edit each group below, add `labadministrator` from `vsphere.local` and save. Keep the existing members.

| Existing group | Member to add |
|----------------|---------------|
| `SupervisorProviderAdministrators` | `labadministrator@vsphere.local` |
| `Administrators` | `labadministrator@vsphere.local` |

These groups must already exist. Membership does not create a missing Provider permission.

**Done when** the checks in [section 8](#8-verify-the-deployment) pass in a fresh administrator session.

---

## 5. Configure Read-Only VKS Access

Run this after `LabUsers` and the VKS cluster exist. A regular user needs **both** grants: **Can View** on the vSphere namespace (to sign in and read cluster objects) and a Kubernetes **`view`** RoleBinding inside the cluster (to read workloads). See [developer access][vks-developer-access] and [KB 419236][kb-supervisor-login].

```mermaid
flowchart TB
    REVIEW["5.1 Review existing grants<br/>Remove old elevated access"]
    subgraph SUPERVISOR["Supervisor — dev-namespace"]
        VIEW["5.2 Grant LabUsers: Can View"]
    end
    subgraph WORKLOAD["VKS dev-cluster-01 — namespace default"]
        BIND["5.3 Apply labusers-view RoleBinding"]
    end
    TEST["5.4 Sign in as labuser<br/>Reads allowed, writes denied"]
    REVIEW --> VIEW --> BIND --> TEST
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef review fill:#fff2d5,stroke:#a47519,color:#513600;
    class VIEW platform;
    class BIND,TEST workload;
    class REVIEW review;
```

### 5.1. Review Existing Grants

Permissions add up; a `view` binding cannot cancel a stronger grant. On an earlier deployment, fix these first:

| If you find | Do this |
|-------------|---------|
| `LabUsers` has Owner or Can Edit on a vSphere namespace | Change it to **Can View** |
| `LabUsers` is in a Namespace Service template | Remove it; the template is for `LabAdministrators` |
| Other direct permissions, memberships or Kubernetes bindings give admin access | Revoke them |

See the [namespace guide](../43-create-vsphere-namespace/Readme.md#update-existing-namespace-permissions) for updating existing namespace grants.

### 5.2. Grant Can View on the vSphere Namespace

1. Go to **Menu → Supervisor Management → Namespaces → dev-namespace**.
2. Open **Permissions → Add Permissions**.
3. Select `vsphere.local`, group **LabUsers**, role **Can View**, and save.

**Check:** `dev-namespace` lists `LabUsers` with Can View. Repeat on `qa-namespace`.

### 5.3. Grant Kubernetes `view` Inside the Cluster

Use administrator credentials for the DEV cluster. Save this manifest as `labusers-view.yaml`:

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: labusers-view
  namespace: default
subjects:
  - apiGroup: rbac.authorization.k8s.io
    kind: Group
    name: sso:LabUsers@vsphere.local
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: view
```

```bash
# Select the DEV workload context authenticated as an administrator.
kubectl config use-context dev-cluster-01:dev-cluster-01

# Apply the read-only binding.
kubectl apply -f labusers-view.yaml

# Confirm the role reference and SSO group subject.
kubectl get rolebinding labusers-view -n default -o yaml
```

The binding allows reading ordinary workloads in `default` only. It does not allow reading Secrets, managing RBAC or any cluster-wide access. See [Kubernetes RBAC][kubernetes-rbac].

Repeat for QA with its administrator context.

### 5.4. Test as the Regular User

Create contexts for **labuser@vsphere.local** with the [context guide](../42-create-vks-context/Readme.md), in a separate terminal and kubeconfig from the administrator. Then run the [restricted-user checks](#82-restricted-user-checks). Sign in again after any permission change.

---

## 6. Create Users with Bash

[`01-create-vcenter-users.sh`](./01-create-vcenter-users.sh) does sections 4.1–4.6 in one run. Edit the settings at the top of the script, then run it from this directory:

```bash
bash ./01-create-vcenter-users.sh
```

| Setting | Lab value / purpose |
|---------|---------------------|
| `VCENTER` | `mgmt-vcsa.platformlab.vcf` |
| `VC_USER` / `VC_PASS` | Provisioning administrator and password |
| `SSO_DOMAIN` | `vsphere.local` |
| `LAB_USERS` | All five accounts, including the administrator |
| `LAB_USER_PASSWORD` | Initial password for all five accounts (defaults to `VC_PASS`) |
| `LAB_USER_GROUP` / `LAB_ADMIN_GROUP` | `LabUsers` / `LabAdministrators` |
| `LAB_ADMIN` | `labadministrator` |
| `LAB_ADMIN_ROLE` | `Admin` (internal name of Administrator) |
| `LAB_ADMIN_SUPERVISOR_ROLES[0]` | `SupervisorAdministrator` |
| `SSO_ADMIN_GROUP` / `SSO_PROVIDER_GROUP` | `Administrators` / `SupervisorProviderAdministrators` |
| `SUPERVISOR_FOLDER` | `/platformlab-dc01/vm/Namespaces/lab-supervisor` |

Keep `LAB_USERS` and `LAB_ADMIN` the same in scripts 01 and 02. `GOVC_INSECURE=true` skips certificate checks for the lab.

What the script does:

| Stage | Behavior |
|-------|----------|
| Authenticate | Configure `govc`, issue an SSO token and log in with it. |
| Create identities | Create missing users and groups; reuse existing ones (case-insensitive match). |
| Lab membership | Add each user to its lab group; keep other members. |
| Permissions | Supervisor Administrator on the Supervisor folder **first**, then Administrator at the root. |
| Shared membership | Add `labadministrator` to `SupervisorProviderAdministrators` and `Administrators`. |
| Finish | Log out. |

The script stops on the first error (`set -e`) without rollback; fix the problem and run it again. Then continue with [section 5](#5-configure-read-only-vks-access) for workload access.

---

## 7. Create Users with Terraform

### 7.1. Configurations at a Glance

| Root | Connects to | Manages |
|------|-------------|---------|
| [`terraform-create-vcenter-users`](./terraform-create-vcenter-users/) | vCenter | Five SSO users, `LabUsers`, `LabAdministrators`, the two inventory permissions, and `labadministrator` membership in the two shared groups |

**Creating the users does not give them namespace access.** Assign each user's namespace role ([section 3.2](#32-users-and-their-vcenter-roles)) and, for `labuser`, apply the `view` RoleBinding ([section 5](#5-configure-read-only-vks-access)).

```mermaid
flowchart TB
    INPUT["1. Set the user root's inputs<br/>terraform init"]
    PLAN["2. Review the plan<br/>imports, memberships, permission scopes"]
    APPLY["3. Apply the user root"]
    NAMESPACE["4. Grant LabUsers Can View<br/>(namespace workflow)"]
    WORKLOAD["5. Apply the labusers-view RoleBinding"]
    TEST["6. Verify as labuser<br/>Repeat for QA"]
    INPUT --> PLAN --> APPLY --> NAMESPACE --> WORKLOAD --> TEST
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef review fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    class INPUT,APPLY platform;
    class PLAN,NAMESPACE review;
    class WORKLOAD,TEST workload;
```

### 7.2. What the User-Creation Code Does

The vSphere provider manages SSO users and groups. The RESTful provider discovers existing identities and manages inventory permissions through the vCenter API.

| Terraform block | What it does |
|-----------------|--------------|
| `ephemeral.restful_resource.vcenter_session` (`auth.tf`) | Opens and closes a temporary vCenter API session. |
| `data.restful_resource.lab_user_lookup` / `lab_group_lookup` | Finds existing lab users and groups so they are imported, not duplicated. |
| `vsphere_sso_user.lab_namespace_users` | Creates the five users with one initial password; later password changes are ignored. |
| `moved` blocks | Move older standalone user resources to the new username-keyed addresses. |
| `vsphere_sso_group.lab_users` / `lab_administrators` | Create or adopt the lab groups and add their members; keep existing members. |
| `data.vsphere_sso_group.shared` + `import` + `vsphere_sso_group.shared` | Adopt `Administrators` and `SupervisorProviderAdministrators`, keep their members and add `labadministrator`. `prevent_destroy` protects them. |
| `data.vsphere_folder.*` / `data.vsphere_role.*` | Look up the Supervisor folder, root folder and role IDs. Nothing is created. |
| `data.restful_resource.lab_permission_lookup` | Finds existing `LabAdministrators` permissions to import. |
| `restful_resource.supervisor_permission` | Supervisor Administrator on the Supervisor folder, propagated. |
| `restful_resource.root_permission` | Administrator at the root, propagated; depends on the Supervisor permission. |

| Behavior | Bash | Terraform |
|----------|------|-----------|
| Existing users / groups | Reused by name | Discovered and imported |
| Shared groups | Membership added | Imported; existing members kept; destroy blocked |
| Passwords | Set at creation | Set at creation; later changes ignored |
| Permissions | Set | Discovered, imported, and managed per object |

### 7.3. Inputs

Set the inputs declared in `variables.tf`.

| Input | Lab value |
|-------|-----------|
| `vcenter` | `mgmt-vcsa.platformlab.vcf` |
| `vcenter_user` / `vcenter_password` | Provisioning administrator; the password is also the users' initial password |
| `insecure_tls` | `true` for the lab |
| `sso_domain` | `vsphere.local` |
| `lab_namespace_users` | All five accounts |
| `lab_user_group` / `lab_admin_group` | `LabUsers` / `LabAdministrators` |
| `lab_admin` | `labadministrator` |
| `lab_admin_role` / `supervisor_role` | `Administrator` / `SupervisorAdministrator` |
| `sso_admin_group` / `sso_provider_group` | `Administrators` / `SupervisorProviderAdministrators` |
| `supervisor_folder` | `/platformlab-dc01/vm/Namespaces/lab-supervisor` |

Passwords are marked sensitive but are still stored in plan and state files. Protect them.

### 7.4. Run the User-Creation Root

```bash
cd terraform-create-vcenter-users
terraform init
terraform validate

# Review imports, memberships and permission scopes.
terraform plan

# Confirm with yes after reviewing.
terraform apply
```

The plan imports any existing lab users, groups and permissions, imports the two shared groups and creates the rest. The runner scripts [`01-plan.sh`](./terraform-create-vcenter-users/01-plan.sh), [`02-apply.sh`](./terraform-create-vcenter-users/02-apply.sh) and [`03-destroy.sh`](./terraform-create-vcenter-users/03-destroy.sh) do the same and save dated logs in `output-<date>/`.

---

## 8. Verify the Deployment

### 8.1. vSphere Client Checks

The same checks apply to the vSphere Client, Bash and Terraform methods.

| Where | Expected |
|-------|----------|
| **Single Sign On → Users and Groups → Users** | All five accounts exist. |
| **Groups → LabUsers** | The four regular users. |
| **Groups → LabAdministrators** | `labadministrator`. |
| **Groups → Administrators** / **SupervisorProviderAdministrators** | `labadministrator`; other members unchanged. |
| **lab-supervisor folder → Permissions** | `LabAdministrators` – Supervisor Administrator – propagated. |
| **vCenter object → Permissions** | `LabAdministrators` – Administrator – propagated. |
| **dev-namespace / qa-namespace → Permissions** | `LabUsers` – Can View (not Owner or Can Edit). |
| **Namespace Service template → Permissions** | `LabAdministrators` only. |
| **Each VKS cluster** | `LabUsers` has `view` in `default` and no admin binding. |

### 8.2. Restricted-User Checks

Use contexts authenticated as **labuser**.

On the **Supervisor**, both should return `no`:

```bash
kubectl config use-context supervisor
kubectl auth can-i create clusters.cluster.x-k8s.io -n dev-namespace
kubectl auth can-i delete clusters.cluster.x-k8s.io -n dev-namespace
```

In the **DEV cluster**, the first should return `yes`, the next two `no`, and the pod list should succeed (it may be empty):

```bash
kubectl config use-context dev-cluster-01:dev-cluster-01
kubectl auth can-i get pods -n default
kubectl auth can-i delete pods -n default
kubectl auth can-i get secrets -n default
kubectl get pods -n default
```

Repeat with QA's namespace and context.

---

## 9. Clean Up

| Created with | Remove with |
|--------------|-------------|
| vSphere Client or Bash | `bash ./02-delete-vcenter-users.sh` (same settings as script 01) |
| Terraform user root | `./03-destroy.sh` in `terraform-create-vcenter-users` |

**Script 02** removes the `LabAdministrators` permissions, a legacy `LabSupervisorAdministrator` custom role if present, the five accounts and both lab groups. It skips missing objects and leaves built-in roles, `Administrators`, `SupervisorProviderAdministrators`, the Supervisor, namespaces and workloads alone. Review any namespace permissions that referenced the deleted groups.

**`03-destroy.sh`** exports the state, detaches the two built-in groups from state, then destroys the lab permissions, groups and users. Don't use script 02 on Terraform-managed objects; it leaves state out of sync.

---

## 10. Troubleshooting

| Symptom | Check or action |
|---------|-----------------|
| **Add** user is unavailable | Select the local SSO domain and use an account allowed to manage SSO. |
| User signs in but has no workload access | Check Can View on the namespace and the `view` RoleBinding in the cluster. |
| Permission denied while assigning Supervisor access | Assign the Supervisor-folder permission before root Administrator. See [KB 415200][kb-supervisor-admin]. |
| Provider membership gives no Provider access | The `SupervisorProviderAdministrators` group needs its own permission on the Supervisor. |
| Role lookup fails | Check the exact role label on your vCenter. |
| Delegated administrator can't see namespace inventory | Review Read-only on the backing vSphere cluster; see the [permission guide][supervisor-permissions]. |
| `govc` not found | Install `govc` in your `PATH`. Terraform does not need it. |
| Script 01 stops partway | Fix the error and run again; completed changes are reused. |
| Script 02 reports an account error | Check that account; the script continues and exits non-zero. |
| Terraform reports `AlreadyExists` | Run a fresh plan; check names, domain and permission scope. |
| Terraform plans to remove group members | Compare current members with the plan; avoid concurrent edits. |
| Terraform destroy is blocked | Use `./03-destroy.sh`; it detaches the built-in groups first. |
| `kubectl` returns `Forbidden` | Check the signed-in user, context, Can View grant and RoleBinding. See [KB 436055][kb-supervisor]. |
| `labuser` can still delete clusters or workloads | Find and remove leftover Owner/Edit, direct permissions or admin bindings. |

---

## 11. Recorded Output

The Terraform user root was planned, applied and destroyed in the lab on **2026-11-30**. The logs are in [`output-2026-11-30/`](./terraform-create-vcenter-users/output-2026-11-30/):

| Run | Files | Result |
|-----|-------|--------|
| Plan | [`01-plan/plan.txt`](./terraform-create-vcenter-users/output-2026-11-30/01-plan/plan.txt) | Readable plan |
| Apply | [`02-apply/apply.txt`](./terraform-create-vcenter-users/output-2026-11-30/02-apply/apply.txt) · [`state.json`](./terraform-create-vcenter-users/output-2026-11-30/02-apply/state.json) | `Apply complete! Resources: 2 imported, 9 added, 2 changed, 0 destroyed.` |
| Destroy | [`03-destroy/destroy.txt`](./terraform-create-vcenter-users/output-2026-11-30/03-destroy/destroy.txt) · [`state-before.json`](./terraform-create-vcenter-users/output-2026-11-30/03-destroy/state-before.json) · [`state-after.json`](./terraform-create-vcenter-users/output-2026-11-30/03-destroy/state-after.json) | `Destroy complete! Resources: 9 destroyed.` |

Earlier Bash runs (**2026-11-06**) recorded: `LabUsers` contained `labuser`; `LabAdministrators` contained `labadministrator`; `labadministrator` belonged to both shared groups; `LabAdministrators` had `Admin` at the root and `SupervisorAdministrator` on the Supervisor folder, both propagated; and the root-first ordering test failed while Supervisor-first succeeded.

---

## 12. References

- [Add vCenter Single Sign-On Users][add-users] (vSphere 8.0)
- [Add a vCenter Single Sign-On Group][add-group] (vSphere 8.0)
- [Add Members to a vCenter Single Sign-On Group][add-members] (vSphere 8.0)
- [KB 422297 — Allowing specific user accounts to manage specific virtual machines][kb-ui-users]
- [How Permissions Work in Supervisor][supervisor-permissions] (VCF 9.1)
- [KB 415200 — Administrator account does not have permission to change roles on Supervisor namespaces][kb-supervisor-admin]
- [KB 436055 — Unable to list pods or namespaces with Supervisor Administrator on the Supervisor folder][kb-supervisor]
- [Configure vSphere Namespace Permissions for vCenter SSO Users and Groups][vks-namespace-permissions]
- [KB 424897 — vSphere Namespace Permissions for VKS][kb-vks-permissions]
- [Grant Developer Access to VKS Clusters][vks-developer-access] (VCF 9.1)
- [KB 445832 — Distinguishing vCenter Inventory Roles from Kubernetes RBAC][kb-inventory-rbac]
- [KB 419236 — Setting up RBAC policies for user access in a VKS Supervisor environment][kb-supervisor-login]
- [Kubernetes — Using RBAC Authorization][kubernetes-rbac]
- [Terraform RESTful provider 0.25.2 — resource][restful-resource] · [ephemeral resource][restful-session]
- [Terraform lifecycle meta-argument][terraform-lifecycle]

[add-users]: https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-authentication/vsphere-authentication-with-vcenter-single-sign-on/managing-users-and-groups-with-sso/add-vcenter-single-sign-on-users.html
[add-group]: https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-authentication/vsphere-authentication-with-vcenter-single-sign-on/managing-users-and-groups-with-sso/add-a-vcenter-single-sign-on-group.html
[add-members]: https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere/8-0/vsphere-authentication/vsphere-authentication-with-vcenter-single-sign-on/managing-users-and-groups-with-sso/add-members-to-a-vcenter-single-sign-on-group.html
[kb-ui-users]: https://knowledge.broadcom.com/external/article/422297/allowing-specific-user-accounts-to-manag.html
[supervisor-permissions]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/vsphere-supervisor-concepts/vsphere-iaas-control-plane-concepts/understanding-authorization-in-supervisor/how-permissions-work-in-supervisor.html
[kb-supervisor-admin]: https://knowledge.broadcom.com/external/article/415200/administrator-account-does-not-have-perm.html
[kb-supervisor]: https://knowledge.broadcom.com/external/article/436055/forbidden-cannot-get-resource-pods-in-ap.html
[vks-namespace-permissions]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-0/managing-vsphere-kubernetes-service/configuring-vsphere-namespaces-for-hosting-tkg-service-clusters/configure-vsphere-namespace-persmissions-for-vcenter-sso-users-and-groups.html
[kb-vks-permissions]: https://knowledge.broadcom.com/external/article/424897/vsphere-namespace-permissions-for-vks.html
[vks-developer-access]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/vsphere-supervisor-installation-and-configuration/connecting-to-vsphere-with-tanzu-clusters/grant-developer-access-to-tanzu-kubernetes-clusters.html
[kb-inventory-rbac]: https://knowledge.broadcom.com/external/article/445832/clarifying-vsphere-supervisor-permissio.html
[kb-supervisor-login]: https://knowledge.broadcom.com/external/article/419236/setting-up-rolebased-access-control-rbac.html
[kubernetes-rbac]: https://kubernetes.io/docs/reference/access-authn-authz/rbac/
[restful-resource]: https://registry.terraform.io/providers/magodo/restful/0.25.2/docs/resources/resource
[restful-session]: https://registry.terraform.io/providers/magodo/restful/0.25.2/docs/ephemeral-resources/resource
[terraform-lifecycle]: https://developer.hashicorp.com/terraform/language/meta-arguments/lifecycle
