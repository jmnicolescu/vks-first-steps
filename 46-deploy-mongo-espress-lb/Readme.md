<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-12-01"
description: Deploy MongoDB and Mongo Express on the DEV and QA VKS clusters in VCF 9.1.1, with persistent storage and a LoadBalancer web interface, by hand with kubectl, with Bash, PowerShell 7 and Command Prompt scripts, or with Terraform.
keywords: VCF 9.1.1, VKS, Kubernetes, MongoDB, Mongo Express, LoadBalancer, PersistentVolumeClaim, kubectl, Terraform
lang: en
-->

# Deploy MongoDB and Mongo Express on VKS

This guide shows how to deploy **MongoDB** and **Mongo Express** on existing **VKS clusters** in VMware Cloud Foundation (VCF) 9.1.1. MongoDB keeps its data on a **persistent volume**, and Mongo Express publishes a web interface through a **LoadBalancer Service on TCP 8081**.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. This is a stateful application test: it runs on the clusters built in the earlier projects and checks storage, load balancing and workload access end to end.

## Project Overview

**Deployment objective:** Run a two-tier MongoDB and Mongo Express application in its own namespace on each VKS cluster, with a bound 5 GiB PVC and a reachable web URL. A working deployment proves that the cluster's storage, image pulls and LoadBalancer integration are ready for real workloads.

**Project scope:** Three ways to reach the same result (kubectl with the supplied YAML, scripts in Bash, PowerShell 7 and Command Prompt, or Terraform), backed by step-by-step procedures, validation checks, namespace reports and browser screenshots for DEV and QA.

| What | Where |
|------|-------|
| **Manual steps** – apply the YAML with kubectl, verify and clean up | This guide |
| **Deployment files** – namespace, Secret, PVC, MongoDB and Mongo Express manifests | [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) · [`qa-cluster-02/deployment-files/`](./qa-cluster-02/deployment-files/) |
| **Scripts** – create the cluster context, deploy and delete the application (Bash, PowerShell 7, CMD) | [`dev-cluster-01/`](./dev-cluster-01/) · [`qa-cluster-02/`](./qa-cluster-02/) |
| **Terraform** – the same application as Infrastructure as Code, one root per cluster | [`dev-cluster-01/terraform-deploy-mongo-express-lb/`](./dev-cluster-01/terraform-deploy-mongo-express-lb/) · [`qa-cluster-02/terraform-deploy-mongo-express-lb/`](./qa-cluster-02/terraform-deploy-mongo-express-lb/) |
| **Reporting scripts** – as-built report of the application namespace | [`dev-cluster-01/91-document-application-namespace.sh`](./dev-cluster-01/91-document-application-namespace.sh) · [`qa-cluster-02/91-document-application-namespace.sh`](./qa-cluster-02/91-document-application-namespace.sh) |
| **Output** – saved reports, screenshots and Terraform transcripts | [Section 13](#13-output) |

This guide uses DEV as the worked example; QA follows the same steps with its own directory and names.

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Prerequisites](#2-prerequisites)
3. [Application Architecture](#3-application-architecture)
4. [Targets and Settings](#4-targets-and-settings)
5. [Prepare Workload Access](#5-prepare-workload-access)
6. [Deploy Manually with kubectl](#6-deploy-manually-with-kubectl)
7. [Deploy with Scripts](#7-deploy-with-scripts)
8. [Deploy with Terraform](#8-deploy-with-terraform)
9. [Verify the Deployment](#9-verify-the-deployment)
10. [Clean Up](#10-clean-up)
11. [Troubleshooting](#11-troubleshooting)
12. [Project Files](#12-project-files)
13. [Output](#13-output)
14. [References](#14-references)

---

## 1. Reference Environment

The deployment was built and tested with these versions:

| Component | Version or value |
|-----------|------------------|
| VMware Cloud Foundation | 9.1.1.0-545627-2026-09 (recorded in the script headers) |
| VKS clusters | `dev-cluster-01` and `qa-cluster-02` (existing; created in [project 44](../44-create-vks-cluster/Readme.md)) |
| MongoDB image | `mongo:9.0.8`, 1 replica, TCP 27017 |
| Mongo Express image | `mongo-express:1.0.2-20-alpine3.19`, 2 replicas, TCP 8081 |
| StorageClass | `vsan-default-storage-policy` |
| Terraform | `>= 1.5.0`, provider `hashicorp/kubernetes ~> 3.0` |

---

## 2. Prerequisites

| Requirement | Details |
|-------------|---------|
| VKS cluster | The target cluster and its Supervisor namespace exist, with ready worker nodes. |
| Workstation tools | `vcf` and `kubectl` in `PATH`. See the [VCF CLI and kubectl guide](../41-install-vcf-cli-kubectl/Readme.md). |
| Shell | Bash (with OpenSSL) on macOS or Linux, PowerShell 7.0 or later, or Command Prompt for the `.bat` scripts. |
| Terraform (optional) | Terraform 1.5.0 or later, with access to the Terraform Registry for `terraform init`. |
| Permissions | Rights to manage namespaces, Secrets, ConfigMaps, PVCs, Deployments and Services in the workload cluster. |
| Storage | A StorageClass with dynamic provisioning and at least 5 GiB free. |
| Load balancer | Working VKS LoadBalancer integration with a free external IP. |
| Network | Workstation access to the Supervisor and cluster APIs and to the LoadBalancer IP on TCP 8081. Worker nodes can pull both images. |

> **Note:** The Mongo Express image is [marked deprecated on Docker Hub][mongo-express], and the web interface uses plain HTTP. Use it on a trusted lab network only.

---

## 3. Application Architecture

```mermaid
flowchart TD
  CLIENT["Browser<br/>HTTP :8081"] --> WEB["mongo-express-service<br/>LoadBalancer :8081"]
  subgraph APP["VKS application namespace: DEV or QA"]
    WEB --> PODS["Mongo Express<br/>2 replicas"]
    PODS --> DB["mongodb-service<br/>ClusterIP :27017"]
    DB --> MONGO["MongoDB<br/>1 replica"]
    MONGO -. "Persistent files at /data/db" .-> PVC["mongodb-pvc<br/>5 GiB, ReadWriteOnce"]
  end
  classDef app fill:#e7f1ff,stroke:#245888,color:#102c46
  classDef storage fill:#fff1d6,stroke:#946a17,color:#46320a
  class WEB,PODS,DB,MONGO app
  class PVC storage
```

Solid arrows show the request path; the dashed arrow shows the storage mount. MongoDB has no external address.

| Resource | Purpose |
|----------|---------|
| Namespace | `dev-mongodb-lb` or `qa-mongodb-lb`, with Pod Security labels. |
| `mongodb-secret` | MongoDB root user and password, and the Mongo Express web password. |
| `mongodb-pvc` | 5 GiB, `ReadWriteOnce`, mounted at `/data/db`. |
| `mongodb-deployment` | One MongoDB replica, `Recreate` strategy. |
| `mongodb-service` | Internal `ClusterIP` Service on TCP 27017. |
| `mongodb-configmap` | Database host name and connection settings for Mongo Express. |
| `mongo-express-deployment` | Two Mongo Express replicas on TCP 8081. |
| `mongo-express-service` | `LoadBalancer` Service on TCP 8081. |

Both Deployments use TCP startup, readiness and liveness probes. Keep MongoDB at **one replica**: the single `ReadWriteOnce` volume does not support a replica set.

---

## 4. Targets and Settings

### 4.1. Targets

| Target | Directory | Supervisor namespace | Application namespace | Kubernetes context |
|--------|-----------|----------------------|-----------------------|--------------------|
| DEV | `dev-cluster-01/` | `dev-namespace` | `dev-mongodb-lb` | `dev-cluster-01:dev-cluster-01` |
| QA | `qa-cluster-02/` | `qa-namespace` | `qa-mongodb-lb` | `qa-cluster-02:qa-cluster-02` |

Use **one deployment method per application namespace**: kubectl, scripts or Terraform.

### 4.2. Script Settings

Edit these values at the top of each script before you run it.

| Setting | Purpose |
|---------|---------|
| `SUPERVISOR_API_ENDPOINT` | Supervisor address used to log in. |
| `VCF_CLI_VSPHERE_USERNAME`, `VCF_CLI_VSPHERE_PASSWORD` | vCenter SSO credentials for the context scripts. |
| `CLUSTER_NAMESPACE`, `CLUSTER_NAME` | Supervisor namespace and VKS cluster. |
| `NAMESPACE` | Application namespace. |
| `STORAGE_CLASS` | StorageClass for `mongodb-pvc`. |
| `ROLLOUT_TIMEOUT`, `LOAD_BALANCER_TIMEOUT` | Wait times, `300s` each. |

### 4.3. Credentials

The Secret holds three values: `mongo-root-username`, `mongo-root-password` and `mongo-express-password`. The web user name is set in the Mongo Express Deployment.

- **MongoDB root credentials** let Mongo Express connect to the database.
- **Web credentials** let you sign in to Mongo Express in the browser.

Set your own values before the first deployment. Base64 in a Secret is encoding, not encryption.

> **Note:** MongoDB creates the root user only on first start. Changing the Secret later does not change a user already stored on the PVC. See the [MongoDB image documentation][mongo].

---

## 5. Prepare Workload Access

Create the DEV cluster context once. Run from the directory that holds this Readme.

| Platform | Command |
|----------|---------|
| macOS or Linux | `bash ./dev-cluster-01/01-create-vks-cluster-context.sh` |
| PowerShell 7 | `pwsh -File ./dev-cluster-01/11-create-vks-cluster-context.ps1` |
| Command Prompt | `dev-cluster-01\21-create-vks-cluster-context.bat` |

The script recreates the local `dev-cluster-01` context, selects `dev-cluster-01:dev-cluster-01` and lists the nodes. If the context already exists, refresh it instead:

```bash
# Refresh the DEV cluster login
vcf context refresh dev-cluster-01
```

**Check:** `kubectl get nodes` lists the DEV worker nodes as `Ready`. For details, see the [context guide](../42-create-vks-context/Readme.md).

---

## 6. Deploy Manually with kubectl

Apply the reviewed YAML in `dev-cluster-01/deployment-files/`. These commands work in Bash and PowerShell.

1. **Select the DEV cluster.**

   ```bash
   # Use the DEV workload context
   kubectl config use-context dev-cluster-01:dev-cluster-01
   ```

2. **Create the namespace, Secret and PVC.**

   ```bash
   # Namespace with Pod Security labels
   kubectl apply -f dev-cluster-01/deployment-files/10-dev-mongodb-lb-namespace.yaml

   # MongoDB and web credentials
   kubectl apply -f dev-cluster-01/deployment-files/11-dev-mongodb-lb-secret.yaml

   # 5 GiB persistent volume claim
   kubectl apply -f dev-cluster-01/deployment-files/12-dev-mongodb-lb-pvc.yaml
   ```

3. **Deploy MongoDB.**

   ```bash
   # MongoDB Deployment, Service and ConfigMap
   kubectl apply -f dev-cluster-01/deployment-files/13-dev-mongodb-lb-deployment.yaml

   # Wait for the MongoDB rollout
   kubectl rollout status deployment/mongodb-deployment -n dev-mongodb-lb --timeout=300s
   ```

4. **Deploy Mongo Express.**

   ```bash
   # Mongo Express Deployment and LoadBalancer Service
   kubectl apply -f dev-cluster-01/deployment-files/14-dev-mongodb-lb-mongoexpress-deployment.yaml

   # Wait for the Mongo Express rollout
   kubectl rollout status deployment/mongo-express-deployment -n dev-mongodb-lb --timeout=300s

   # Wait for the external IP
   kubectl wait service/mongo-express-service -n dev-mongodb-lb --for='jsonpath={.status.loadBalancer.ingress[0].ip}' --timeout=300s
   ```

**Check:** continue with [Section 9](#9-verify-the-deployment).

---

## 7. Deploy with Scripts

Each deployment script refreshes the login, selects the cluster, writes the five YAML files to `deployment-files/`, applies them in order, waits for the rollouts and the external IP, and prints the web URL.

| Platform | Deploy | Delete |
|----------|--------|--------|
| macOS or Linux | [`02-deploy-mongo-express-lb.sh`](./dev-cluster-01/02-deploy-mongo-express-lb.sh) | [`03-delete-mongo-express-lb.sh`](./dev-cluster-01/03-delete-mongo-express-lb.sh) |
| PowerShell 7 | [`12-deploy-mongo-express-lb.ps1`](./dev-cluster-01/12-deploy-mongo-express-lb.ps1) | [`13-delete-mongo-express-lb.ps1`](./dev-cluster-01/13-delete-mongo-express-lb.ps1) |
| Command Prompt | [`22-deploy-mongo-express-lb.bat`](./dev-cluster-01/22-deploy-mongo-express-lb.bat) | [`23-delete-mongo-express-lb.bat`](./dev-cluster-01/23-delete-mongo-express-lb.bat) |

Run from the directory that holds this Readme:

```bash
# Bash: deploy DEV and print the web URL
bash ./dev-cluster-01/02-deploy-mongo-express-lb.sh
```

```powershell
# PowerShell 7: deploy DEV and print the web URL
pwsh -File ./dev-cluster-01/12-deploy-mongo-express-lb.ps1
```

```bat
REM Command Prompt: deploy DEV and print the web URL
dev-cluster-01\22-deploy-mongo-express-lb.bat
```

> **Note:** The scripts overwrite all five files in `deployment-files/` on every run. Make lasting changes in the script templates, not in the YAML.

For QA, use the same file names in `qa-cluster-02/`.

---

## 8. Deploy with Terraform

DEV and QA each have their own Terraform root with separate local state. Terraform talks to the Kubernetes API directly; it does not use the YAML files or the scripts.

### 8.1. Configuration

| File | Purpose |
|------|---------|
| `providers.tf` | Terraform and provider versions; kubeconfig path and context. |
| `variables.tf` | Input declarations, including sensitive passwords. |
| `main.tf` | The eight application resources, with rollout and LoadBalancer waits. |
| `outputs.tf` | `load_balancer_ip` and `app_url`. |

Set the inputs declared in `variables.tf`:

| Variable | DEV | QA |
|----------|-----|----|
| `kubeconfig_path` | `~/.kube/config` | `~/.kube/config` |
| `kubernetes_context` | `dev-cluster-01:dev-cluster-01` | `qa-cluster-02:qa-cluster-02` |
| `namespace` | `dev-mongodb-lb` | `qa-mongodb-lb` |
| `storage_class` / `storage_size` | `vsan-default-storage-policy` / `5Gi` | same |
| `mongodb_image` / `mongodb_replicas` | `mongo:9.0.8` / `1` | same |
| `mongo_express_image` / `mongo_express_replicas` | `mongo-express:1.0.2-20-alpine3.19` / `2` | same |
| `mongodb_username`, `mongodb_password` | your values | your values |
| `mongo_express_username`, `mongo_express_password` | your values | your values |
| `rollout_timeout`, `load_balancer_timeout` | `5m` | `5m` |

Sensitive inputs are hidden in Terraform output but are stored in the local state file. Keep the state; you need it to update and destroy.

### 8.2. Deploy

Terraform does not log in to VCF. Refresh the context first.

```bash
# Enter the DEV Terraform root
cd dev-cluster-01/terraform-deploy-mongo-express-lb

# Refresh the DEV cluster login
vcf context refresh dev-cluster-01

# Install the provider and check the configuration
terraform init
terraform validate

# Preview, then apply after review
terraform plan
terraform apply

# Show the web URL
terraform output -raw app_url
```

### 8.3. Optional Runner Scripts

Run from the Terraform root. Each saves its output to `output-YYYY-MM-DD/`.

| Script | What it does |
|--------|--------------|
| [`01-terraform-plan.sh`](./dev-cluster-01/terraform-deploy-mongo-express-lb/01-terraform-plan.sh) | Preview changes. |
| [`02-terraform-apply.sh`](./dev-cluster-01/terraform-deploy-mongo-express-lb/02-terraform-apply.sh) | Apply with `-auto-approve`. |
| [`03-terraform-destroy.sh`](./dev-cluster-01/terraform-deploy-mongo-express-lb/03-terraform-destroy.sh) | Destroy with `-auto-approve`. |

---

## 9. Verify the Deployment

```bash
# Use the DEV workload context
kubectl config use-context dev-cluster-01:dev-cluster-01

# Deployments, pods, Services and PVC
kubectl get deployments,pods,services,pvc -n dev-mongodb-lb
```

| Check | Expected result |
|-------|-----------------|
| `mongodb-deployment` | `1/1` ready |
| `mongo-express-deployment` | `2/2` ready |
| `mongodb-pvc` | `Bound`, 5Gi |
| `mongo-express-service` | `EXTERNAL-IP` assigned, port `8081` |
| Browser | `http://<EXTERNAL-IP>:8081` loads the database list after web sign-in |

Saved result from the DEV report of 2026-11-30:

```text
service/mongo-express-service   LoadBalancer   10.102.62.19    192.168.208.12   8081:30435/TCP   86s    app=mongo-express
service/mongodb-service         ClusterIP      10.99.220.237   <none>           27017/TCP        2m2s   app=mongodb
deployment.apps/mongo-express-deployment   2/2     2            2           86s    mongo-express   mongo-express:1.0.2-20-alpine3.19   app=mongo-express
deployment.apps/mongodb-deployment         1/1     1            1           2m2s   mongodb         mongo:9.0.8                         app=mongodb
```

Test the web interface from the command line (curl prompts for the web password):

```bash
# HTTP check with the web user name
curl -f --max-time 15 --user '<web-username>' http://<EXTERNAL-IP>:8081/
```

### 9.1. Capture a Namespace Report

```bash
# Save namespace, image, storage, Service and event details
bash ./dev-cluster-01/91-document-application-namespace.sh
```

The report is written to `dev-cluster-01/output-YYYY-MM-DD/dev-mongodb-lb-report.txt`.

### 9.2. Screenshots

The 2026-11-18 captures show the database list and MongoDB 9.0.8 server status.

| DEV — `10.55.16.10:8081` | QA — `10.55.16.11:8081` |
|---|---|
| [![DEV Mongo Express](./dev-cluster-01/output-2026-11-18/dev-mongodb-lb-10.55.16.10.jpg)](./dev-cluster-01/output-2026-11-18/dev-mongodb-lb-10.55.16.10.jpg) | [![QA Mongo Express](./qa-cluster-02/output-2026-11-18/qa-mongodb-lb-10.55.16.11.jpg)](./qa-cluster-02/output-2026-11-18/qa-mongodb-lb-10.55.16.11.jpg) |

---

## 10. Clean Up

> **Note:** Cleanup deletes the **whole application namespace**, including the PVC and its data. The VKS cluster and the local files stay.

Use the cleanup that matches how you deployed.

| Deployed with | Clean up with |
|---------------|---------------|
| kubectl or scripts (Bash) | `bash ./dev-cluster-01/03-delete-mongo-express-lb.sh` |
| kubectl or scripts (PowerShell 7) | `pwsh -File ./dev-cluster-01/13-delete-mongo-express-lb.ps1` |
| kubectl or scripts (Command Prompt) | `dev-cluster-01\23-delete-mongo-express-lb.bat` |
| Terraform | `vcf context refresh dev-cluster-01`, then `terraform destroy` from the Terraform root |

Do not delete a Terraform-managed namespace with the scripts; Terraform state would no longer match the cluster.

---

## 11. Troubleshooting

| Symptom | Check or action |
|---------|-----------------|
| Context creation or refresh fails | Check the Supervisor endpoint, credentials and certificate. Run `vcf context refresh dev-cluster-01` directly to see the error. |
| `pwsh` is not recognized | Install PowerShell 7, or use the `.bat` scripts. |
| MongoDB pod or PVC stays `Pending` | Run `kubectl describe pvc mongodb-pvc -n dev-mongodb-lb`. Check the StorageClass name and free capacity. |
| Image pull fails | Check that worker nodes can reach the registry and pull both images. |
| Rollout times out | Check pod events and `kubectl logs`. MongoDB waits for storage; Mongo Express needs MongoDB. |
| Mongo Express cannot reach MongoDB | Check `mongodb-service`, `mongodb-configmap` and the Secret keys. Run `kubectl logs deployment/mongo-express-deployment -n dev-mongodb-lb`. |
| Browser sign-in fails | Use the web credentials, not the MongoDB root credentials. |
| MongoDB login fails after a Secret change | The root user is set only on first start. Change it inside MongoDB, or delete the namespace and redeploy. |
| No external IP | Check Service events and LoadBalancer IP availability. A short `SyncLoadBalancerFailed` event before `EnsuredLoadBalancer` is normal. |
| Web URL does not open | Check routing to the IP on TCP 8081 and the Service endpoints. |
| YAML edits disappear | The scripts overwrite `deployment-files/`. Edit the script templates instead. |
| Terraform: unauthorized or missing context | Refresh the VCF context; check `kubeconfig_path` and `kubernetes_context`. |
| Terraform: resource already exists | The namespace was deployed with another method. Use one method per namespace. |
| Cleanup hangs or storage remains | Check PVC finalizers and the PV reclaim policy. |

---

## 12. Project Files

DEV and QA have the same layout:

```text
.
├── Readme.md
├── dev-cluster-01/
│   ├── 01-create-vks-cluster-context.sh       # context (Bash)
│   ├── 02-deploy-mongo-express-lb.sh          # deploy (Bash)
│   ├── 03-delete-mongo-express-lb.sh          # delete (Bash)
│   ├── 11-…13-*.ps1                           # same, PowerShell 7
│   ├── 21-…23-*.bat                           # same, Command Prompt
│   ├── 91-document-application-namespace.sh   # namespace report
│   ├── deployment-files/                      # five YAML manifests
│   ├── output-YYYY-MM-DD/                     # reports and screenshots
│   └── terraform-deploy-mongo-express-lb/
│       ├── providers.tf · variables.tf · main.tf · outputs.tf
│       ├── 01-terraform-plan.sh · 02-terraform-apply.sh · 03-terraform-destroy.sh
│       └── output-YYYY-MM-DD/
└── qa-cluster-02/                             # same layout for QA
```

| Manifest | Resources |
|----------|-----------|
| `10-<env>-mongodb-lb-namespace.yaml` | Namespace and Pod Security labels |
| `11-<env>-mongodb-lb-secret.yaml` | `mongodb-secret` |
| `12-<env>-mongodb-lb-pvc.yaml` | `mongodb-pvc` |
| `13-<env>-mongodb-lb-deployment.yaml` | MongoDB Deployment, Service and ConfigMap |
| `14-<env>-mongodb-lb-mongoexpress-deployment.yaml` | Mongo Express Deployment and LoadBalancer Service |

---

## 13. Output

| Cluster | Date | Files | Result |
|---------|------|-------|--------|
| `dev-cluster-01` | 2026-11-30 | [Report](./dev-cluster-01/output-2026-11-30/dev-mongodb-lb-report.txt) | 1/1, 2/2, PVC Bound, `192.168.208.12:8081` |
| `qa-cluster-02` | 2026-12-01 | [Report](./qa-cluster-02/output-2026-12-01/qa-mongodb-lb-report.txt) | 1/1, 2/2, PVC Bound, `192.168.208.13:8081` |
| `dev-cluster-01` | 2026-11-18 | [Report](./dev-cluster-01/output-2026-11-18/dev-mongodb-lb-report.txt) · [Screenshot](./dev-cluster-01/output-2026-11-18/dev-mongodb-lb-10.55.16.10.jpg) | 1/1, 2/2, PVC Bound, `10.55.16.10:8081` |
| `qa-cluster-02` | 2026-11-18 | [Report](./qa-cluster-02/output-2026-11-18/qa-mongodb-lb-report.txt) · [Screenshot](./qa-cluster-02/output-2026-11-18/qa-mongodb-lb-10.55.16.11.jpg) | 1/1, 2/2, PVC Bound, `10.55.16.11:8081` |
| `dev-cluster-01` (Terraform) | 2026-11-14 | [Plan](./dev-cluster-01/terraform-deploy-mongo-express-lb/output-2026-11-14/01-terraform-plan.txt) · [Apply](./dev-cluster-01/terraform-deploy-mongo-express-lb/output-2026-11-14/02-terraform-apply.txt) · [Destroy](./dev-cluster-01/terraform-deploy-mongo-express-lb/output-2026-11-14/03-terraform-destroy.txt) | 8 resources added, then destroyed |

LoadBalancer IPs are assigned at deployment time, so they differ between runs.

---

## 14. References

- [MongoDB container image][mongo]
- [Mongo Express container image][mongo-express]
- [Kubernetes Deployments][k8s-deployment]
- [Kubernetes Services][k8s-service]
- [Kubernetes Persistent Volumes][k8s-pv]
- [Kubernetes Pod Security Admission][k8s-psa]
- [Terraform Kubernetes provider][tf-kubernetes]
- [Terraform CLI workflow][tf-cli]

[mongo]: https://hub.docker.com/_/mongo
[mongo-express]: https://hub.docker.com/_/mongo-express
[k8s-deployment]: https://kubernetes.io/docs/concepts/workloads/controllers/deployment/
[k8s-service]: https://kubernetes.io/docs/concepts/services-networking/service/
[k8s-pv]: https://kubernetes.io/docs/concepts/storage/persistent-volumes/
[k8s-psa]: https://kubernetes.io/docs/concepts/security/pod-security-admission/
[tf-kubernetes]: https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs
[tf-cli]: https://developer.hashicorp.com/terraform/cli/run
