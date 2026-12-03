<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-11-30"
description: Deploy the Assembly Web App on DEV and QA VKS clusters in VCF 9.1.1 and expose it through a Kubernetes LoadBalancer Service, by hand, with Bash, PowerShell 7 and Command Prompt scripts, or with Terraform.
keywords: VCF 9.1.1, VKS, vSphere Kubernetes Service, Kubernetes, Assembly Web App, LoadBalancer Service, kubectl, Terraform
lang: en
-->

# Deploy the Assembly Web App with a LoadBalancer Service

This guide shows how to deploy the **Assembly Web App** on existing **VKS clusters** in VMware Cloud Foundation (VCF) 9.1.1. Three web replicas run in their own namespace and are reached through a Kubernetes **LoadBalancer Service** on TCP **8080**.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. This is the first application deployment in the series; it proves that a VKS cluster can pull images, schedule pods and hand out LoadBalancer addresses.

## Project Overview

**Deployment objective:** Run a simple stateless web application on a VKS cluster and reach it from a browser through a LoadBalancer IP. A working page confirms authentication, scheduling, image pulls, Service selection and external load balancing end to end.

**Project scope:** Three ways to reach the same result (kubectl and YAML by hand, scripts in Bash, PowerShell 7 and Command Prompt, or Terraform), backed by step-by-step procedures, ready-to-apply manifests, validation checks, namespace reports and application screenshots, for a DEV and a QA cluster.

| What | Where |
|------|-------|
| **Manual steps** – connect, apply the manifests, verify and clean up | This guide |
| **Manifests** – the application namespace, Deployment and LoadBalancer Service | [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) · [`qa-cluster-02/deployment-files/`](./qa-cluster-02/deployment-files/) |
| **Scripts** – create the cluster context, deploy and delete the application (Bash, PowerShell 7, CMD) | [`dev-cluster-01/`](./dev-cluster-01/) · [`qa-cluster-02/`](./qa-cluster-02/) |
| **Terraform** – the same application as Infrastructure as Code, one root per cluster | [`dev-cluster-01/terraform-deploy-assembly-webapp-lb/`](./dev-cluster-01/terraform-deploy-assembly-webapp-lb/) · [`qa-cluster-02/terraform-deploy-assembly-webapp-lb/`](./qa-cluster-02/terraform-deploy-assembly-webapp-lb/) |
| **Reporting script** – a dated report of the application namespace | [`91-document-application-namespace.sh`](./dev-cluster-01/91-document-application-namespace.sh) |
| **Lab output** – namespace reports, Terraform logs and browser screenshots | [Section 12.3](#123-lab-output) |

This guide uses DEV as the worked example; QA follows the same steps with its own folder, context and namespace. Create the cluster context first with the [VKS context guide](../42-create-vks-context/Readme.md).

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Prerequisites](#2-prerequisites)
3. [Targets and Settings](#3-targets-and-settings)
4. [Deployment Model](#4-deployment-model)
5. [Connect to the Workload Cluster](#5-connect-to-the-workload-cluster)
6. [Deploy with kubectl](#6-deploy-with-kubectl)
7. [Deploy with Scripts](#7-deploy-with-scripts)
8. [Deploy with Terraform](#8-deploy-with-terraform)
9. [Verify the Deployment](#9-verify-the-deployment)
10. [Clean Up](#10-clean-up)
11. [Troubleshooting](#11-troubleshooting)
12. [Project Files](#12-project-files)
13. [References](#13-references)

---

## 1. Reference Environment

| Component | Value |
|-----------|-------|
| VMware Cloud Foundation | 9.1.1.0-545627-2026-09 (recorded in the script headers) |
| Supervisor API endpoint | `192.168.208.4` (set in the context scripts) |
| Application image | `jmnicolescu/assembly-webapp:latest` |
| Terraform | `>= 1.5.0`, provider `hashicorp/kubernetes ~> 3.0` |
| Last recorded run | 2026-11-30: DEV and QA both **3/3** ready; LoadBalancer IPs `192.168.208.10` (DEV) and `192.168.208.11` (QA) |

The LoadBalancer IPs are assigned at deploy time; the manifests do not request them. Read the actual address from the Service after each deployment.

---

## 2. Prerequisites

| Requirement | Details |
|-------------|---------|
| Platform | VCF 9.1.1 with an enabled Supervisor and a VKS cluster with ready worker nodes. |
| LoadBalancer | A working VKS LoadBalancer integration with free external addresses. |
| Workstation tools | `vcf` and `kubectl` in `PATH`. See the [VCF CLI and kubectl guide](../41-install-vcf-cli-kubectl/Readme.md). |
| Shell | Bash on macOS or Linux (with OpenSSL), PowerShell 7.0 or later, or Command Prompt. |
| Identity | vCenter SSO user with access to the Supervisor namespace and the VKS cluster. See the [VKS context guide](../42-create-vks-context/Readme.md). |
| Permissions | Create namespaces, Deployments and Services in the VKS cluster. |
| Network | Workstation access to the Supervisor and cluster APIs, and to the LoadBalancer IP on TCP 8080. Worker nodes need access to Docker Hub. |
| Terraform (optional) | Terraform `>= 1.5.0` and access to the Terraform Registry for `terraform init`. |

The application uses plain HTTP and no persistent storage. No StorageClass, TLS, Ingress or Gateway API is needed.

---

## 3. Targets and Settings

### 3.1. Targets

| Target | VKS cluster | Supervisor namespace | Kubernetes context | Application namespace |
|--------|-------------|----------------------|--------------------|-----------------------|
| DEV | `dev-cluster-01` | `dev-namespace` | `dev-cluster-01:dev-cluster-01` | `dev-assembly-lb` |
| QA | `qa-cluster-02` | `qa-namespace` | `qa-cluster-02:qa-cluster-02` | `qa-assembly-lb` |

The Supervisor namespace holds the VKS cluster. The application namespace is created **inside** the VKS cluster.

### 3.2. Script Settings

Each script keeps its settings at the top. Review them before the first run.

| Setting | DEV | QA |
|---------|-----|----|
| `SUPERVISOR_API_ENDPOINT` | `192.168.208.4` | `192.168.208.4` |
| `CLUSTER_NAMESPACE` | `dev-namespace` | `qa-namespace` |
| `CLUSTER_NAME` | `dev-cluster-01` | `qa-cluster-02` |
| `NAMESPACE` | `dev-assembly-lb` | `qa-assembly-lb` |
| `ROLLOUT_TIMEOUT` / `LOAD_BALANCER_TIMEOUT` | `300s` / `300s` | `300s` / `300s` |

Set `VCF_CLI_VSPHERE_USERNAME` and `VCF_CLI_VSPHERE_PASSWORD` in the context script on your workstation.

> **Note:** The context scripts hold the SSO password in plain text. Do not share or commit them with a real password.

---

## 4. Deployment Model

| Resource | Configuration |
|----------|---------------|
| Namespace | `dev-assembly-lb` or `qa-assembly-lb`, with Pod Security labels set to `privileged` |
| Deployment `assembly-deployment` | 3 replicas of `jmnicolescu/assembly-webapp:latest`, pull policy `Always`, container port 8080 |
| Pod label / Service selector | `app: assembly-webapp` |
| Service `assembly-service` | Type `LoadBalancer`, TCP 8080 → container port 8080 |

```mermaid
flowchart TD
  BROWSER["Browser<br/>HTTP on TCP 8080"] --> LB["Assigned LoadBalancer IP"]
  subgraph CLUSTER["VKS workload cluster"]
    subgraph APP["Application namespace"]
      SERVICE["assembly-service<br/>port 8080"]
      PODS["Three Assembly Web App pods<br/>container port 8080"]
      SERVICE --> PODS
    end
  end
  LB --> CLUSTER
  classDef client fill:#e8eef8,stroke:#35587a,color:#172b45
  classDef application fill:#e8f4e8,stroke:#39734b,color:#173d25
  class BROWSER,LB client
  class SERVICE,PODS application
```

The application has no health probes. Check that the page loads after Kubernetes reports the pods ready.

---

## 5. Connect to the Workload Cluster

Skip this step if a working DEV context already exists. Start in the directory that holds this Readme.

**macOS or Linux (Bash):**

```bash
# Enter the DEV folder
cd dev-cluster-01

# Recreate the DEV context and list the cluster nodes
bash ./01-create-vks-cluster-context.sh
```

**Windows (PowerShell 7):**

```powershell
# Enter the DEV folder
Set-Location ./dev-cluster-01

# Recreate the DEV context and list the cluster nodes
pwsh -File ./11-create-vks-cluster-context.ps1
```

**Windows (Command Prompt):**

```bat
REM Enter the DEV folder
cd dev-cluster-01

REM Recreate the DEV context and list the cluster nodes
21-create-vks-cluster-context.bat
```

**Check:** the node list shows DEV nodes. The scripts delete and recreate the named context. The Command Prompt script skips certificate verification.

---

## 6. Deploy with kubectl

Run from `dev-cluster-01/` with a working context. These commands work in Bash and PowerShell.

```bash
# Select the DEV cluster context
kubectl config use-context dev-cluster-01:dev-cluster-01

# Create the application namespace
kubectl apply -f deployment-files/10-dev-assembly-lb-namespace.yaml

# Create the Deployment and the LoadBalancer Service
kubectl apply -f deployment-files/11-dev-assembly-lb-deployment.yaml

# Wait for the three replicas
kubectl rollout status deployment/assembly-deployment -n dev-assembly-lb --timeout=300s

# Wait for a LoadBalancer IP
kubectl wait service/assembly-service -n dev-assembly-lb --for='jsonpath={.status.loadBalancer.ingress[0].ip}' --timeout=300s
```

**Check:** the rollout completes and the Service gets an external IP. Continue with [Section 9](#9-verify-the-deployment).

---

## 7. Deploy with Scripts

Each folder has the same scripts for three shells. Pick one shell and run the scripts **from the cluster folder**; the manifest path is relative to the current directory.

| Task | Bash | PowerShell 7 | Command Prompt |
|------|------|--------------|----------------|
| Create the context | [`01-create-vks-cluster-context.sh`](./dev-cluster-01/01-create-vks-cluster-context.sh) | [`11-create-vks-cluster-context.ps1`](./dev-cluster-01/11-create-vks-cluster-context.ps1) | [`21-create-vks-cluster-context.bat`](./dev-cluster-01/21-create-vks-cluster-context.bat) |
| Deploy the application | [`02-deploy-assembly-webapp-lb.sh`](./dev-cluster-01/02-deploy-assembly-webapp-lb.sh) | [`12-deploy-assembly-webapp-lb.ps1`](./dev-cluster-01/12-deploy-assembly-webapp-lb.ps1) | [`22-deploy-assembly-webapp-lb.bat`](./dev-cluster-01/22-deploy-assembly-webapp-lb.bat) |
| Delete the application | [`03-delete-assembly-webapp-lb.sh`](./dev-cluster-01/03-delete-assembly-webapp-lb.sh) | [`13-delete-assembly-webapp-lb.ps1`](./dev-cluster-01/13-delete-assembly-webapp-lb.ps1) | [`23-delete-assembly-webapp-lb.bat`](./dev-cluster-01/23-delete-assembly-webapp-lb.bat) |
| Report the namespace | [`91-document-application-namespace.sh`](./dev-cluster-01/91-document-application-namespace.sh) | – | – |

```bash
# Bash: deploy the application on DEV
bash ./02-deploy-assembly-webapp-lb.sh
```

```powershell
# PowerShell 7: deploy the application on DEV
pwsh -File ./12-deploy-assembly-webapp-lb.ps1
```

```bat
REM Command Prompt: deploy the application on DEV
22-deploy-assembly-webapp-lb.bat
```

The deploy script refreshes the login, regenerates the two manifests in `deployment-files/`, applies them, waits up to 300 seconds for the rollout and the LoadBalancer IP, then prints the resources and the application URL.

> **Note:** The deploy scripts **overwrite** the manifests on every run. To change the application for good, edit the settings in the script, not the YAML.

**Check:** the script ends with an `http://<EXTERNAL-IP>:8080/` URL.

---

## 8. Deploy with Terraform

Each cluster folder has its own Terraform root with its own state. Terraform creates the same Namespace, Deployment and Service through the Kubernetes API. Use **one** method per namespace: Terraform does not adopt resources created by kubectl or the scripts.

### 8.1. Inputs

Set the inputs declared in `variables.tf`:

| Input | DEV | QA |
|-------|-----|----|
| `kubeconfig_path` | `~/.kube/config` | `~/.kube/config` |
| `kubernetes_context` | `dev-cluster-01:dev-cluster-01` | `qa-cluster-02:qa-cluster-02` |
| `namespace` | `dev-assembly-lb` | `qa-assembly-lb` |
| `app_name` / `deployment_name` / `service_name` | `assembly-webapp` / `assembly-deployment` / `assembly-service` | same |
| `image` | `jmnicolescu/assembly-webapp:latest` | same |
| `replicas` / `port` | `3` / `8080` | same |
| `rollout_timeout` / `load_balancer_timeout` | `5m` / `5m` | same |

### 8.2. Plan and Apply

Terraform does not log in. Refresh the context first.

```bash
# Refresh the DEV login
vcf context refresh dev-cluster-01

# Enter the DEV Terraform root
cd dev-cluster-01/terraform-deploy-assembly-webapp-lb

# Install the provider and check the configuration
terraform init
terraform validate

# Review the plan, then apply and confirm
terraform plan
terraform apply

# Show the LoadBalancer IP and the application URL
terraform output -raw load_balancer_ip
terraform output -raw app_url
```

**Check:** apply ends without errors and `app_url` returns an address.

The root also has three Bash runners, [`01-terraform-plan.sh`](./dev-cluster-01/terraform-deploy-assembly-webapp-lb/01-terraform-plan.sh), [`02-terraform-apply.sh`](./dev-cluster-01/terraform-deploy-assembly-webapp-lb/02-terraform-apply.sh) and [`03-terraform-destroy.sh`](./dev-cluster-01/terraform-deploy-assembly-webapp-lb/03-terraform-destroy.sh). They save their output to `output-YYYY-MM-DD/` in the root.

> **Note:** The apply and destroy runners use `-auto-approve`. They change resources without asking.

---

## 9. Verify the Deployment

```bash
# Select the DEV context
kubectl config use-context dev-cluster-01:dev-cluster-01

# Show pods, the Service and the Deployment
kubectl get all -n dev-assembly-lb -o wide

# Show the pod IPs behind the Service
kubectl get endpointslices -n dev-assembly-lb
```

Recorded DEV result, 2026-11-30 (trimmed):

```text
NAME                       TYPE           CLUSTER-IP      EXTERNAL-IP      PORT(S)          AGE   SELECTOR
service/assembly-service   LoadBalancer   10.108.69.110   192.168.208.10   8080:31838/TCP   27s   app=assembly-webapp

NAME                                  READY   UP-TO-DATE   AVAILABLE   AGE   CONTAINERS        IMAGES                               SELECTOR
deployment.apps/assembly-deployment   3/3     3            3           27s   assembly-webapp   jmnicolescu/assembly-webapp:latest   app=assembly-webapp
```

| Check | Success condition |
|-------|-------------------|
| Deployment | `3/3` ready and three pods `Running` |
| Service | An `EXTERNAL-IP` and port `8080` |
| EndpointSlice | Three pod IPs on port 8080 |
| Browser | `http://<EXTERNAL-IP>:8080/` shows the Assembly Web App page |

To save a dated report of the namespace, run from the cluster folder:

```bash
# Save the namespace report to output-YYYY-MM-DD/
bash ./91-document-application-namespace.sh
```

---

## 10. Clean Up

Use the method that created the application. Deleting the namespace removes everything in it. The VKS cluster, the Supervisor namespace and your contexts stay.

**kubectl or scripts** — run from the cluster folder:

| Shell | Command |
|-------|---------|
| Bash | `bash ./03-delete-assembly-webapp-lb.sh` |
| PowerShell 7 | `pwsh -File ./13-delete-assembly-webapp-lb.ps1` |
| Command Prompt | `23-delete-assembly-webapp-lb.bat` |

**Terraform** — run from the same root, after `vcf context refresh`:

```bash
# Review and confirm the removal of the Terraform-managed resources
terraform destroy
```

**Check:** `kubectl get namespace dev-assembly-lb` returns `NotFound`.

---

## 11. Troubleshooting

| Symptom | Check or action |
|---------|-----------------|
| Context creation or refresh fails | Check the endpoint, SSO credentials, namespace and cluster name. Run `vcf context refresh dev-cluster-01` by hand to see the error. |
| `pwsh` not found | Install PowerShell 7, or use the Command Prompt scripts. |
| Pods stay `Pending` | Check pod events and worker capacity: `kubectl describe pod -n dev-assembly-lb`. |
| Image pull fails | Check Docker Hub access from the worker nodes. The `latest` tag can change between runs. |
| Rollout times out | Check pod events and logs. Resources created before the timeout remain. |
| Service has no external IP | Check the Service events and free LoadBalancer addresses. A short `SyncLoadBalancerFailed` warning before `EnsuredLoadBalancer` is normal. |
| IP assigned but page does not load | Check routing and TCP 8080 from the workstation, the EndpointSlice and the pod logs. |
| Manifests land in the wrong folder | Run the deploy script from its cluster folder. |
| Terraform: context not found or unauthorized | Check `kubeconfig_path` and `kubernetes_context`, then refresh the VCF context. |
| Terraform: resources already exist | The namespace was created by kubectl or a script. Delete it first, or use another namespace. |
| Terraform outputs are empty | Outputs come from state. Check that apply finished, then check the Service with kubectl. |

---

## 12. Project Files

### 12.1. Layout

```text
45-deploy-assembly-webapp-lb/
├── Readme.md
├── dev-cluster-01/
│   ├── 01-create-vks-cluster-context.sh
│   ├── 02-deploy-assembly-webapp-lb.sh
│   ├── 03-delete-assembly-webapp-lb.sh
│   ├── 11-create-vks-cluster-context.ps1
│   ├── 12-deploy-assembly-webapp-lb.ps1
│   ├── 13-delete-assembly-webapp-lb.ps1
│   ├── 21-create-vks-cluster-context.bat
│   ├── 22-deploy-assembly-webapp-lb.bat
│   ├── 23-delete-assembly-webapp-lb.bat
│   ├── 91-document-application-namespace.sh
│   ├── deployment-files/
│   ├── terraform-deploy-assembly-webapp-lb/
│   └── output-YYYY-MM-DD/
└── qa-cluster-02/
    └── (same files, with QA settings)
```

### 12.2. Manifests and Terraform Files

| DEV | QA | Contents |
|-----|----|----------|
| [`10-dev-assembly-lb-namespace.yaml`](./dev-cluster-01/deployment-files/10-dev-assembly-lb-namespace.yaml) | [`10-qa-assembly-lb-namespace.yaml`](./qa-cluster-02/deployment-files/10-qa-assembly-lb-namespace.yaml) | Namespace and Pod Security labels |
| [`11-dev-assembly-lb-deployment.yaml`](./dev-cluster-01/deployment-files/11-dev-assembly-lb-deployment.yaml) | [`11-qa-assembly-lb-deployment.yaml`](./qa-cluster-02/deployment-files/11-qa-assembly-lb-deployment.yaml) | Deployment and LoadBalancer Service |

| Terraform file | Contents |
|----------------|----------|
| `providers.tf` | Terraform and provider versions, kubeconfig connection |
| `variables.tf` | Input declarations |
| `main.tf` | Namespace, Deployment and Service |
| `outputs.tf` | `load_balancer_ip` and `app_url` |

### 12.3. Lab Output

| Cluster | Date | Output |
|---------|------|--------|
| DEV | 2026-11-30 | [Namespace report](./dev-cluster-01/output-2026-11-30/dev-assembly-lb-report.txt) – 3/3 ready, `192.168.208.10:8080` |
| QA | 2026-11-30 | [Namespace report](./qa-cluster-02/output-2026-11-30/qa-assembly-lb-report.txt) – 3/3 ready, `192.168.208.11:8080` |
| DEV | 2026-11-18 | [Namespace report](./dev-cluster-01/output-2026-11-18/dev-assembly-lb-report.txt) · [Screenshot](./dev-cluster-01/output-2026-11-18/dev-assembly-deployment-10.55.16.12.jpg) |
| QA | 2026-11-18 | [Namespace report](./qa-cluster-02/output-2026-11-18/qa-assembly-lb-report.txt) · [Screenshot](./qa-cluster-02/output-2026-11-18/qa-assembly-deployment-10.55.16.13.jpg) |
| DEV Terraform | 2026-11-14 | [Plan](./dev-cluster-01/terraform-deploy-assembly-webapp-lb/output-2026-11-14/01-terraform-plan.txt) · [Apply](./dev-cluster-01/terraform-deploy-assembly-webapp-lb/output-2026-11-14/02-terraform-apply.txt) · [Destroy](./dev-cluster-01/terraform-deploy-assembly-webapp-lb/output-2026-11-14/03-terraform-destroy.txt) |

The 2026-11-18 screenshots come from an earlier lab network, so their IPs differ from the latest run.

| DEV | QA |
|-----|----|
| [![DEV Assembly Web App](./dev-cluster-01/output-2026-11-18/dev-assembly-deployment-10.55.16.12.jpg)](./dev-cluster-01/output-2026-11-18/dev-assembly-deployment-10.55.16.12.jpg) | [![QA Assembly Web App](./qa-cluster-02/output-2026-11-18/qa-assembly-deployment-10.55.16.13.jpg)](./qa-cluster-02/output-2026-11-18/qa-assembly-deployment-10.55.16.13.jpg) |

---

## 13. References

- [Install the VCF CLI and kubectl](../41-install-vcf-cli-kubectl/Readme.md) – previous step in this series
- [Create Supervisor and VKS Cluster Contexts](../42-create-vks-context/Readme.md) – previous step in this series
- [Kubernetes Deployments](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/)
- [Kubernetes Services](https://kubernetes.io/docs/concepts/services-networking/service/)
- [Create an External Load Balancer](https://kubernetes.io/docs/tasks/access-application-cluster/create-external-load-balancer/)
- [Pod Security Admission](https://kubernetes.io/docs/concepts/security/pod-security-admission/)
- [Terraform CLI: Provision Infrastructure](https://developer.hashicorp.com/terraform/cli/run)
- [HashiCorp Kubernetes Provider](https://registry.terraform.io/providers/hashicorp/kubernetes/latest/docs)
