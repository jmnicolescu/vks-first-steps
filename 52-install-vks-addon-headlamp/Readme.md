<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-12-03"
description: Install the Headlamp add-on on VKS clusters in VCF 9.1.1 with the VCF CLI, publish it over HTTPS through a dedicated Istio Gateway API Gateway, and log in with a scoped or cluster-admin service account token.
keywords: VCF 9.1.1, VKS, VKS Add-ons, Headlamp, Kubernetes dashboard, Istio, Gateway API, HTTPRoute, TLS, RBAC, service account token, NSX VPC
lang: en
-->

# Install the Headlamp Add-on on VKS

This guide shows how to install the **Headlamp** add-on on a VKS cluster in VMware Cloud Foundation (VCF) 9.1.1, publish it over HTTPS through a **dedicated Istio Gateway API Gateway**, and log in with a **service account token** that has either scoped or cluster-admin rights.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Headlamp adds a web UI to the VKS clusters from [Create VKS Clusters](../44-create-vks-cluster/Readme.md), and builds on the [Istio add-on](../50-install-vks-addon-istio/Readme.md) for HTTPS access.

## Project Overview

**Deployment objective:** Install the VKS-managed Headlamp add-on on `dev-cluster-01` and `qa-cluster-02`, publish each instance on its own HTTPS host name through a dedicated Istio Gateway, and give operators a time-limited login token. Each VKS cluster gets a browser-based view of its nodes, workloads, storage, networking, Gateway API resources and RBAC.

**Project scope:** Two ways to reach the same configuration (VCF CLI commands run by hand, or Bash scripts run in order), backed by step-by-step procedures, add-on values, Gateway and namespace manifests, RBAC for two access models, certificate utilities, validation checks and screenshots.

| What | Where |
|------|-------|
| **Manual steps** – step-by-step VCF CLI installation with captured output | This guide + [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) |
| **Install scripts** – create the contexts, install cert-manager and Istio, create the Headlamp Gateway, install Headlamp and create the login account | [`dev-cluster-01/`](./dev-cluster-01/) · [`qa-cluster-02/`](./qa-cluster-02/) |
| **Remove scripts** – remove Headlamp, its Gateway and the add-ons in reverse order | [`dev-cluster-01/`](./dev-cluster-01/) · [`qa-cluster-02/`](./qa-cluster-02/) (`21`–`24`) |
| **Add-on values and manifests** – cert-manager, Istio and Headlamp values, the Headlamp namespace and Gateway written by the scripts | [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) · [`qa-cluster-02/deployment-files/`](./qa-cluster-02/deployment-files/) |
| **Certificate utilities** – create the lab CA, the wildcard certificate and the Headlamp certificates | [`utilities/`](./utilities/) |
| **Screenshots** – Headlamp on a running cluster | [Screenshots](#11-screenshots) |

DEV is the worked example in this guide. QA uses the same steps and file names from `qa-cluster-02/`, with its own namespace, cluster, IP and host name (section 1).

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Prerequisites](#2-prerequisites)
3. [Headlamp Architecture and Workflow](#3-headlamp-architecture-and-workflow)
4. [Add-ons and Configuration](#4-add-ons-and-configuration)
5. [Install Headlamp with the VCF CLI](#5-install-headlamp-with-the-vcf-cli)
6. [Install with Scripts](#6-install-with-scripts)
7. [Publish and Log In to Headlamp](#7-publish-and-log-in-to-headlamp)
8. [Verify the Deployment](#8-verify-the-deployment)
9. [Remove Headlamp](#9-remove-headlamp)
10. [Troubleshooting](#10-troubleshooting)
11. [Screenshots](#11-screenshots)
12. [References](#12-references)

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
| Headlamp add-on | 0.42.0+vmware.1-vks.1 |
| Istio add-on | 1.30.0+vmware.1-vks.1 |
| cert-manager add-on | 1.20.2+vmware.1-vks.1 |
| Supervisor endpoint | `192.168.208.4` (set in the context scripts) |

| Target | Supervisor namespace | VKS cluster | Supervisor context | Workload context |
|--------|----------------------|-------------|--------------------|------------------|
| DEV | `dev-namespace` | `dev-cluster-01` | `supervisor:dev-namespace` | `dev-cluster-01:dev-cluster-01` |
| QA | `qa-namespace` | `qa-cluster-02` | `supervisor:qa-namespace` | `qa-cluster-02:qa-cluster-02` |

| Setting | DEV | QA |
|---------|-----|----|
| Headlamp host name | `dev-headlamp.platformlab.vcf` | `qa-headlamp.platformlab.vcf` |
| Headlamp Gateway IP | `192.168.208.110` | `192.168.208.111` |
| Namespace | `headlamp` (Headlamp, its Gateway and TLS Secret) | Same |
| Login account | `kube-system:headlamp-admin` | Same |

The Gateway IPs are requested with `ENVOY_LB_IP` on a Supervisor with **Distributed NSX VPC** networking. Script `12` also holds commented-out values for Centralized NSX VPC (`10.55.16.110` / `.111`) and VDS networking (`192.168.197.110` / `.111`).

Add-on resources (`AddonInstall`, `AddonConfig`, `ClusterAddon`) live on the **Supervisor**. Headlamp, its Gateway, TLS Secret, HTTPRoute and login RBAC live in the **VKS workload cluster**.

### 1.1. Add-on Compatibility in VKS Add-ons v3.8.0+20261021

Newer releases are available in VKS Add-ons v3.8.0+20261021. This lab still uses the releases above. Headlamp is in the **Ecosystem** support tier.

| Package | Support tier | Package version | v1.37 | v1.36 | v1.35 | v1.34 | v1.33 |
|---------|--------------|-----------------|-------|-------|-------|-------|-------|
| Cert Manager | Product | `1.21.2+vmware.1-vks.1` | Yes | Yes | Yes | Yes | Yes |
| Cert Manager | Product | `1.20.4+vmware.1-vks.1` | Yes | Yes | Yes | Yes | Yes |
| Cert Manager | Product | `1.19.6+vmware.4-vks.1` | Yes | Yes | Yes | Yes | Yes |
| Istio | Product | `1.31.0+vmware.1-vks.1` | Yes | Yes | Yes | Yes | |
| Istio | Product | `1.30.4+vmware.1-vks.1` | | Yes | Yes | Yes | Yes |
| Istio | Product | `1.28.10+vmware.1-vks.1` | | | Yes | Yes | Yes |
| Prometheus | Product | `3.13.3+vmware.1-vks.1` | Yes | Yes | Yes | Yes | Yes |
| Headlamp | Ecosystem | `0.45.0+vmware.2-vks.1` | Yes | Yes | Yes | Yes | Yes |

> **Note:** These are lab values. Run `vcf addon available list headlamp` on your own Supervisor, and check the [VKS Add-ons release notes][ref-release] before you pick a release.

---

## 2. Prerequisites

| Requirement | Details |
|-------------|---------|
| VKS clusters | `dev-cluster-01` and `qa-cluster-02` running. See [Create VKS Clusters](../44-create-vks-cluster/Readme.md). |
| CLI tools | VCF CLI 9.1.1 and a compatible kubectl. See [Install VCF CLI and kubectl](../41-install-vcf-cli-kubectl/Readme.md). |
| Contexts | A `supervisor` context and a workload context per cluster (scripts `01` and `02`). See [Create the VKS Context](../42-create-vks-context/Readme.md). |
| Shell tools | Bash and OpenSSL. |
| cert-manager and Istio | Both add-ons `Ready` on the cluster, with the `istio` GatewayClass and the Gateway API CRDs (scripts `10` and `11`). See [Install the Istio Add-on](../50-install-vks-addon-istio/Readme.md). |
| Prometheus (optional) | Not needed to install or use Headlamp. Install it from [Install the Prometheus Add-on](../51-install-vks-addon-prometheus/Readme.md) if you want metrics in the same clusters. |
| Permissions | Manage add-ons in the Supervisor namespace. In the workload cluster: manage namespaces, Secrets, Gateways, service accounts and cluster RBAC. Script `14` also binds `cluster-admin`. |
| Load balancer | NSX VPC load balancing with one free IP for the Headlamp Gateway per cluster (section 1). |
| DNS | An A record for each Headlamp host name (section 4.8). |
| Certificates | The lab CA and the per-host Headlamp certificates (section 4.8). Clients must trust the lab CA. |

> **Note:** Headlamp has **no single sign-on** in this lab. Anyone with the token can use the UI with the rights of `kube-system:headlamp-admin`. Even the scoped account can **read Secret values in every namespace**. Restrict the Gateway IP to management networks, keep tokens short-lived, and configure OIDC before you use this outside a lab.

---

## 3. Headlamp Architecture and Workflow

### 3.1. Architecture

The Headlamp add-on deploys two Headlamp replicas and an internal ClusterIP Service into the `headlamp` namespace. A dedicated Istio Gateway in the same namespace terminates TLS on port 443. The add-on attaches its HTTPRoute `headlamp-route` to that Gateway (`gatewayApi.gateway.create: false`) and sends traffic to the Service over plain HTTP (port `80` → `4466`). After login, Headlamp calls the Kubernetes API with the user's token, so the token's RBAC decides what the UI can show and change.

```mermaid
flowchart LR
    USER["Browser<br/>dev-headlamp.platformlab.vcf"]
    subgraph HL["headlamp namespace"]
        GW["headlamp-istio-gateway<br/>192.168.208.110<br/>HTTPS 443 · TLS headlamp-gateway-tls"]
        RT["HTTPRoute headlamp-route<br/>(created by the add-on)"]
        SVC["headlamp Service<br/>ClusterIP :80 → 4466 (HTTP)"]
        POD["headlamp pods<br/>2 replicas"]
    end
    subgraph KS["kube-system namespace"]
        SA["ServiceAccount<br/>headlamp-admin"]
    end
    API["Kubernetes API server"]
    USER -->|"HTTPS 443"| GW
    GW --> RT --> SVC --> POD
    POD -->|"user token"| API
    SA -.->|"token + RBAC<br/>(script 13 or 14)"| API
    classDef gateway fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    class GW gateway;
    class RT,SVC,POD,SA workload;
    class API platform;
```

| Component | Installed by | Namespace | Exposure |
|-----------|--------------|-----------|----------|
| Headlamp Deployment (2 replicas) and Service | Headlamp VKS add-on | `headlamp` | ClusterIP only |
| HTTPRoute to the Headlamp Service | Headlamp VKS add-on (`gatewayApi.enabled: true`) | `headlamp` | — |
| `headlamp-istio-gateway` and TLS Secret `headlamp-gateway-tls` | Script `12` | `headlamp` | LoadBalancer, HTTPS 443 only |
| Namespace `headlamp` with privileged Pod Security labels | Script `13` or `14` | — | — |
| Service account `headlamp-admin` and its RBAC | Script `13` (scoped) or `14` (cluster-admin) | `kube-system` | — |

Unlike the Prometheus and Grafana Gateways, the Headlamp Gateway lives in the `headlamp` namespace, has **no HTTP listener** and accepts routes only from `headlamp`.

### 3.2. Deployment Workflow

You install the add-ons from the **Supervisor** context. The Gateway and login RBAC are created in the **workload** context.

```mermaid
flowchart TB
    PREP["Certificates and DNS record<br/>(4.8)"]
    subgraph SUPERVISOR["Supervisor context · supervisor:dev-namespace"]
        CTX["01 Supervisor context<br/>02 workload context"]
        CM["10 cert-manager add-on"]
        IST["11 Istio add-on<br/>+ shared Gateway"]
        CTX --> CM --> IST
    end
    subgraph WORKLOAD["Workload context · dev-cluster-01:dev-cluster-01"]
        GW["12 Headlamp namespace,<br/>TLS Secret and Gateway (7.1)"]
        HL["13 Headlamp add-on + scoped RBAC<br/>or 14 Headlamp add-on + cluster-admin<br/>(5, 7.2)"]
        LOGIN["Log in with the token<br/>and verify (7.3, 8)"]
        GW --> HL --> LOGIN
    end
    PREP --> CTX
    IST --> GW
    classDef supervisor fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef prep fill:#fff2d5,stroke:#a47519,color:#513600;
    class CTX,CM,IST supervisor;
    class GW,HL,LOGIN workload;
    class PREP prep;
```

Scripts `13` and `14` switch to the Supervisor context for the add-on install, then back to the workload context for the RBAC and token.

---

## 4. Add-ons and Configuration

### 4.1. Add-ons and Dependencies

This project uses three VKS add-ons. Install them in this order. The **Depends on** column shows what each one needs.

| Order | Add-on | Type | Release | Script | Namespace | Depends on | Used by |
|-------|--------|------|---------|--------|-----------|------------|---------|
| — | helm-controller | VKS system add-on, preinstalled | `1.5.4-v4.01.04-vmware.1-vks.1` | — | — | — | Not used here. Cannot be deleted (`NotAllowed`). |
| 1 | cert-manager | VKS add-on, Product tier | `1.20.2+vmware.1-vks.1` | `10` | `cert-manager` | Gateway API CRDs (`enableGatewayAPI: true`) | Headlamp add-on prerequisite. No Issuer is created; the Gateway uses a pre-created certificate. |
| 2 | Istio | VKS add-on, Product tier | `1.30.0+vmware.1-vks.1` | `11` | `istio-system`, `istio-gateway` | Gateway API CRDs, NSX VPC LoadBalancer, wildcard certificate | GatewayClass `istio` for the Headlamp Gateway (script `12`) |
| 3 | Headlamp | VKS add-on, Ecosystem tier | `0.42.0+vmware.1-vks.1` | `13` or `14` | `headlamp` | cert-manager, Istio GatewayClass, Gateway and TLS Secret from script `12` | Operators, through the Headlamp UI |

```mermaid
flowchart TB
    CRD["Gateway API CRDs<br/>(in the VKS cluster)"]
    LB["NSX VPC LoadBalancer"]
    CERT["Lab CA and certificates<br/>(4.8)"]
    CM["1 · cert-manager add-on<br/>script 10"]
    IST["2 · Istio add-on<br/>GatewayClass istio · script 11"]
    GW["Headlamp Gateway<br/>and TLS Secret · script 12"]
    HL["3 · Headlamp add-on<br/>script 13 or 14"]
    RBAC["Login service account<br/>and RBAC · script 13 or 14"]
    CRD --> CM
    CRD --> IST
    LB --> IST
    CM -->|"prerequisite"| HL
    IST --> GW
    CERT --> GW
    LB --> GW
    GW -->|"existing Gateway"| HL
    HL --> RBAC
    classDef base fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef addon fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    class CRD,LB,CERT base;
    class CM,IST,HL addon;
    class GW,RBAC workload;
```

The values files each add-on was installed with:

| Add-on | Version | Install release | Values file | Full file |
|--------|---------|-----------------|-------------|-----------|
| cert-manager | `1.20.2+vmware.1-vks.1` | `cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1` | `cert-manager-data-values.yaml` — [DEV](./dev-cluster-01/deployment-files/cert-manager-data-values.yaml) · [QA](./qa-cluster-02/deployment-files/cert-manager-data-values.yaml) | [4.4](#44-cert-manager-values) |
| Istio | `1.30.0+vmware.1-vks.1` | `istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1` | `istio-gateway-api-data-values.yaml` — [DEV](./dev-cluster-01/deployment-files/istio-gateway-api-data-values.yaml) · [QA](./qa-cluster-02/deployment-files/istio-gateway-api-data-values.yaml) | [4.5](#45-istio-values-and-shared-gateway) |
| Headlamp | `0.42.0+vmware.1-vks.1` | `headlamp.kubernetes.vmware.com.0.42.0-vmware.1-vks.1` | `headlamp-data-values.yaml` — [DEV](./dev-cluster-01/deployment-files/headlamp-data-values.yaml) · [QA](./qa-cluster-02/deployment-files/headlamp-data-values.yaml) | [4.6](#46-headlamp-values) |

All three install with `vcf addon install create <name> --addon-release-name <release> --values-config-file <file>`.

### 4.2. Script Settings

Each script holds its settings at the top of the file. Replace the lab values with your own. Keep credentials local; do not commit them.

| Setting | Scripts | Purpose |
|---------|---------|---------|
| `SUPERVISOR_API_ENDPOINT`, `VCF_CLI_VSPHERE_USERNAME`, `VCF_CLI_VSPHERE_PASSWORD` | `01`, `02` | Supervisor address and SSO credentials. |
| `CONTEXT_NAME` | `01`, `10`, `11`, `13`, `14`, `21`, `23`, `24` | Supervisor context name; default `supervisor`. |
| `CLUSTER_NAMESPACE`, `CLUSTER_NAME` | All (`12` and `22` use `CLUSTER_NAME` only) | Target vSphere Namespace and VKS cluster. |
| `CERT_MANAGER_RELEASE`, `ISTIO_RELEASE`, `HEADLAMP_RELEASE` | `10`, `11`, `13`/`14` | Pinned add-on releases. |
| `APP_FQDN`, `TLS_SECRET`, `GATEWAY_NAME` | `12`, `13`, `14`, `22` | `dev-headlamp.platformlab.vcf`, `headlamp-gateway-tls`, `headlamp-istio-gateway`. |
| `GATEWAY_NAMESPACE`, `HEADLAMP_NAMESPACE` | `12`, `22` / `13`, `14` | Both `headlamp`. |
| `ENVOY_LB_IP` | `11`, `12` | Requested Gateway IP. Empty in `11` (provider-assigned). |
| `HEADLAMP_TOKEN_HOURS` | `13`, `14` | Login token lifetime; `8` hours. |
| `READY_TIMEOUT`, `LOAD_BALANCER_TIMEOUT` | All | Wait limits; `10m`. |

Scripts `11`, `12`, `13` and `14` read TLS files from `certificates/` beside them.

### 4.3. Deployment Files

Each script writes the files it applies to `deployment-files/` beside it: [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) · [`qa-cluster-02/deployment-files/`](./qa-cluster-02/deployment-files/). Each rerun overwrites them.

| Script | Files | Used for |
|--------|-------|----------|
| `10` | [`cert-manager-default-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-default-data-values.yaml) | Exported release defaults (reference only). |
| `10` | [`cert-manager-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-data-values.yaml) | Values passed to `vcf addon install` (4.4). |
| `11` | [`istio-default-data-values.yaml`](./dev-cluster-01/deployment-files/istio-default-data-values.yaml) | Exported release defaults (reference only). |
| `11` | [`istio-gateway-api-data-values.yaml`](./dev-cluster-01/deployment-files/istio-gateway-api-data-values.yaml) | Values passed to `vcf addon install` (4.5). |
| `11` | [`istio-gateway-namespace.yaml`](./dev-cluster-01/deployment-files/istio-gateway-namespace.yaml) · [`istio-gateway-resource.yaml`](./dev-cluster-01/deployment-files/istio-gateway-resource.yaml) | Namespace `istio-gateway` and the shared Gateway. |
| `12` | [`10-create-headlamp-istio-gateway.yaml`](./dev-cluster-01/deployment-files/10-create-headlamp-istio-gateway.yaml) | The dedicated Headlamp Gateway (7.1). |
| `13`, `14` | [`11-create-headlamp-namespace.yaml`](./dev-cluster-01/deployment-files/11-create-headlamp-namespace.yaml) | Namespace `headlamp` with privileged Pod Security labels. |
| `13`, `14` | [`headlamp-default-data-values.yaml`](./dev-cluster-01/deployment-files/headlamp-default-data-values.yaml) | Exported release defaults (reference only). |
| `13`, `14` | [`headlamp-data-values.yaml`](./dev-cluster-01/deployment-files/headlamp-data-values.yaml) | Values passed to `vcf addon install` (4.6). |

The RBAC objects from scripts `13` and `14` are applied inline and are not saved to `deployment-files/`.

### 4.4. cert-manager Values

Script `10` installs cert-manager with [`cert-manager-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-data-values.yaml). The values match the release defaults, with **Gateway API support on** and **no Issuers**.

| Setting | Value | Purpose |
|---------|-------|---------|
| `namespace` | `cert-manager` | Dedicated namespace. |
| `controller.enableGatewayAPI` | `true` | Allow certificates for Gateway API listeners. |
| `controller.enableGatewayAPIListenerSet` | `false` | Experimental ListenerSet support off. |
| `issuers` | `[]` | Configure Issuers separately. |
| `deploymentMode.resources.requests`, `nsLimitRange.defaultRequests` | `10m` CPU, `64Mi` memory | VMware defaults. |
| `certManager.pspNames` | `vmware-system-privileged` | VMware package security setting. |

<details>
<summary><code>cert-manager-data-values.yaml</code> — full file</summary>

```yaml
certManager:
  pspNames:
    - vmware-system-privileged
# Enable standard Gateway API certificate integration.
controller:
  enableGatewayAPI: true
  enableGatewayAPIListenerSet: false
# Retain VMware default deployment resource requests.
deploymentMode:
  resources:
    requests:
      cpu: 10m
      memory: 64Mi
# Certificate issuers will be configured separately.
issuers: []
# Use package defaults for Kubernetes distribution and version.
kubernetes_distribution: ""
kubernetes_version: ""
# cert-manager installation namespace.
namespace: cert-manager
# Default namespace resource requests.
nsLimitRange:
  defaultRequests:
    cpu: 10m
    memory: 64Mi
# Use default Kubernetes scheduling priority.
priorityClassName: ""
```

</details>

### 4.5. Istio Values and Shared Gateway

Script `11` installs Istio with [`istio-gateway-api-data-values.yaml`](./dev-cluster-01/deployment-files/istio-gateway-api-data-values.yaml). It runs Istio as a **Gateway API controller**: no legacy ingress or egress gateways, no Ambient mode, no strict mTLS.

| Setting | Value | Purpose |
|---------|-------|---------|
| `istio.namespace` | `istio-system` | Control-plane namespace. |
| `istio.pilot.replicas` | `2` | Redundant `istiod`. |
| `istio.gateways.ingress.enabled` / `egress.enabled` | `false` / `false` | Gateway API creates its own Envoy proxy per Gateway. |
| `istio.ambientMode.enabled` | `false` | Sidecar model. |
| `istio.enableStrictMTLS` | `false` | No mesh-wide strict mTLS. |
| `istio.istioCNI.enabled` | `true` | CNI-based traffic capture. |
| `istio.meshConfig.accessLogFile` | `/dev/stdout` | Envoy access logs. |
| `istio.meshConfig.enableTracing` | `false` | No tracing backend. |

<details>
<summary><code>istio-gateway-api-data-values.yaml</code> — full file</summary>

```yaml
# --------------------------------------------------------------------------------------------------
# VCF 9.1.1 / VKS 3.7.0 / istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1
# --------------------------------------------------------------------------------------------------
# Goal:
#   - Use Kubernetes Gateway API (GatewayClass, Gateway, HTTPRoute) for application ingress.
#   - Let Istio provision the gateway proxy Service and Deployment when a Gateway is created.
#   - Do NOT install the legacy/preconfigured Istio ingress or egress gateways.
#   - Keep Ambient Mesh and mesh-wide STRICT mTLS disabled for initial evaluation.
#   - Retain useful access logging, Prometheus metrics and a redundant Istio control plane.
#
# Prerequisites (not configured by this file):
#   - Compatible Gateway API CRDs in the VKS workload cluster (check before installing/updating).
#   - An Istio-managed GatewayClass (usually named "istio") after the add-on is ready.
#   - A working Service type LoadBalancer implementation to assign an IP to the Gateway proxy.
#   - A Gateway and HTTPRoute created separately in the VKS workload cluster.
#
# Note: enableGatewayAPIInference refers to the Gateway API Inference Extension,
#       not standard Gateway / HTTPRoute support.
# --------------------------------------------------------------------------------------------------

istio:
  # 1. Standard sidecar model; no Ambient Mesh / ztunnel for this PoC.
  ambientMode:
    enabled: false
    ztunnel:
      resources:
        requests:
          cpu: 200m
          memory: 512Mi

  # 2. Standard Gateway API needs no AI inference extension.
  enableGatewayAPIInference: false

  # 3. Do not impose mesh-wide STRICT mTLS on non-mesh PoC backends.
  enableStrictMTLS: false

  # 4. No preconfigured legacy Istio gateways: Gateway API provisions its own proxy.
  gateways:
    egress:
      autoscaling:
        enabled: false
        maxReplicas: 5
        minReplicas: 1
      enabled: false
      namespace: istio-egress
      namespaceLimitRange:
        defaultRequests:
          cpu: 100m
          memory: 128Mi
      priorityClassName: ""
      replicas: 1
      resources:
        limits:
          cpu: 2000m
          memory: 1024Mi
        requests:
          cpu: 100m
          memory: 128Mi

    ingress:
      autoscaling:
        enabled: false
        maxReplicas: 5
        minReplicas: 1
      enabled: false
      namespace: istio-ingress
      namespaceLimitRange:
        defaultRequests:
          cpu: 100m
          memory: 128Mi
      priorityClassName: ""
      replicas: 1
      resources:
        limits:
          cpu: 2000m
          memory: 1024Mi
        requests:
          cpu: 100m
          memory: 128Mi

  # 5. Retain vendor default Istio CNI support (available for later sidecar testing).
  istioCNI:
    enabled: true
    resources:
      requests:
        cpu: 100m
        memory: 100Mi

  # 6. Mesh observability and networking defaults suitable for PoC.
  meshConfig:
    accessLogFile: /dev/stdout
    connectTimeout: 10s
    enableDNSProxy: false
    enablePrometheusMerge: true
    # Without a tracing collector, turning on tracing adds little value to the PoC.
    enableTracing: false
    externalIstiod: false
    # This governs traditional Istio/Kubernetes Ingress handling, not Gateway API enablement.
    ingressControllerMode: STRICT
    ingressSelector: ingressgateway
    meshID: ""
    meshMTLS:
      minProtocolVersion: TLSV1_2
    network: ""
    proxy:
      resources:
        limits:
          cpu: 2000m
          memory: 1024Mi
        requests:
          cpu: 100m
          memory: 128Mi
    trustDomain: cluster.local
    trustDomainAliases: []
    waypoint:
      resources:
        limits:
          cpu: "2"
          memory: 1Gi
        requests:
          cpu: 100m
          memory: 128Mi

  # 7. Dedicated control-plane namespace.
  namespace: istio-system

  # 8. Default container requests within the Istio control-plane namespace.
  namespaceLimitRange:
    defaultRequests:
      cpu: 100m
      memory: 64Mi

  # 9. Redundant istiod control plane, no autoscaler needed for small PoC.
  pilot:
    autoscaling:
      enabled: false
      maxReplicas: 5
      minReplicas: 2
    priorityClassName: ""
    replicas: 2
    resources:
      requests:
        cpu: 500m
        memory: 2048Mi

  # 10. Add-on supporting resources.
  support:
    priorityClassName: ""
    resources:
      requests:
        cpu: 100m
        memory: 64Mi

# Leave blank unless the add-on documentation requires a specific VKS cluster version override.
vks_cluster_version: ""
```

</details>

After the install, script `11` also creates namespace `istio-gateway` (privileged Pod Security), TLS Secret `platformlab-wildcard-tls` and the shared Gateway `istio-gateway` for `*.platformlab.vcf`. Headlamp does not use the shared Gateway; it gets its own in section 7.1.

### 4.6. Headlamp Values

Script `13` (or `14`) exports the release defaults to [`headlamp-default-data-values.yaml`](./dev-cluster-01/deployment-files/headlamp-default-data-values.yaml), then writes the lab values to [`headlamp-data-values.yaml`](./dev-cluster-01/deployment-files/headlamp-data-values.yaml). These are VKS add-on data values, not upstream Headlamp Helm chart values.

| Setting | Lab value | Release default | Purpose |
|---------|-----------|-----------------|---------|
| `namespace` / `createNamespace` | `headlamp` / `false` | `headlamp` / `true` | Use the namespace the scripts create first, so the TLS Secret exists before Headlamp. |
| `gatewayApi.enabled` | `true` | `false` | Publish Headlamp through Gateway API. |
| `gatewayApi.gateway.className` | `istio` | `istio` | Istio Gateway API controller. |
| `gatewayApi.gateway.create` / `name` | `false` / `headlamp-istio-gateway` | `true` / `headlamp-gateway` | Attach to the Gateway from script `12` instead of creating one. |
| `hostname` | `dev-headlamp.platformlab.vcf` | `headlamp.vks.example.com` | Headlamp host name. |
| `replicaCount` | `2` | `1` | Redundant Headlamp. |
| `resources.limits.memory` | `512Mi` | `256Mi` | Headroom for plugins. |
| `resources.requests` / `limits.cpu` | `100m`, `128Mi` / `500m` | Same | Baseline and ceiling. |
| `service.type` | `ClusterIP` | `LoadBalancer` | Internal only; the Gateway publishes it. |
| `service.port` / `targetPort` | `443` / `443` | Same | **Not applied.** The add-on creates Service port `80` → container port `4466` (plain HTTP). See the note below. |
| `tls.certManager.enabled` / `existingSecret` | `false` / `headlamp-gateway-tls` | `true` / `""` | Use the lab certificate, not a self-signed cert-manager CA. |
| `oidc.enabled` | `false` | `false` | Token login for the lab. |
| `pluginsManager.enabled` | `false` | `false` | No dynamic plugin manager. |
| `config.pluginsDir` / `watchPlugins` | `/headlamp-plugins` / `false` | Same | Standard plugin folder, not watched. |
| `image.repository` / `tag` | `""` / `""` | Same | Package-managed image. |
| `nodeSelector` | `kubernetes.io/os: linux` | Same | Linux worker nodes. |
| `nsLimitRange.defaultRequests` | `100m` CPU, `128Mi` memory | Same | Defaults for pods without requests. |

> **Note:** The add-on does not apply `service.port` or `service.targetPort`. On a live install, the `headlamp` Service is `http` port `80` → `4466`, Headlamp runs with `-in-cluster`, and the add-on's HTTPRoute `headlamp-route` sends traffic to `headlamp:80`. TLS ends at the Gateway; traffic from the Gateway to Headlamp is plain HTTP inside the cluster.

<details>
<summary><code>headlamp-data-values.yaml</code> — full file (DEV)</summary>

```yaml
config:
  extraArgs: []
  pluginsDir: /headlamp-plugins
  watchPlugins: false


# Pre-create the namespace to stage the TLS Secret before Headlamp is deployed.
createNamespace: false

gatewayApi:
  enabled: true
  gateway:
    className: istio
    create: false
    name: headlamp-istio-gateway

hostname: dev-headlamp.platformlab.vcf

# Package-managed image; do not override the repository or tag.
image:
  pullPolicy: IfNotPresent
  repository: ""
  tag: ""

installedAddons: []

namespace: headlamp

nodeSelector:
  kubernetes.io/os: linux

nsLimitRange:
  defaultRequests:
    cpu: 100m
    memory: 128Mi

# Token login for lab validation. Use an identity provider and least-privilege RBAC in production.
oidc:
  enabled: false
  useCookie: false
  usePKCE: false

pluginsManager:
  enabled: false

priorityClassName: ""

replicaCount: 2

resources:
  limits:
    cpu: 500m
    memory: 512Mi
  requests:
    cpu: 100m
    memory: 128Mi

# Request a ClusterIP Service for the Headlamp Gateway backend.
service:
  port: 443
  targetPort: 443
  type: ClusterIP

# Use the pre-created enterprise TLS Secret in the headlamp namespace.
tls:
  certManager:
    enabled: false
  existingSecret: headlamp-gateway-tls

tolerations: []
```

</details>

The QA file differs only in `hostname: qa-headlamp.platformlab.vcf`.

### 4.7. Login Access Models

Run **either** script `13` or script `14` on a cluster. Both install the same add-on with the same values. They differ only in the rights given to service account `kube-system:headlamp-admin`, whose token you use to log in.

| Access | Script `13` – scoped | Script `14` – cluster-admin |
|--------|----------------------|-----------------------------|
| Dashboard | Read the configured resources in all namespaces, **including Secret values**. | Read and change everything, including Secrets and RBAC. |
| Management | Manage PersistentVolumeClaims, PersistentVolumes, StorageClasses and VolumeAttributesClasses. | Manage storage and workloads, delete namespaces, grant rights to others. |
| New resource types | May need a new RBAC rule. | Covered by the binding. |
| ClusterRoleBindings | `headlamp-dashboard-view`, `-node-reader`, `-crd-reader`, `-resource-reader`, `-storage-manager`, `headlamp-admin-node-metrics` | `headlamp-dashboard-cluster-admin` |

Rights of the scoped account (script `13`). All bindings are cluster-wide.

| Resource or grant | API group | Verbs | What Headlamp can show |
|-------------------|-----------|-------|------------------------|
| `view` ClusterRole | Multiple | As defined by `view` | Namespaces, workloads, Services, ConfigMaps, events, pod logs and pod metrics. |
| `nodes` | Core | get, list, watch | Node inventory, status, capacity and labels. |
| `nodes` | `metrics.k8s.io` | get, list | CPU and memory usage by node. |
| `customresourcedefinitions` | `apiextensions.k8s.io` | get, list, watch | Installed custom resource types. |
| `secrets`, `serviceaccounts` | Core | get, list, watch | Secret values and service accounts in every namespace. |
| `roles`, `clusterroles`, `rolebindings`, `clusterrolebindings` | `rbac.authorization.k8s.io` | get, list, watch | Who has which rights. |
| `priorityclasses`, `runtimeclasses`, `leases` | `scheduling.k8s.io`, `node.k8s.io`, `coordination.k8s.io` | get, list, watch | Scheduling priorities, runtime handlers, leader-election leases. |
| `validatingwebhookconfigurations` | `admissionregistration.k8s.io` | get, list, watch | Admission webhooks. |
| `ingresses`, `ingressclasses` | `networking.k8s.io` | get, list, watch | Ingress rules and classes. |
| `gateways`, `gatewayclasses`, `httproutes`, `grpcroutes`, `referencegrants`, `backendtlspolicies` | `gateway.networking.k8s.io` | get, list, watch | Gateway API resources and status. |
| `xbackendtrafficpolicies` | `gateway.networking.x-k8s.io` | get, list, watch | Experimental backend traffic policies, if installed. |
| `persistentvolumeclaims`, `persistentvolumes` | Core | Full management | Manage storage claims and volumes. |
| `storageclasses`, `volumeattributesclasses` | `storage.k8s.io` | Full management | Manage storage classes. |

Full management is `create`, `delete`, `deletecollection`, `get`, `list`, `patch`, `update` and `watch`.

### 4.8. DNS Records and Certificates

Create one A record per host name, pointing at its Gateway IP:

| Host name | A record |
|-----------|----------|
| `dev-headlamp.platformlab.vcf` | `192.168.208.110` |
| `qa-headlamp.platformlab.vcf` | `192.168.208.111` |

The certificate utilities write to `utilities/certificates/`. Each certificate is 4096-bit, valid 3650 days and signed by the lab CA.

| Script | Creates |
|--------|---------|
| [`01-create-custom-ca-cert.sh`](./utilities/01-create-custom-ca-cert.sh) | The lab CA for `platformlab.vcf`. Run once. |
| [`02-create-wildcard.platformlab.vcf.sh`](./utilities/02-create-wildcard.platformlab.vcf.sh) | `*.platformlab.vcf`, used by the shared Istio Gateway (script `11`). |
| [`03-create-dev-headlamp.platformlab.vcf.sh`](./utilities/03-create-dev-headlamp.platformlab.vcf.sh) | `dev-headlamp.platformlab.vcf` |
| [`04-create-qa-headlamp.platformlab.vcf.sh`](./utilities/04-create-qa-headlamp.platformlab.vcf.sh) | `qa-headlamp.platformlab.vcf` |

Copy each host's certificate chain (`<FQDN>.cer.plusCA`) and private key (`<FQDN>.key`) into the `certificates/` folder beside the cluster scripts. Scripts `12`, `13` and `14` load them into TLS Secret `headlamp-gateway-tls`.

---

## 5. Install Headlamp with the VCF CLI

These steps install Headlamp on `dev-cluster-01`. cert-manager and Istio must already be `Ready`. For QA, use `qa-namespace`, `qa-cluster-02` and the QA host name and IP.

### 5.1. Select the Supervisor Context

```bash
CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01

# Refresh the Supervisor login
vcf context refresh ${CONTEXT_NAME}

# Select the Supervisor context with the cluster's namespace
vcf context use ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}

# List the add-ons installed on the cluster
vcf addon install list --cluster-name ${CLUSTER_NAME}
```

On a new cluster, only the system add-on is present:

```text
  ADDONNAME        NAMESPACE      ADDONRELEASENAME                                                     PAUSED  READY  DELETE/UPGRADE
  helm-controller  dev-namespace  helm-controller.kubernetes.vmware.com.1.5.4-v4.01.04-vmware.1-vks.1  false   True   NotAllowed
```

**Check:** After scripts `10` and `11`, `cert-manager` and `istio` are also listed with `READY True`.

### 5.2. Discover the Headlamp Releases

```bash
# List every add-on in the configured repositories
vcf addon available list

# List the Headlamp releases
vcf addon available list headlamp
```

```text
  NAMESPACE                 ADDONNAME                    DESCRIPTION
  vmware-system-vks-public  ako                          Integrates VMware NSX Advanced Load Balancer with Kubernetes for L4-L7 services.
  vmware-system-vks-public  cert-manager                 Certificate management
  vmware-system-vks-public  contour                      An ingress controller
  vmware-system-vks-public  external-dns                 This package provides DNS synchronization functionality.
  vmware-system-vks-public  fluent-bit                   Fluent Bit is a fast Log Processor and Forwarder
  vmware-system-vks-public  gatekeeper                   Policy enforcement for Kubernetes via OPA Gatekeeper
  vmware-system-vks-public  harbor                       OCI Registry
  vmware-system-vks-public  headlamp                     Web UI for Kubernetes (Headlamp).
  vmware-system-vks-public  helm-controller              declarative Helm chart lifecycle management
  vmware-system-vks-public  istio                        networking service mesh solution for containers
  vmware-system-vks-public  multus-cni                   This package provides the ability for enabling attaching multiple network
                                                         interfaces to pods in Kubernetes
  vmware-system-vks-public  nfs-client                   A CSI for NFS.
  vmware-system-vks-public  prometheus                   A time series database for your metrics
  vmware-system-vks-public  sriov-network-device-plugin  The SR-IOV Network Device Plugin is Kubernetes device plugin for discovering and
                                                         advertising SR-IOV virtual functions (VFs) available on a Kubernetes host
  vmware-system-vks-public  telegraf                     collect and report metrics
  vmware-system-vks-public  vault-injector               Vault Agent Injector for Secret Store Service
  vmware-system-vks-public  velero                       Velero is an open source tool to safely backup and restore, perform disaster
                                                         recovery, and migrate Kubernetes cluster resources and persistent volumes.
  vmware-system-vks-public  vsphere-pv-csi-webhook       vSphere paravirtual CSI provider webhook
  vmware-system-vks-public  whereabouts                  A CNI IPAM plugin that assigns IP addresses cluster-wide
  vmware-system-vks-public  windows-gmsa-webhook         Windows Group Managed Service Accounts (GMSA) Kubernetes Webhook
```

```text
  NAMESPACE                 ADDONNAME  VERSION                ADDON-RELEASE-NAME                                    PACKAGE
  vmware-system-vks-public  headlamp   0.42.0+vmware.1-vks.1  headlamp.kubernetes.vmware.com.0.42.0-vmware.1-vks.1  headlamp.kubernetes.vmware.com/0.42.0+vmware.1-vks.1
```

**Check:** Release `headlamp.kubernetes.vmware.com.0.42.0-vmware.1-vks.1` is listed.

### 5.3. Create the Namespace, TLS Secret and Gateway

Headlamp attaches to an existing Gateway, so create it first, in the workload cluster.

```bash
# Select the workload cluster
vcf context use ${CLUSTER_NAME}:${CLUSTER_NAME}

# Namespace with privileged Pod Security labels
kubectl apply -f deployment-files/11-create-headlamp-namespace.yaml

# TLS Secret from the lab certificate chain and key
kubectl create secret tls headlamp-gateway-tls -n headlamp \
  --cert=certificates/dev-headlamp.platformlab.vcf.cer.plusCA \
  --key=certificates/dev-headlamp.platformlab.vcf.key

# Dedicated Headlamp Gateway (section 7.1)
kubectl apply -f deployment-files/10-create-headlamp-istio-gateway.yaml

# Wait until Istio programs it
kubectl wait gateways.gateway.networking.k8s.io/headlamp-istio-gateway -n headlamp \
  --for=condition=Programmed --timeout=10m
```

**Check:** `kubectl get gateways.gateway.networking.k8s.io -n headlamp` shows `PROGRAMMED True` and address `192.168.208.110`.

### 5.4. Write the Add-on Values

```bash
# Select the Supervisor context again
vcf context use ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}

# Export the defaults of the exact release you will install
vcf addon available-releases get headlamp.kubernetes.vmware.com.0.42.0-vmware.1-vks.1 \
  --values-config-file-output headlamp-default-data-values.yaml
```

Then write `headlamp-data-values.yaml`. Use the full file in [section 4.6](#46-headlamp-values), or copy [`deployment-files/headlamp-data-values.yaml`](./dev-cluster-01/deployment-files/headlamp-data-values.yaml).

### 5.5. Install Headlamp

```bash
# Install the add-on with the lab values
vcf addon install create headlamp --cluster-name ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE} \
  --addon-release-name headlamp.kubernetes.vmware.com.0.42.0-vmware.1-vks.1 \
  --values-config-file headlamp-data-values.yaml --yes

# Wait for the ClusterAddon to be Ready
kubectl wait clusteraddon/${CLUSTER_NAME}-headlamp -n ${CLUSTER_NAMESPACE} \
  --for=condition=Ready --timeout=10m

# Show the add-ons
vcf addon install list --cluster-name ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE}
```

```text
  ADDONNAME        NAMESPACE      ADDONRELEASENAME                                                     PAUSED  READY  DELETE/UPGRADE
  cert-manager     dev-namespace  cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1             false   True   Allowed
  contour          dev-namespace  contour.kubernetes.vmware.com.1.33.4-vmware.1-vks.1                  false   True   Allowed
  headlamp         dev-namespace  headlamp.kubernetes.vmware.com.0.42.0-vmware.1-vks.1                 false   True   Allowed
  helm-controller  dev-namespace  helm-controller.kubernetes.vmware.com.1.5.4-v4.01.04-vmware.1-vks.1  false   True   NotAllowed
  istio            dev-namespace  istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1                    false   True   Allowed
```

**Check:** `headlamp` shows `READY True`. (`contour` is left over from an earlier project; Headlamp does not need it.) To change values later, use `vcf addon install update headlamp` with the same values file and no `--addon-release-name`.

### 5.6. Verify in the Workload Cluster

```bash
# Select the workload cluster
vcf context use ${CLUSTER_NAME}:${CLUSTER_NAME}

# Headlamp pods, Service and Deployment
kubectl get all -n headlamp

# Pods spread across worker nodes
kubectl -n headlamp get deployments,pods -o wide

# Gateway API CRDs and the Istio GatewayClass
kubectl get crd gateways.gateway.networking.k8s.io
kubectl get gatewayclass
```

```text
NAME                            READY   STATUS    RESTARTS   AGE
pod/headlamp-77d646b8b7-jk9hq   1/1     Running   0          4m18s
pod/headlamp-77d646b8b7-wwbqh   1/1     Running   0          4m18s

NAME               TYPE        CLUSTER-IP      EXTERNAL-IP   PORT(S)   AGE
service/headlamp   ClusterIP   10.102.204.42   <none>        80/TCP    4m18s

NAME                       READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/headlamp   2/2     2            2           4m18s

NAME                                  DESIRED   CURRENT   READY   AGE
replicaset.apps/headlamp-77d646b8b7   2         2         2       4m18s
```

```text
NAME                       READY   UP-TO-DATE   AVAILABLE   AGE     CONTAINERS   IMAGES                                                                                                                                                                      SELECTOR
deployment.apps/headlamp   2/2     2            2           7m44s   headlamp     projects.packages.broadcom.com/vsphere/supervisor/vks-standard-packages/3.7.0-20260618/vks-addons@sha256:98af5c12f1e7eda64cc770efeb9907616f3373bd12743411a4783cadf8fbafa1   app.kubernetes.io/name=headlamp,kapp.k14s.io/app=1795040777314495885

NAME                            READY   STATUS    RESTARTS   AGE     IP           NODE                                                   NOMINATED NODE   READINESS GATES
pod/headlamp-77d646b8b7-jk9hq   1/1     Running   0          7m44s   10.95.3.71   dev-cluster-01-dev-cluster-01-np01-6jl2w-jpfjc-6vmfj   <none>           <none>
pod/headlamp-77d646b8b7-wwbqh   1/1     Running   0          7m44s   10.95.2.64   dev-cluster-01-dev-cluster-01-np01-6jl2w-jpfjc-k5sgl   <none>           <none>
```

```text
NAME                                 CREATED AT
gateways.gateway.networking.k8s.io   2026-11-15T22:24:16Z

NAME           CONTROLLER                    ACCEPTED   AGE
istio          istio.io/gateway-controller   True       12m
istio-remote   istio.io/unmanaged-gateway    True       12m
```

**Check:** Both pods are `Running` on different nodes, the Service is `ClusterIP` on `80/TCP`, and GatewayClass `istio` is `ACCEPTED True`.

### 5.7. Create the Login Account and Token

Apply the RBAC for the access model you chose (section 4.7). The scoped rules are in script [`13`](./dev-cluster-01/13-install-headlamp-addon-vcf-cli.sh); the cluster-admin binding is below.

```bash
# Service account used for Headlamp login
kubectl create serviceaccount headlamp-admin -n kube-system

# Cluster-admin model (script 14). For the scoped model, apply the rules from script 13 instead.
kubectl create clusterrolebinding headlamp-dashboard-cluster-admin \
  --serviceaccount=kube-system:headlamp-admin --clusterrole=cluster-admin

# Eight-hour login token
kubectl create token headlamp-admin -n kube-system --duration=8h
```

**Check:** The command prints a JWT token. Paste it on the Headlamp login page (section 7.3).

---

## 6. Install with Scripts

Run the scripts in order from the cluster folder. Each one waits for its resources before it ends.

```bash
# Enter the DEV folder (use qa-cluster-02 for QA)
cd dev-cluster-01
```

| Order | Script | Context | What it does |
|-------|--------|---------|--------------|
| 1 | [`01-create-supervisor-context.sh`](./dev-cluster-01/01-create-supervisor-context.sh) | — | Fetches the Supervisor certificate with OpenSSL, recreates the `supervisor` context with `--ca-certificate`, selects it and lists the nodes. |
| 2 | [`02-create-vks-cluster-context.sh`](./dev-cluster-01/02-create-vks-cluster-context.sh) | — | Recreates the `dev-cluster-01` workload context the same way, selects it and lists the nodes. |
| 3 | [`10-install-cert-manager-addon-vcf-cli.sh`](./dev-cluster-01/10-install-cert-manager-addon-vcf-cli.sh) | Supervisor | Exports the release defaults, writes values with Gateway API support on, installs or updates cert-manager, waits for `Ready` and lists its resources. |
| 4 | [`11-install-istio-addon-vcf-cli.sh`](./dev-cluster-01/11-install-istio-addon-vcf-cli.sh) | Supervisor, then workload | Installs Istio for Gateway API, checks the Gateway API CRDs, creates `istio-gateway` with the wildcard TLS Secret and a shared HTTP/HTTPS Gateway, waits for `Programmed` and prints its IP. |
| 5 | [`12-create-headlamp-gateway.sh`](./dev-cluster-01/12-create-headlamp-gateway.sh) | Workload | Creates namespace `headlamp`, TLS Secret `headlamp-gateway-tls` and Gateway `headlamp-istio-gateway` (HTTPS 443, requested IP). Waits for `Programmed` and an address, then prints the Gateway IP and DNS record. |
| 6a | [`13-install-headlamp-addon-vcf-cli.sh`](./dev-cluster-01/13-install-headlamp-addon-vcf-cli.sh) | Workload, Supervisor, workload | Applies the namespace with Pod Security labels and the TLS Secret, exports the release defaults, writes the values (4.6), installs or updates Headlamp and waits for `Ready`. Creates `kube-system:headlamp-admin` with **scoped** RBAC (4.7), then prints the Gateway IP, DNS record and an eight-hour token. |
| 6b | [`14-install-headlamp-cluster-admin-vcf-cli.sh`](./dev-cluster-01/14-install-headlamp-cluster-admin-vcf-cli.sh) | Workload, Supervisor, workload | Same as `13`, but binds `headlamp-admin` to **cluster-admin**. Run this **instead of** `13`. |

```bash
# Run each script in turn
bash ./01-create-supervisor-context.sh
bash ./02-create-vks-cluster-context.sh
bash ./10-install-cert-manager-addon-vcf-cli.sh
bash ./11-install-istio-addon-vcf-cli.sh
bash ./12-create-headlamp-gateway.sh

# Then one of these two
bash ./13-install-headlamp-addon-vcf-cli.sh
# bash ./14-install-headlamp-cluster-admin-vcf-cli.sh
```

Skip `10` and `11` if cert-manager and Istio are already installed from the [Istio project](../50-install-vks-addon-istio/Readme.md).

| Behavior | Scripts |
|----------|---------|
| Stop on the first error (`set -e`) | `01`, `02`, `12`, `22`, `23`, `24` |
| Keep going after a failed command; read the output | `10`, `11`, `13`, `14`, `21` |
| Safe to rerun (create or update) | `10`, `12`, `13`, `14` |
| Create only; fails if Istio is already installed | `11` |

> **Note:** Scripts `13` and `14` print a login token to the terminal. Anyone who copies it has the account's rights until it expires. Clear your terminal history if others can read it.

---

## 7. Publish and Log In to Headlamp

The dedicated Gateway terminates TLS on port 443 for one host name. Its listener accepts routes only from the `headlamp` namespace, where the add-on creates its HTTPRoute.

```mermaid
sequenceDiagram
    participant C as Browser
    participant G as headlamp-istio-gateway<br/>(Envoy, 192.168.208.110)
    participant R as HTTPRoute<br/>headlamp namespace
    participant H as headlamp Service
    participant K as Kubernetes API
    C->>G: HTTPS :443 dev-headlamp.platformlab.vcf<br/>(SNI, TLS headlamp-gateway-tls)
    G->>R: match host name
    R->>H: forward
    H-->>C: Headlamp login page
    C->>H: paste headlamp-admin token
    H->>K: API calls with the token
    K-->>H: allowed by RBAC (4.7)
    H-->>C: cluster views
```

### 7.1. Headlamp Gateway

Script `12` writes [`10-create-headlamp-istio-gateway.yaml`](./dev-cluster-01/deployment-files/10-create-headlamp-istio-gateway.yaml) and applies it.

| Resource | Namespace | Settings |
|----------|-----------|----------|
| Secret `headlamp-gateway-tls` | `headlamp` | `dev-headlamp.platformlab.vcf` chain and key |
| Gateway `headlamp-istio-gateway` | `headlamp` | Class `istio`, address `192.168.208.110`, listener `https` 443 (Terminate), routes from `headlamp` only |

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: headlamp-istio-gateway
  namespace: headlamp
spec:
  gatewayClassName: istio
  addresses:
    - type: IPAddress
      value: "192.168.208.110"
  listeners:
    - name: https
      hostname: dev-headlamp.platformlab.vcf
      protocol: HTTPS
      port: 443
      tls:
        mode: Terminate
        certificateRefs:
          - kind: Secret
            name: headlamp-gateway-tls
      allowedRoutes:
        namespaces:
          from: Selector
          selector:
            matchLabels:
              kubernetes.io/metadata.name: headlamp
```

```bash
bash ./12-create-headlamp-gateway.sh
```

DEV output:

```text
# ------------------------------------------------------------------------------------------------------------
# Gateway IP address and DNS configuration
# ------------------------------------------------------------------------------------------------------------
Retrieve the Gateway IP address.
Display the required DNS configuration.

# ------------------------------------------------------------------------------------------------------------
Gateway IP Address : 192.168.208.110
DNS A Record       : dev-headlamp.platformlab.vcf -> 192.168.208.110
# ------------------------------------------------------------------------------------------------------------
```

QA prints `192.168.208.111` and `qa-headlamp.platformlab.vcf`.

**Check:** The Gateway is `Programmed` and has its address (the script waits for both). Create the DNS record from section 4.8.

### 7.2. Headlamp Add-on and Token

```bash
bash ./13-install-headlamp-addon-vcf-cli.sh
```

DEV output (token shortened):

```text
+------------------------------------------------------------------------------------------------------------+
| Headlamp Access Information                                                                                |
+------------------------------------------------------------------------------------------------------------+
| Gateway IP Address   : 192.168.208.110                                                                   |
| DNS A Record         : dev-headlamp.platformlab.vcf -> 192.168.208.110                                   |
+------------------------------------------------------------------------------------------------------------+

+------------------------------------------------------------------------------------------------------------+
| Headlamp Authentication Token                                                                              |
+------------------------------------------------------------------------------------------------------------+
Headlamp authenticates as system:serviceaccount:kube-system:headlamp-admin.

+------------------------------------------------------------------------------------------------------------+
eyJhbGciOiJSUzI1NiIsImtpZCI6...<token>
+------------------------------------------------------------------------------------------------------------+

The Headlamp token is valid for 8 hours from issuance.
Run this command to generate a new token.
kubectl --context dev-cluster-01:dev-cluster-01 create token headlamp-admin -n kube-system --duration=8h
```

**Check:** The add-on is `Ready` and a token is printed. Rerun the last command to get a new token after it expires.

### 7.3. Log In

1. Open `https://dev-headlamp.platformlab.vcf/` from a client that trusts the lab CA.
2. Paste the token on the **Authentication** page and select **Authenticate**.
3. **Check:** The cluster **Overview** opens with nodes, workloads and events (section 11).

---

## 8. Verify the Deployment

### 8.1. Installation Checks

```bash
# On the Supervisor: add-on state
vcf context use supervisor:dev-namespace
vcf addon install list --cluster-name dev-cluster-01 -n dev-namespace

# In the workload cluster: Headlamp, Gateway, route and login account
kubectl config use-context dev-cluster-01:dev-cluster-01
kubectl get pods,svc -n headlamp
kubectl get gateways.gateway.networking.k8s.io,httproute -n headlamp
kubectl get secret headlamp-gateway-tls -n headlamp
kubectl get serviceaccount headlamp-admin -n kube-system
kubectl get clusterrolebinding | grep headlamp
```

| Check | Expected |
|-------|----------|
| Add-ons | `cert-manager`, `istio` and `headlamp` `READY True` |
| Headlamp pods | Two `Running`, on different nodes |
| Gateway | `headlamp-istio-gateway` `PROGRAMMED True`, address `192.168.208.110` |
| HTTPRoute | `headlamp-route` in `headlamp`, attached to `headlamp-istio-gateway`, backend `headlamp:80` |
| Login account | `headlamp-admin` exists; bindings from script `13` (six) or `14` (one) |

### 8.2. HTTPS and UI Checks

```bash
# Test Headlamp through the Gateway IP, before DNS exists (-k skips CA validation)
curl -fkv --max-time 15 --resolve dev-headlamp.platformlab.vcf:443:192.168.208.110 https://dev-headlamp.platformlab.vcf/

# Check that the scoped account cannot delete namespaces (expect "no")
kubectl auth can-i delete namespaces --as=system:serviceaccount:kube-system:headlamp-admin
```

| URL or page | Check |
|-------------|-------|
| `https://dev-headlamp.platformlab.vcf/` | The certificate is issued for the host name by the lab CA, and the login page opens. |
| **Overview** | Nodes, pods and events show without permission errors. |
| **Gateways** view | `headlamp-istio-gateway` and the shared `istio-gateway` are listed. |
| **Security** view | Service accounts, roles and bindings are listed. |

---

## 9. Remove Headlamp

> **Note:** Script `22` deletes the `headlamp` namespace and everything left in it. Service account `headlamp-admin` and its ClusterRoles and bindings **stay**; delete them by hand if you no longer need them.

Run the remove scripts in this order, from `dev-cluster-01/` (or `qa-cluster-02/`). Stop after `22` to keep cert-manager and Istio for other projects.

| Order | Script | What it does |
|-------|--------|--------------|
| 1 | [`21-delete-headlamp-addon-vcf-cli.sh`](./dev-cluster-01/21-delete-headlamp-addon-vcf-cli.sh) | Deletes the Headlamp add-on, waits for its `ClusterAddon` to go and deletes any retained `AddonConfig`. |
| 2 | [`22-delete-headlamp-gateway.sh`](./dev-cluster-01/22-delete-headlamp-gateway.sh) | Deletes `headlamp-istio-gateway`, `headlamp-gateway-tls` and namespace `headlamp`. |
| 3 | [`23-delete-istio-addon-vcf-cli.sh`](./dev-cluster-01/23-delete-istio-addon-vcf-cli.sh) | Deletes the Istio add-on and its `AddonConfig`, then the shared Gateway, the `istio` and `istio-remote` GatewayClasses and namespace `istio-gateway`. |
| 4 | [`24-delete-cert-manager-addon-vcf-cli.sh`](./dev-cluster-01/24-delete-cert-manager-addon-vcf-cli.sh) | Deletes the cert-manager add-on and any retained `AddonConfig`. |

```bash
# Remove the login account and its bindings (script 14 shown; for 13, delete its six bindings and five ClusterRoles)
kubectl delete clusterrolebinding headlamp-dashboard-cluster-admin
kubectl delete serviceaccount headlamp-admin -n kube-system
```

Then remove the DNS records from section 4.8.

---

## 10. Troubleshooting

| Symptom | Check or action |
|---------|-----------------|
| Script or file not found | Run scripts from `dev-cluster-01/` or `qa-cluster-02/`. |
| Authentication fails | Run `vcf context refresh supervisor` (or the cluster name) to see the error. Rerun `01` or `02`. |
| `ClusterAddon` never `Ready` | On the Supervisor: `kubectl describe clusteraddon dev-cluster-01-headlamp -n dev-namespace`. Check the values file against the exported defaults. |
| Install fails: Gateway not found | Run script `12` first. `gatewayApi.gateway.create` is `false`, so the add-on expects `headlamp-istio-gateway` to exist. |
| Gateway not `Programmed` or no address | Check that the Istio add-on is `Ready`, GatewayClass `istio` is accepted, and `ENVOY_LB_IP` is free and valid for your Supervisor networking. |
| HTTPRoute not `Accepted` | The listener accepts routes only from namespace `headlamp`. Check `kubectl describe httproute -n headlamp`. |
| TLS error or wrong certificate | Check that `certificates/<FQDN>.cer.plusCA` and its key match `APP_FQDN`, then rerun `12`. Import the lab CA into the client. |
| `http://` does not answer | Expected. The Headlamp Gateway has no port 80 listener; use `https://`. |
| Login rejected | The token expired after eight hours. Create a new one with `kubectl create token headlamp-admin -n kube-system --duration=8h`. |
| Pages show **forbidden** or are empty | The scoped account (script `13`) lacks a rule for that resource type. Add a rule, or use script `14` in a lab. |

---

## 11. Screenshots

Headlamp on a running cluster, after scripts `12` and `13`.

| View | Screenshot |
|------|------------|
| **Overview** | [![Headlamp Overview](./screen-captures/01-Headlamp-Overview.png)](./screen-captures/01-Headlamp-Overview.png) |
| **Namespaces** | [![Headlamp Namespaces](./screen-captures/02-Headlamp-Namespaces.png)](./screen-captures/02-Headlamp-Namespaces.png) |
| **Nodes** | [![Headlamp Nodes](./screen-captures/03-Headlamp-Nodes.png)](./screen-captures/03-Headlamp-Nodes.png) |
| **Map** | [![Headlamp Map](./screen-captures/04-Headlamp-Map.png)](./screen-captures/04-Headlamp-Map.png) |
| **Workloads** | [![Headlamp Workloads](./screen-captures/05-Headlamp-Workloads.png)](./screen-captures/05-Headlamp-Workloads.png) |
| **Storage** | [![Headlamp Storage](./screen-captures/06-Headlamp-Storage.png)](./screen-captures/06-Headlamp-Storage.png) |
| **Network** | [![Headlamp Network](./screen-captures/07-Headlamp-Network.png)](./screen-captures/07-Headlamp-Network.png) |
| **Gateways** | [![Headlamp Gateways](./screen-captures/08-Headlamp-Gateways.png)](./screen-captures/08-Headlamp-Gateways.png) |
| **Security** view | [![Headlamp Security](./screen-captures/09-Headlamp-Security.png)](./screen-captures/09-Headlamp-Security.png) |
| **Plugins** | [![Headlamp Plugins](./screen-captures/10-Headlamp-Plugins.png)](./screen-captures/10-Headlamp-Plugins.png) |

---

## 12. References

**VMware VKS add-ons**

- [VKS Add-ons Release Notes (VCF 9.1)][ref-release]
- [Install the Headlamp Add-on Using VCF CLI][ref-hl-vcf-cli]
- [Install the Headlamp Add-on Using kubectl][ref-hl-kubectl]
- [Manage Third-Party Plug-ins on VKS Clusters][ref-hl-plugins-vks]
- [VCF CLI Context Command Reference][ref-vcf-context]

**Headlamp**

- [Headlamp Documentation][ref-hl-docs]
- [Headlamp Plugins][ref-hl-plugins]

**Gateway API and Istio**

- [Istio 1.30: Kubernetes Gateway API][ref-istio-gateway-api]
- [Kubernetes Gateway API][ref-gateway-api]
- [Gateway API: TLS Configuration][ref-gateway-tls]

**Kubernetes access control**

- [Kubernetes: Using RBAC Authorization][ref-k8s-rbac]
- [kubectl create token][ref-k8s-token]
- [Kubernetes: Pod Security Standards][ref-k8s-pss]

[ref-release]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-1/release-notes/vks-addons-release-notes.html
[ref-hl-vcf-cli]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/installing-addons-on-vks-clusters/installing-standard-packages-on-tkg-service-clusters-installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x-install-headlamp-install-headlamp-addon-using-vcf-cli.html
[ref-hl-kubectl]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/installing-addons-on-vks-clusters/installing-standard-packages-on-tkg-service-clusters-installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x-install-headlamp-install-headlamp-addon-using-kubectl.html
[ref-hl-plugins-vks]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/installing-addons-on-vks-clusters/installing-standard-packages-on-tkg-service-clusters-installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x-install-headlamp-headlamp-plugin-management.html
[ref-vcf-context]: <https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/consumer-interfaces-in-vcf/installing-and-using-vcf-cli-v9/command-reference2/system-commands(1)/context2.html>
[ref-hl-docs]: https://headlamp.dev/docs/latest/
[ref-hl-plugins]: https://headlamp.dev/plugins
[ref-istio-gateway-api]: https://istio.io/v1.30/docs/tasks/traffic-management/ingress/gateway-api/
[ref-gateway-api]: https://gateway-api.sigs.k8s.io/
[ref-gateway-tls]: https://gateway-api.sigs.k8s.io/guides/user-guides/tls/
[ref-k8s-rbac]: https://kubernetes.io/docs/reference/access-authn-authz/rbac/
[ref-k8s-token]: https://kubernetes.io/docs/reference/kubectl/generated/kubectl_create/kubectl_create_token/
[ref-k8s-pss]: https://kubernetes.io/docs/concepts/security/pod-security-standards/
