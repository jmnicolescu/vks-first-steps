<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-11-30"
description: Create, select, verify and manage Supervisor and VKS cluster contexts with the VCF CLI in VCF 9.1.1, by hand or with Bash, PowerShell 7 and Command Prompt scripts.
keywords: VCF 9.1.1, vSphere Supervisor, VKS, VCF CLI, vcf context, kubectl, kubeconfig, vCenter SSO, certificate trust
lang: en
-->

# Create Supervisor and VKS Cluster Contexts

This guide shows how to create **Supervisor** and **VKS cluster contexts** with the **VCF CLI** in VMware Cloud Foundation (VCF) 9.1.1. You log in with **vCenter Single Sign-On**, select the right Kubernetes context and check that the API answers, by hand or with a script.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. A working context is the first step before you deploy or manage anything on the Supervisor or in a VKS cluster.

## Project Overview

**Deployment objective:** Create working VCF CLI and kubectl contexts for the Supervisor and for each VKS cluster, so you can log in with vCenter SSO and run `kubectl` against the right API. Every later task in the series, from creating namespaces to deploying applications, starts from one of these contexts.

**Project scope:** Two ways to reach the same result (VCF CLI commands by hand, or scripts in Bash, PowerShell 7 and Command Prompt), backed by step-by-step procedures for macOS, Linux and Windows, certificate-trust options, access checks and a troubleshooting table.

| What | Where |
|------|-------|
| **Manual steps** – collect the values, prepare certificate trust, create, select and verify each context | This guide |
| **Supervisor scripts** – recreate the Supervisor context and list its nodes (Bash, PowerShell 7, CMD) | [`01-create-supervisor-context.sh`](./01-create-supervisor-context.sh) · [`11-create-supervisor-context.ps1`](./11-create-supervisor-context.ps1) · [`21-create-supervisor-context.bat`](./21-create-supervisor-context.bat) |
| **DEV cluster scripts** – recreate the `dev-cluster-01` context and list its nodes | [`dev-cluster-01/`](./dev-cluster-01/) |
| **QA cluster scripts** – recreate the `qa-cluster-02` context and list its nodes | [`qa-cluster-02/`](./qa-cluster-02/) |

This guide uses DEV as the worked example; QA follows the same steps with its own names. Install the tools first with the [VCF CLI and kubectl guide](../41-install-vcf-cli-kubectl/Readme.md).

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Prerequisites](#2-prerequisites)
3. [Targets and Required Values](#3-targets-and-required-values)
4. [Prepare Certificate Trust](#4-prepare-certificate-trust)
5. [Create Contexts on macOS or Linux](#5-create-contexts-on-macos-or-linux)
6. [Create Contexts on Windows](#6-create-contexts-on-windows)
7. [Create Contexts with Scripts](#7-create-contexts-with-scripts)
8. [Verify Access](#8-verify-access)
9. [Manage Existing Contexts](#9-manage-existing-contexts)
10. [Clean Up](#10-clean-up)
11. [Troubleshooting](#11-troubleshooting)
12. [Project Files](#12-project-files)
13. [References](#13-references)

---

## 1. Reference Environment

The commands in this guide were checked with these versions:

| Component | Version |
|-----------|---------|
| VMware Cloud Foundation | 9.1.1.0-545627-2026-09 (recorded in the script headers) |
| VCF CLI on the workstation | v9.1.1.0100.25746586, build date 2026-09-11, macOS `arm64` |
| Command reference | Broadcom VCF Consumption `latest` (VCF Consumption CLI v9.1.1) |

---

## 2. Prerequisites

| Requirement | Details |
|-------------|---------|
| Platform | VCF 9.1.1 with an enabled Supervisor you can reach. |
| Existing resources | The VKS cluster and its Supervisor namespace must exist. You can create the Supervisor context before any cluster exists. |
| Workstation tools | `vcf` and `kubectl` in `PATH`. See the [VCF CLI and kubectl guide](../41-install-vcf-cli-kubectl/Readme.md). |
| Shell | Bash on macOS or Linux, PowerShell 7.0 or later, or Command Prompt for the `.bat` scripts. |
| OpenSSL | Needed by the Bash scripts and the Bash certificate extraction. PowerShell and CMD do not need it. |
| Network | TCP 443 to the Supervisor API, and access to the VKS cluster API recorded in kubeconfig. |
| Identity | vCenter SSO credentials with access to the namespace and cluster. `kubectl get nodes` also needs cluster-level read permission. |
| Certificate trust | A verified PEM certificate or CA chain for the Supervisor endpoint, or a CA the workstation already trusts. See [Section 4](#4-prepare-certificate-trust). |
| Local files | Write access to the VCF CLI configuration and kubeconfig. |

---

## 3. Targets and Required Values

### 3.1. Targets

| Target | Supervisor namespace | Local VCF connection | Kubernetes context |
|--------|----------------------|----------------------|--------------------|
| Supervisor | Not needed | `supervisor` | `supervisor` |
| DEV VKS cluster | `dev-namespace` | `dev-cluster-01` | `dev-cluster-01:dev-cluster-01` |
| QA VKS cluster | `qa-namespace` | `qa-cluster-02` | `qa-cluster-02:qa-cluster-02` |

Every context is created against the **Supervisor control-plane endpoint**, including the VKS cluster contexts. The workload flags pick the cluster inside its namespace. A VKS context name is `<connection>:<cluster>`; this guide uses the same name for both.

You do not need a Supervisor context before you create a VKS cluster context.

### 3.2. Collect the Values

The [Supervisor login procedure][supervisor-login] and the [VKS login procedure][vks-login] list these inputs.

| Input | Value | Where to get it |
|-------|-------|-----------------|
| Supervisor endpoint | Supervisor control-plane IP or FQDN, without `https://` or a path | Supervisor administrator |
| SSO identity | vCenter SSO user name with domain, and password | Administrator who granted your access |
| Supervisor namespace | DEV example: `dev-namespace` | Cluster owner or Supervisor administrator |
| VKS cluster name | DEV example: `dev-cluster-01` | Cluster owner or Supervisor inventory |
| Certificate or CA bundle | Verified PEM file for the Supervisor endpoint | Platform or certificate administrator |
| VKS cluster API address | Expected control-plane address, used to check the result | Cluster owner or administrator |

### 3.3. Set the Shell Variables

Use **one terminal session** for every manual step. Start in the directory that holds this Readme. Replace the example endpoint and user name with your own.

**Bash:**

```bash
# Supervisor connection inputs
SUPERVISOR_API_ENDPOINT=supervisor.example.com
VCF_CLI_VSPHERE_USERNAME=operator@example.com
CERTIFICATE_FILE=./supervisor-ca.pem

# VKS cluster inputs (DEV)
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01
```

**PowerShell 7:**

```powershell
# Supervisor connection inputs
$SUPERVISOR_API_ENDPOINT = 'supervisor.example.com'
$VCF_CLI_VSPHERE_USERNAME = 'operator@example.com'
$CERTIFICATE_FILE = './supervisor-ca.pem'

# VKS cluster inputs (DEV)
$CLUSTER_NAMESPACE = 'dev-namespace'
$CLUSTER_NAME = 'dev-cluster-01'
```

These lines only set variables; they do not log in. For QA, set the namespace to `qa-namespace` and the cluster to `qa-cluster-02`. Use a certificate path without spaces in Bash.

The commands prompt for the SSO password. If `VCF_CLI_VSPHERE_PASSWORD` is already set, the VCF CLI uses it. The scripts in [Section 7](#7-create-contexts-with-scripts) have their own settings and ignore these variables.

---

## 4. Prepare Certificate Trust

### 4.1. Choose a Trust Method

Pick one method for each connection. The manual steps use an explicit certificate file.

| Method | What you prepare | Option on `vcf context create` |
|--------|------------------|--------------------------------|
| **Explicit certificate** (recommended) | A verified PEM certificate or full CA chain in `CERTIFICATE_FILE` | `--ca-certificate <file>` |
| **Operating-system trust** | The signing CA is already trusted by the workstation | Leave out `--ca-certificate`; see [KB 460364][certificate-kb] |
| **Skip verification** (lab or troubleshooting only) | Nothing | `--insecure-skip-tls-verify` in place of `--ca-certificate` |

> **Note:** With `--insecure-skip-tls-verify` traffic is still encrypted, but the server identity is not checked. Do not use it in production.

### 4.2. Get the CA Bundle

Follow [Configure Secure Login for vSphere Supervisor][secure-login], section **Supervisor CA Certificate**.

1. Ask your administrator which CA signs the Supervisor certificate, and get its PEM chain.
2. If the vCenter CA signs it, follow [KB 330833][root-ca]: open the vCenter base URL, select **Download trusted root CA certificates**, and extract the ZIP. Use the certificate files, not the revocation lists (CRLs).
3. Save the root and intermediate certificates in PEM format as `./supervisor-ca.pem`, or point `CERTIFICATE_FILE` at your bundle. A custom CA needs its own chain.

**Check:** `CERTIFICATE_FILE` points at a readable PEM file. See [KB 460364][certificate-kb] for full-chain requirements.

> **Note:** The vCenter URL you download from is not the Supervisor endpoint you pass to `vcf context create`.

### 4.3. Extract the Supervisor Certificate (Alternative)

If you have no CA bundle, you can save the certificate the Supervisor presents. This gets one server certificate only, not a full chain, and does not prove the endpoint's identity. Compare it with a fingerprint from your administrator before you trust it.

**macOS or Linux (Bash with OpenSSL):**

```bash
# Save the Supervisor server certificate as PEM
openssl s_client -connect ${SUPERVISOR_API_ENDPOINT}:443 -showcerts </dev/null 2>/dev/null | openssl x509 -outform PEM > ${CERTIFICATE_FILE}
```

**Windows (PowerShell 7, no OpenSSL needed):**

```powershell
# Open a TLS connection that accepts the presented certificate
$tcp = [Net.Sockets.TcpClient]::new($SUPERVISOR_API_ENDPOINT, 443)
$tls = [Net.Security.SslStream]::new($tcp.GetStream(), $false, { $true })
$tls.AuthenticateAsClient($SUPERVISOR_API_ENDPOINT)

# Read the server certificate and write it as PEM
$certificate = [Security.Cryptography.X509Certificates.X509Certificate2]::new($tls.RemoteCertificate)
$base64 = [Convert]::ToBase64String($certificate.RawData, [Base64FormattingOptions]::InsertLineBreaks)
Set-Content -LiteralPath $CERTIFICATE_FILE -Value "-----BEGIN CERTIFICATE-----`n$base64`n-----END CERTIFICATE-----" -Encoding ascii

# Close the connection and release the certificate
$tls.Dispose(); $tcp.Dispose(); $certificate.Dispose()
```

The Bash and PowerShell scripts use these same methods.

### 4.4. Context-Creation Arguments

The [`vcf context create` reference][context-create] defines these options. They are the same in Bash and PowerShell; only the variable and line-continuation syntax changes.

| Argument | Meaning |
|----------|---------|
| `supervisor` or `CLUSTER_NAME` after `create` | Name of the local VCF connection. It does not create a cluster. |
| `--endpoint` | Supervisor control-plane endpoint, for both connection types |
| `--username` | vCenter SSO user |
| `--type k8s` | Kubernetes connection type |
| `--auth-type basic` | Use vCenter SSO explicitly; see [KB 417617][basic-auth] |
| `--ca-certificate` | Path to the verified PEM certificate or CA bundle |
| `--workload-cluster-namespace` | Namespace that holds the VKS cluster (VKS contexts only) |
| `--workload-cluster-name` | VKS cluster to connect to (VKS contexts only) |

---

## 5. Create Contexts on macOS or Linux

Run these commands in **Bash**, in the same session where you completed [Section 3.3](#33-set-the-shell-variables) and [Section 4](#4-prepare-certificate-trust).

| You need | Run |
|----------|-----|
| Supervisor only | Steps 5.1 to 5.3 |
| DEV cluster only | Steps 5.1, 5.4 and 5.5 |
| Both | Steps 5.1 to 5.5 (the DEV context ends up selected) |

### 5.1. Check Tools, Certificate and Existing Contexts

```bash
# Show the VCF CLI and kubectl versions
vcf version
kubectl version --client

# Confirm the certificate file exists
ls -l ${CERTIFICATE_FILE}

# List existing VCF connections and Kubernetes contexts
vcf context list --wide
kubectl config get-contexts
```

**Check:** both tools answer and the certificate file exists. If a working context already exists, skip its create step and just select it. To change its endpoint or user, delete it first ([Section 10](#10-clean-up)).

### 5.2. Create the Supervisor Context

Official procedure: [Connect to the Supervisor as a vCenter Single Sign-On User][supervisor-login].

```bash
# Create the Supervisor context with SSO and certificate verification
vcf context create supervisor \
    --endpoint https://${SUPERVISOR_API_ENDPOINT} \
    --username ${VCF_CLI_VSPHERE_USERNAME} \
    --ca-certificate ${CERTIFICATE_FILE} \
    --type k8s \
    --auth-type basic
```

Enter the SSO password when prompted.

**Check:** the command ends without a TLS, authentication or permission error. Fix any error before you go on.

### 5.3. Select the Supervisor and Verify

```bash
# Select the Supervisor for the VCF CLI and for kubectl
vcf context use supervisor
kubectl config use-context supervisor

# Show the active context and its API server
kubectl config current-context
kubectl config view --minify -o jsonpath="{.clusters[0].cluster.server}"

# List the Supervisor nodes
kubectl get nodes
```

**Check:** the current context is `supervisor`, the server is your Supervisor endpoint, and the node list comes back.

### 5.4. Create the DEV Cluster Context

Official procedure: [Log in to a VKS Cluster Using vCenter Single Sign-On Credentials][vks-login]. The cluster must already exist in its namespace.

```bash
# Create the DEV context through the Supervisor endpoint
vcf context create ${CLUSTER_NAME} \
    --endpoint https://${SUPERVISOR_API_ENDPOINT} \
    --username ${VCF_CLI_VSPHERE_USERNAME} \
    --workload-cluster-namespace ${CLUSTER_NAMESPACE} \
    --workload-cluster-name ${CLUSTER_NAME} \
    --ca-certificate ${CERTIFICATE_FILE} \
    --type k8s \
    --auth-type basic
```

Enter the SSO password when prompted. The endpoint is still the Supervisor; the workload flags pick the cluster.

### 5.5. Select the DEV Cluster and Verify

```bash
# List contexts to get the exact VKS context name
vcf context list --wide

# Select the DEV context for the VCF CLI and for kubectl
vcf context use ${CLUSTER_NAME}:${CLUSTER_NAME}
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

# Show the active context and its API server
kubectl config current-context
kubectl config view --minify -o jsonpath="{.clusters[0].cluster.server}"

# List the DEV cluster nodes
kubectl get nodes
```

**Check:** the current context is `dev-cluster-01:dev-cluster-01`, the server is the DEV cluster API address, and the nodes are DEV nodes. If the listed name differs, use that exact name.

**For QA:** set `CLUSTER_NAMESPACE=qa-namespace` and `CLUSTER_NAME=qa-cluster-02`, then repeat steps 5.4 and 5.5. Expect `qa-cluster-02:qa-cluster-02`.

---

## 6. Create Contexts on Windows

Run these commands in **PowerShell 7**, in the same session where you completed [Section 3.3](#33-set-the-shell-variables) and [Section 4](#4-prepare-certificate-trust).

| You need | Run |
|----------|-----|
| Supervisor only | Steps 6.1 to 6.3 |
| DEV cluster only | Steps 6.1, 6.4 and 6.5 |
| Both | Steps 6.1 to 6.5 (the DEV context ends up selected) |

> **Note:** PowerShell does not stop when a native command such as `vcf` fails. Read each result before you run the next step.

### 6.1. Check Tools, Certificate and Existing Contexts

```powershell
# Show the VCF CLI and kubectl versions
vcf version
kubectl version --client

# Confirm the certificate file exists
Get-Item -LiteralPath $CERTIFICATE_FILE

# List existing VCF connections and Kubernetes contexts
vcf context list --wide
kubectl config get-contexts
```

**Check:** both tools answer and the certificate file exists.

### 6.2. Create the Supervisor Context

Official procedure: [Connect to the Supervisor as a vCenter Single Sign-On User][supervisor-login].

```powershell
# Create the Supervisor context with SSO and certificate verification
vcf context create supervisor `
    --endpoint https://$SUPERVISOR_API_ENDPOINT `
    --username $VCF_CLI_VSPHERE_USERNAME `
    --ca-certificate $CERTIFICATE_FILE `
    --type k8s `
    --auth-type basic
```

Enter the SSO password when prompted.

**Check:** the command ends without a TLS, authentication or permission error.

### 6.3. Select the Supervisor and Verify

```powershell
# Select the Supervisor for the VCF CLI and for kubectl
vcf context use supervisor
kubectl config use-context supervisor

# Show the active context and its API server
kubectl config current-context
kubectl config view --minify -o jsonpath="{.clusters[0].cluster.server}"

# List the Supervisor nodes
kubectl get nodes
```

**Check:** the current context is `supervisor`, the server is your Supervisor endpoint, and the node list comes back.

### 6.4. Create the DEV Cluster Context

Official procedure: [Log in to a VKS Cluster Using vCenter Single Sign-On Credentials][vks-login].

```powershell
# Create the DEV context through the Supervisor endpoint
vcf context create $CLUSTER_NAME `
    --endpoint https://$SUPERVISOR_API_ENDPOINT `
    --username $VCF_CLI_VSPHERE_USERNAME `
    --workload-cluster-namespace $CLUSTER_NAMESPACE `
    --workload-cluster-name $CLUSTER_NAME `
    --ca-certificate $CERTIFICATE_FILE `
    --type k8s `
    --auth-type basic
```

Enter the SSO password when prompted.

### 6.5. Select the DEV Cluster and Verify

```powershell
# List contexts to get the exact VKS context name
vcf context list --wide

# Select the DEV context for the VCF CLI and for kubectl
vcf context use "$($CLUSTER_NAME):$CLUSTER_NAME"
kubectl config use-context "$($CLUSTER_NAME):$CLUSTER_NAME"

# Show the active context and its API server
kubectl config current-context
kubectl config view --minify -o jsonpath="{.clusters[0].cluster.server}"

# List the DEV cluster nodes
kubectl get nodes
```

**Check:** the current context is `dev-cluster-01:dev-cluster-01`, the server is the DEV cluster API address, and the nodes are DEV nodes.

**For QA:** set `$CLUSTER_NAMESPACE = 'qa-namespace'` and `$CLUSTER_NAME = 'qa-cluster-02'`, then repeat steps 6.4 and 6.5. Expect `qa-cluster-02:qa-cluster-02`.

---

## 7. Create Contexts with Scripts

Each target has three scripts that do the same job: one for Bash, one for PowerShell 7 and one for Command Prompt. Pick one per target. Run them from the directory that holds this Readme.

> **Note:** Each script **deletes** its named local context with `-y`, then creates it again. Edit the endpoint and credentials at the top of the script before you run it.

### 7.1. Supervisor

| Script | Run |
|--------|-----|
| [`01-create-supervisor-context.sh`](./01-create-supervisor-context.sh) – Bash, verifies the certificate | `bash ./01-create-supervisor-context.sh` |
| [`11-create-supervisor-context.ps1`](./11-create-supervisor-context.ps1) – PowerShell 7, verifies the certificate | `pwsh -File ./11-create-supervisor-context.ps1` |
| [`21-create-supervisor-context.bat`](./21-create-supervisor-context.bat) – CMD, skips certificate verification | `21-create-supervisor-context.bat` |

### 7.2. DEV VKS Cluster

| Script | Run |
|--------|-----|
| [`01-create-vks-cluster-context.sh`](./dev-cluster-01/01-create-vks-cluster-context.sh) – Bash | `bash ./dev-cluster-01/01-create-vks-cluster-context.sh` |
| [`11-create-vks-cluster-context.ps1`](./dev-cluster-01/11-create-vks-cluster-context.ps1) – PowerShell 7 | `pwsh -File ./dev-cluster-01/11-create-vks-cluster-context.ps1` |
| [`21-create-vks-cluster-context.bat`](./dev-cluster-01/21-create-vks-cluster-context.bat) – CMD, skips certificate verification | `dev-cluster-01\21-create-vks-cluster-context.bat` |

### 7.3. QA VKS Cluster

| Script | Run |
|--------|-----|
| [`01-create-vks-cluster-context.sh`](./qa-cluster-02/01-create-vks-cluster-context.sh) – Bash | `bash ./qa-cluster-02/01-create-vks-cluster-context.sh` |
| [`11-create-vks-cluster-context.ps1`](./qa-cluster-02/11-create-vks-cluster-context.ps1) – PowerShell 7 | `pwsh -File ./qa-cluster-02/11-create-vks-cluster-context.ps1` |
| [`21-create-vks-cluster-context.bat`](./qa-cluster-02/21-create-vks-cluster-context.bat) – CMD, skips certificate verification | `qa-cluster-02\21-create-vks-cluster-context.bat` |

### 7.4. What the Scripts Do

| Stage | Bash | PowerShell 7 | CMD |
|-------|------|--------------|-----|
| Check tools | `vcf`, `kubectl`, `openssl` | `vcf`, `kubectl` | `vcf`, `kubectl` |
| Certificate | Saves the server certificate to `/tmp/SUPERVISOR.crt` | Saves it to `SUPERVISOR.crt` in the OS temp folder | None; uses `--insecure-skip-tls-verify` |
| Replace the context | `vcf context delete <name> -y`, then `vcf context create … --auth-type basic` | Same | Same |
| Select | `kubectl config use-context` | Same | Same |
| Verify | `kubectl config get-contexts`, then one `kubectl get nodes` | Same | Same |
| Error handling | `set -euo pipefail`; stops on the first error | Does not check each native command's exit code | Does not check each command's exit code |

The scripts check the nodes once and do not wait for `Ready`. A final success message alone does not prove access; read the node list.

The lab settings in the scripts are Supervisor endpoint `192.168.208.4` and SSO user `labadministrator@vsphere.local`. DEV uses `dev-namespace` / `dev-cluster-01`; QA uses `qa-namespace` / `qa-cluster-02`.

> **Note:** The scripts hold the SSO password in plain text. Do not share or commit them with a real password, and rotate it if it is exposed.

The Bash and PowerShell scripts share one temporary certificate file. Run them one at a time.

---

## 8. Verify Access

Check three things: **the selected context**, **its API server** and **the node list**. The VCF CLI default and the kubectl context are separate settings; the scripts set only the kubectl context.

| Check | Success condition |
|-------|-------------------|
| Local connection | The entry appears in `vcf context list --wide`. |
| kubectl selection | `kubectl config current-context` shows the target, and its server is that target's API. |
| API access | `kubectl get nodes` succeeds and shows the expected node names. |
| Node readiness | The nodes show `Ready`. `kubectl get nodes` does not wait for it. |
| VCF CLI selection | After `vcf context use`, the current entry is the target. |

A `Forbidden` error means login worked but the user cannot list nodes. Namespace access alone may not include that permission. `NotReady` nodes point to a cluster health problem, not a context problem.

See [Configure Access to Multiple Clusters][kube-contexts] and the [`kubectl get` reference][kubectl-get].

---

## 9. Manage Existing Contexts

These are separate commands, not a sequence. See the [context command reference][context-reference].

| Task | Command |
|------|---------|
| List connections and endpoints | `vcf context list --wide` |
| Show the current VCF CLI context | `vcf context list --current` |
| Show one connection's settings | `vcf context get supervisor` |
| Switch the VCF CLI context | `vcf context use supervisor` |
| Clear the VCF CLI context | `vcf context unset supervisor` |
| Refresh an expired login | `vcf context refresh dev-cluster-01:dev-cluster-01` |
| Delete a connection | `vcf context delete supervisor` |

Use the **exact** context name from `vcf context list --wide` when you refresh. After a refresh, select the context again and repeat [Section 8](#8-verify-access).

> **Note:** `vcf context get` output and the VCF configuration file can contain authentication data. Do not share them.

---

## 10. Clean Up

Deleting a context removes only local access settings. It does not delete the Supervisor, the namespace or the VKS cluster.

```bash
# Review the connections before you delete one
vcf context list --wide
```

| Connection | Command |
|------------|---------|
| Supervisor | `vcf context delete supervisor` |
| DEV | `vcf context delete dev-cluster-01` |
| QA | `vcf context delete qa-cluster-02` |

Add `-y` to skip the prompt and remove the related contexts too; the scripts already use it. Add `--skip-delete-kubeconfig-context` to keep the kubeconfig entry. Do not delete the whole kubeconfig file, because it can hold other clusters.

```bash
# Review what is left
vcf context list --wide
kubectl config get-contexts
```

If you deleted the active context, select another one. Delete saved certificate files only when no remaining connection uses them.

---

## 11. Troubleshooting

| Symptom | Check or action |
|---------|-----------------|
| Context already exists | Select the working one, or delete only that connection ([Section 10](#10-clean-up)). |
| Certificate file not found | Set `CERTIFICATE_FILE` and check the path from the terminal's current directory. |
| `x509: certificate signed by unknown authority` | Supply the full CA chain or use OS trust; see [KB 460364][certificate-kb]. One server certificate may not be enough. |
| Certificate host name mismatch | Use an endpoint the certificate covers, or ask the administrator to fix the certificate. |
| A browser or OIDC login opens | Add `--auth-type basic`; see [KB 417617][basic-auth]. |
| `exec: executable vcf not found` from kubectl | Put `vcf` in `PATH`; kubeconfig calls it to authenticate. |
| Login has expired | Refresh the exact context ([Section 9](#9-manage-existing-contexts)), select it again and verify. |
| `Forbidden` when listing nodes | Ask for cluster-level node read permission. |
| Wrong API server or node names | Check `kubectl config current-context` and select the right context. |
| VKS context is missing | Confirm the create step succeeded, the cluster and namespace exist, and your user has access. |
| Connection timeout | Check DNS, routing and firewalls to the Supervisor and the VKS cluster API. |
| Shell variables do not change a script | Scripts use their own settings; edit them at the top of the script. |
| Bash script stops at certificate retrieval | Check TCP 443, OpenSSL and write access to `/tmp/SUPERVISOR.crt`. The script stops before it deletes any context. |
| A Windows script keeps going after an error | Read each command's output and verify access by hand. |
| Nodes show `NotReady` | The context works; investigate cluster health separately. |

---

## 12. Project Files

### 12.1. Layout

```text
.
├── Readme.md
├── 01-create-supervisor-context.sh
├── 11-create-supervisor-context.ps1
├── 21-create-supervisor-context.bat
├── dev-cluster-01/
│   ├── 01-create-vks-cluster-context.sh
│   ├── 11-create-vks-cluster-context.ps1
│   └── 21-create-vks-cluster-context.bat
└── qa-cluster-02/
    ├── 01-create-vks-cluster-context.sh
    ├── 11-create-vks-cluster-context.ps1
    └── 21-create-vks-cluster-context.bat
```

DEV and QA use the same script names; the folder picks the cluster.

### 12.2. Local Files Created or Changed

| File | Written by | Purpose |
|------|------------|---------|
| `~/.config/vcf/config.yaml` (Windows: `%USERPROFILE%\.config\vcf\config.yaml`) | VCF CLI | Local connection settings; see the [Quick Start Guide][quick-start] |
| `~/.kube/config`, or the files in `KUBECONFIG` | VCF CLI, kubectl | Clusters, users, contexts and the active context |
| `/tmp/SUPERVISOR.crt` | Bash scripts | Saved certificate, replaced on each run |
| `SUPERVISOR.crt` in the OS temp folder | PowerShell scripts | Saved certificate, replaced on each run |
| `./supervisor-ca.pem` | You (manual steps) | Certificate file for `--ca-certificate` |

Protect the VCF configuration and kubeconfig; they can contain authentication data.

---

## 13. References

- [Connect to the Supervisor as a vCenter Single Sign-On User][supervisor-login]
- [Log in to a VKS Cluster Using vCenter Single Sign-On Credentials][vks-login]
- [Configure Secure Login for vSphere Supervisor][secure-login]
- [KB 330833 – Certificate Download in Small Deployments][root-ca]
- [VCF CLI context create][context-create]
- [VCF CLI context use][context-use]
- [VCF CLI Context Command Reference][context-reference]
- [VCF CLI Quick Start Guide][quick-start]
- [KB 417617 – Use vCenter SSO Authentication][basic-auth]
- [KB 460364 – Troubleshooting x509 Certificate Signed by Unknown Authority][certificate-kb]
- [Configure Access to Multiple Clusters][kube-contexts]

[supervisor-login]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/managing-vsphere-kuberenetes-service-clusters-and-workloads/configuring-identity-and-access-for-tkg-service-clusters/connecting-to-vsphere-with-tanzu-clusters/connect-to-the-supervisor-cluster-as-a-vcenter-single-sign-on-user.html
[vks-login]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/managing-vsphere-kuberenetes-service-clusters-and-workloads/configuring-identity-and-access-for-tkg-service-clusters/connecting-to-vsphere-with-tanzu-clusters/connect-to-a-tkg-service-cluster-as-a-vcenter-single-sign-on-user-with-kubectl/log-in-using-credentials.html
[secure-login]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/managing-vsphere-kuberenetes-service-clusters-and-workloads/configuring-identity-and-access-for-tkg-service-clusters/connecting-to-vsphere-with-tanzu-clusters/configure-secure-login-for-vsphere-with-kubernetes-clusters.html
[root-ca]: https://knowledge.broadcom.com/external/article?articleNumber=330833#certificate_download_in_small_deployments
[context-create]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/consumer-interfaces-in-vcf/installing-and-using-vcf-cli-v9/command-reference2/system-commands(1)/context2.html#GUID-c8090605-156e-4abd-951f-658965562e27-en_id-b8cd7cc9-0cfc-40ca-ffc1-71747443ecdf
[context-use]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/consumer-interfaces-in-vcf/installing-and-using-vcf-cli-v9/command-reference2/system-commands(1)/context2.html#GUID-c8090605-156e-4abd-951f-658965562e27-en_id-54ea4830-8080-4be4-abe9-7f472b23913c
[context-reference]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/consumer-interfaces-in-vcf/installing-and-using-vcf-cli-v9/command-reference2/system-commands(1)/context2.html
[quick-start]: https://developer.broadcom.com/xapis/vcf-cli-api/latest/api-docs.html
[basic-auth]: https://knowledge.broadcom.com/external/article/417617
[certificate-kb]: https://knowledge.broadcom.com/external/article/460364/troubleshooting-x509-certificate-signed.html
[kube-contexts]: https://kubernetes.io/docs/tasks/access-application-cluster/configure-access-multiple-clusters/

