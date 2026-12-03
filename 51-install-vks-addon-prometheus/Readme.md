<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-12-02"
description: Install the Prometheus add-on on VKS clusters in VCF 9.1.1 with the VCF CLI, install Grafana with Helm and ten Prometheus dashboards, and publish both over HTTPS through dedicated Istio Gateway API Gateways.
keywords: VCF 9.1.1, VKS, VKS Add-ons, Prometheus, Grafana, Helm, kube-state-metrics, node-exporter, cAdvisor, Istio, Gateway API, HTTPRoute, TLS, NSX VPC
lang: en
-->

# Install the Prometheus Add-on on VKS

This guide shows how to install the **Prometheus** add-on on a VKS cluster in VMware Cloud Foundation (VCF) 9.1.1, add **Grafana** with Helm and **ten Prometheus dashboards**, and publish both over HTTPS through **dedicated Istio Gateway API Gateways**.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Prometheus adds metrics and dashboards to the VKS clusters from [Create VKS Clusters](../44-create-vks-cluster/Readme.md), and builds on the [Istio add-on](../50-install-vks-addon-istio/Readme.md) for HTTPS access.

## Project Overview

**Deployment objective:** Install the VKS-managed Prometheus add-on on `dev-cluster-01` and `qa-cluster-02`, install Grafana with a provisioned Prometheus data source and ten dashboards, and publish each UI on its own HTTPS host name through a dedicated Istio Gateway. Each VKS cluster gets cluster, node, pod, storage, API server and mesh metrics, kept for seven days.

**Project scope:** Two ways to reach the same configuration (VCF CLI commands run by hand, or Bash scripts run in order), backed by step-by-step procedures, package and Helm values, Gateway and HTTPRoute manifests, dashboard JSON, certificate utilities, validation checks and screenshots.

| What | Where |
|------|-------|
| **Manual steps** – step-by-step VCF CLI installation with captured output | This guide + [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) |
| **Install scripts** – create the contexts, install cert-manager, Istio and Prometheus, install Grafana and publish both UIs | [`dev-cluster-01/`](./dev-cluster-01/) · [`qa-cluster-02/`](./qa-cluster-02/) |
| **Remove scripts** – remove the Gateways, Grafana and the add-ons in reverse order | [`dev-cluster-01/`](./dev-cluster-01/) · [`qa-cluster-02/`](./qa-cluster-02/) (`20`–`25`) |
| **Package values and manifests** – Prometheus and Grafana values, Gateways, HTTPRoutes and dashboard JSON written by the scripts | [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) · [`qa-cluster-02/deployment-files/`](./qa-cluster-02/deployment-files/) |
| **Certificate utilities** – create the lab CA, the wildcard certificate and the Prometheus and Grafana certificates | [`utilities/`](./utilities/) |
| **Screenshots** – the Grafana dashboards on a running cluster | [Screenshots](#11-screenshots) |

DEV is the worked example in this guide. QA uses the same steps and file names from `qa-cluster-02/`, with its own namespace, cluster, IPs and host names (section 1).

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Prerequisites](#2-prerequisites)
3. [Monitoring Architecture and Workflow](#3-monitoring-architecture-and-workflow)
4. [Add-ons and Configuration](#4-add-ons-and-configuration)
5. [Install Prometheus with the VCF CLI](#5-install-prometheus-with-the-vcf-cli)
6. [Install with Scripts](#6-install-with-scripts)
7. [Publish Prometheus and Grafana](#7-publish-prometheus-and-grafana)
8. [Verify the Deployment](#8-verify-the-deployment)
9. [Remove Prometheus and Grafana](#9-remove-prometheus-and-grafana)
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
| Prometheus add-on | 3.5.3+vmware.1-vks.1 |
| Istio add-on | 1.30.0+vmware.1-vks.1 |
| cert-manager add-on | 1.20.2+vmware.1-vks.1 |
| Grafana | `grafana-community/grafana` Helm chart (latest at install time) |
| Supervisor endpoint | `192.168.208.4` (set in the context scripts) |

| Target | Supervisor namespace | VKS cluster | Supervisor context | Workload context |
|--------|----------------------|-------------|--------------------|------------------|
| DEV | `dev-namespace` | `dev-cluster-01` | `supervisor:dev-namespace` | `dev-cluster-01:dev-cluster-01` |
| QA | `qa-namespace` | `qa-cluster-02` | `supervisor:qa-namespace` | `qa-cluster-02:qa-cluster-02` |

| Setting | DEV | QA |
|---------|-----|----|
| Prometheus host name | `dev-prometheus.platformlab.vcf` | `qa-prometheus.platformlab.vcf` |
| Prometheus Gateway IP | `192.168.208.112` | `192.168.208.114` |
| Grafana host name | `dev-grafana.platformlab.vcf` | `qa-grafana.platformlab.vcf` |
| Grafana Gateway IP | `192.168.208.113` | `192.168.208.115` |
| Namespaces | `tanzu-system-monitoring` (Prometheus), `grafana`, `istio-gateway` | Same |

The Gateway IPs are requested with `ENVOY_LB_IP` on a Supervisor with **Distributed NSX VPC** networking. The scripts also hold commented-out values for Centralized NSX VPC (`10.55.16.112`–`.115`) and VDS networking (`192.168.197.112`–`.115`).

Add-on resources (`AddonInstall`, `AddonConfig`, `ClusterAddon`) live on the **Supervisor**. Prometheus, Grafana, the Gateways, TLS Secrets and HTTPRoutes live in the **VKS workload cluster**.

### 1.1. Add-on Compatibility in VKS Add-ons v3.8.0+20261021

Newer releases are available in VKS Add-ons v3.8.0+20261021. This lab still uses the releases above.

| Package | Support tier | Package version | v1.37 | v1.36 | v1.35 | v1.34 | v1.33 |
|---------|--------------|-----------------|-------|-------|-------|-------|-------|
| Cert Manager | Product | `1.21.2+vmware.1-vks.1` | Yes | Yes | Yes | Yes | Yes |
| Cert Manager | Product | `1.20.4+vmware.1-vks.1` | Yes | Yes | Yes | Yes | Yes |
| Cert Manager | Product | `1.19.6+vmware.4-vks.1` | Yes | Yes | Yes | Yes | Yes |
| Istio | Product | `1.31.0+vmware.1-vks.1` | Yes | Yes | Yes | Yes | |
| Istio | Product | `1.30.4+vmware.1-vks.1` | | Yes | Yes | Yes | Yes |
| Istio | Product | `1.28.10+vmware.1-vks.1` | | | Yes | Yes | Yes |
| Prometheus | Product | `3.13.3+vmware.1-vks.1` | Yes | Yes | Yes | Yes | Yes |

> **Note:** These are lab values. Run `vcf addon available list prometheus` on your own Supervisor, and check the [VKS Add-ons release notes][ref-release] before you pick a release.

---

## 2. Prerequisites

| Requirement | Details |
|-------------|---------|
| VKS clusters | `dev-cluster-01` and `qa-cluster-02` running. See [Create VKS Clusters](../44-create-vks-cluster/Readme.md). |
| CLI tools | VCF CLI 9.1.1 and a compatible kubectl. See [Install VCF CLI and kubectl](../41-install-vcf-cli-kubectl/Readme.md). |
| Contexts | A `supervisor` context and a workload context per cluster (scripts `01` and `02`). See [Create the VKS Context](../42-create-vks-context/Readme.md). |
| Shell tools | Bash, OpenSSL, curl, jq 1.6+, base64 and Helm 3. |
| cert-manager and Istio | Both add-ons `Ready` on the cluster, with the `istio` GatewayClass and the Gateway API CRDs (scripts `10` and `11`). See [Install the Istio Add-on](../50-install-vks-addon-istio/Readme.md). |
| Permissions | Manage add-ons in the Supervisor namespace. In the workload cluster: manage namespaces, Secrets, ConfigMaps, Helm releases, Gateways and HTTPRoutes. |
| Storage | StorageClass `vsan-default-storage-policy` for the 30Gi Prometheus and 10Gi Grafana volumes. |
| Load balancer | NSX VPC load balancing with one free IP per Gateway: two per cluster (section 1). |
| DNS | A records for the Prometheus and Grafana host names (section 4.9). |
| Certificates | The lab CA, wildcard and per-host certificates (section 4.9). Clients must trust the lab CA. |
| Internet access | The Grafana Helm repository, grafana.com dashboard downloads and the container registries. |

> **Note:** Neither UI is behind single sign-on. Prometheus has **no login at all**, and anyone who reaches its Gateway IP can query every metric. Restrict the Gateway IPs to management networks, or add an OIDC proxy before you use this outside a lab.

---

## 3. Monitoring Architecture and Workflow

### 3.1. Architecture

The Prometheus add-on deploys the Prometheus server, kube-state-metrics and node-exporter into `tanzu-system-monitoring`. Prometheus scrapes them, the kubelets and the API server, and keeps the data on a persistent volume. Grafana queries Prometheus over its internal ClusterIP Service. Each UI gets its own Istio Gateway, Envoy proxy and LoadBalancer IP.

```mermaid
flowchart LR
    USER["Browser<br/>dev-prometheus / dev-grafana<br/>.platformlab.vcf"]
    subgraph GW["istio-gateway namespace"]
        PGW["prometheus-gateway<br/>192.168.208.112<br/>TLS prometheus-tls"]
        GGW["grafana-gateway<br/>192.168.208.113<br/>TLS grafana-tls"]
    end
    subgraph MON["tanzu-system-monitoring"]
        PROM["prometheus-server<br/>ClusterIP :80 → 9090<br/>PVC 30Gi, 7d retention"]
        KSM["kube-state-metrics"]
        NE["node-exporter<br/>(one per node)"]
    end
    subgraph GRAF["grafana namespace"]
        GRAFANA["grafana<br/>ClusterIP :80 → 3000<br/>PVC 10Gi"]
        CM["10 dashboard<br/>ConfigMaps"]
    end
    K8S["Kubernetes API server<br/>kubelet / cAdvisor"]
    USER -->|"HTTPS 443"| PGW
    USER -->|"HTTPS 443"| GGW
    PGW -->|"HTTPRoute"| PROM
    GGW -->|"HTTPRoute"| GRAFANA
    PROM -->|"scrape"| KSM
    PROM -->|"scrape"| NE
    PROM -->|"scrape"| K8S
    GRAFANA -->|"PromQL"| PROM
    CM -->|"sidecar import"| GRAFANA
    classDef gateway fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    class PGW,GGW gateway;
    class PROM,KSM,NE,GRAFANA,CM workload;
    class K8S platform;
```

| Component | Installed by | Namespace | Exposure |
|-----------|--------------|-----------|----------|
| Prometheus server, kube-state-metrics, node-exporter | Prometheus VKS add-on | `tanzu-system-monitoring` | ClusterIP only |
| Grafana | Helm, community chart (not a VKS add-on) | `grafana` | ClusterIP only |
| `prometheus-gateway`, `grafana-gateway` | Scripts `13` and `15` | `istio-gateway` | LoadBalancer, HTTP 80 and HTTPS 443 |
| HTTPRoutes (HTTPS backend, HTTP→HTTPS redirect) | Scripts `13` and `15` | Next to each backend Service | — |

### 3.2. Deployment Workflow

You install the add-ons from the **Supervisor** context. Everything else runs in the **workload** context.

```mermaid
flowchart TB
    PREP["Certificates and DNS records<br/>(4.9)"]
    subgraph SUPERVISOR["Supervisor context · supervisor:dev-namespace"]
        CTX["01 Supervisor context<br/>02 workload context"]
        CM["10 cert-manager add-on"]
        IST["11 Istio add-on<br/>+ shared Gateway"]
        PROM["12 Prometheus add-on<br/>Wait for ClusterAddon Ready (5)"]
        CTX --> CM --> IST --> PROM
    end
    subgraph WORKLOAD["Workload context · dev-cluster-01:dev-cluster-01"]
        PGW["13 Prometheus Gateway<br/>and HTTPRoutes (7.1)"]
        GRAF["14 Grafana with Helm<br/>and ten dashboards (7.2)"]
        GGW["15 Grafana Gateway<br/>and HTTPRoutes (7.3)"]
        VERIFY["Verify targets, dashboards<br/>and HTTPS (8)"]
        PGW --> GRAF --> GGW --> VERIFY
    end
    PREP --> CTX
    PROM --> PGW
    classDef supervisor fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef prep fill:#fff2d5,stroke:#a47519,color:#513600;
    class CTX,CM,IST,PROM supervisor;
    class PGW,GRAF,GGW,VERIFY workload;
    class PREP prep;
```

---

## 4. Add-ons and Configuration

### 4.1. Add-ons and Dependencies

This project uses three VKS add-ons and one Helm chart. Install them in this order. The **Depends on** column shows what each one needs.

| Order | Component | Type | Release | Script | Namespace | Depends on | Used by |
|-------|-----------|------|---------|--------|-----------|------------|---------|
| — | helm-controller | VKS system add-on, preinstalled | `1.5.4-v4.01.04-vmware.1-vks.1` | — | — | — | Not used here; Grafana uses the Helm CLI. Cannot be deleted (`NotAllowed`). |
| 1 | cert-manager | VKS add-on | `1.20.2+vmware.1-vks.1` | `10` | `cert-manager` | Gateway API CRDs (`enableGatewayAPI: true`) | Lab baseline. No Issuer is created; the Gateways use pre-created certificates. |
| 2 | Istio | VKS add-on | `1.30.0+vmware.1-vks.1` | `11` | `istio-system`, `istio-gateway` | Gateway API CRDs, NSX VPC LoadBalancer, wildcard certificate | GatewayClass `istio` for scripts `13` and `15` |
| 3 | Prometheus | VKS add-on | `3.5.3+vmware.1-vks.1` | `12` | `tanzu-system-monitoring` | StorageClass `vsan-default-storage-policy` | Grafana data source; Prometheus Gateway (`13`) |
| 4 | Grafana | Helm chart `grafana-community/grafana` | Latest at install time | `14` | `grafana` | Prometheus Service, StorageClass, internet access | Grafana Gateway (`15`) |

```mermaid
flowchart TB
    CRD["Gateway API CRDs<br/>(in the VKS cluster)"]
    LB["NSX VPC LoadBalancer"]
    SC["StorageClass<br/>vsan-default-storage-policy"]
    CERT["Lab CA and certificates<br/>(4.9)"]
    CM["1 · cert-manager add-on<br/>script 10"]
    IST["2 · Istio add-on<br/>GatewayClass istio · script 11"]
    PROM["3 · Prometheus add-on<br/>script 12"]
    GRAF["4 · Grafana Helm chart<br/>script 14"]
    PGW["Prometheus Gateway<br/>script 13"]
    GGW["Grafana Gateway<br/>script 15"]
    CRD --> CM
    CRD --> IST
    LB --> IST
    CM -.->|"installed first"| IST
    SC --> PROM
    SC --> GRAF
    IST --> PGW
    PROM --> PGW
    PROM -->|"data source"| GRAF
    IST --> GGW
    GRAF --> GGW
    CERT --> PGW
    CERT --> GGW
    classDef base fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef addon fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    class CRD,LB,SC,CERT base;
    class CM,IST,PROM addon;
    class GRAF,PGW,GGW workload;
```

Prometheus itself installs without Istio. Istio is needed only to publish the UIs over HTTPS.

The values files each component was installed with:

| Add-on | Version | Install release | Values file | Full file |
|--------|---------|-----------------|-------------|-----------|
| cert-manager | `1.20.2+vmware.1-vks.1` | `cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1` | `cert-manager-data-values.yaml` — [DEV](./dev-cluster-01/deployment-files/cert-manager-data-values.yaml) · [QA](./qa-cluster-02/deployment-files/cert-manager-data-values.yaml) | [4.4](#44-cert-manager-values) |
| Istio | `1.30.0+vmware.1-vks.1` | `istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1` | `istio-gateway-api-data-values.yaml` — [DEV](./dev-cluster-01/deployment-files/istio-gateway-api-data-values.yaml) · [QA](./qa-cluster-02/deployment-files/istio-gateway-api-data-values.yaml) | [4.5](#45-istio-values-and-shared-gateway) |
| Prometheus | `3.5.3+vmware.1-vks.1` | `prometheus.kubernetes.vmware.com.3.5.3-vmware.1-vks.1` | `prometheus-data-values.yaml` — [DEV](./dev-cluster-01/deployment-files/prometheus-data-values.yaml) · [QA](./qa-cluster-02/deployment-files/prometheus-data-values.yaml) | [4.6](#46-prometheus-values) |
| Grafana (Helm, not an add-on) | Latest chart at install time | `grafana-community/grafana` | `grafana-data-values.yaml` — [DEV](./dev-cluster-01/deployment-files/grafana-data-values.yaml) · [QA](./qa-cluster-02/deployment-files/grafana-data-values.yaml) | [4.8](#48-grafana-values-and-dashboards) |

The add-ons install with `vcf addon install create <name> --addon-release-name <release> --values-config-file <file>`. Grafana installs with `helm upgrade --install grafana grafana-community/grafana --values <file>`.

### 4.2. Script Settings

Each script holds its settings at the top of the file. Replace the lab values with your own. Keep credentials local; do not commit them.

| Setting | Scripts | Purpose |
|---------|---------|---------|
| `SUPERVISOR_API_ENDPOINT`, `VCF_CLI_VSPHERE_USERNAME`, `VCF_CLI_VSPHERE_PASSWORD` | `01`, `02` | Supervisor address and SSO credentials. |
| `CONTEXT_NAME` | `01`, `10`–`12`, `23`–`25` | Supervisor context name; default `supervisor`. |
| `CLUSTER_NAMESPACE`, `CLUSTER_NAME` | All | Target vSphere Namespace and VKS cluster. |
| `CERT_MANAGER_RELEASE`, `ISTIO_RELEASE`, `PROMETHEUS_RELEASE` | `10`, `11`, `12` | Pinned add-on releases. |
| `APP_FQDN`, `TLS_SECRET`, `GATEWAY_NAME`, `GATEWAY_NAMESPACE` | `13`, `15` | Host name, TLS Secret and dedicated Gateway. |
| `ENVOY_LB_IP` | `11`, `13`, `15` | Requested Gateway IP. Empty in `11` (provider-assigned). |
| `PROMETHEUS_SERVICE`, `GRAFANA_SERVICE`, `*_PORT` | `13`, `15` | Backend Service and port: `prometheus-server:80`, `grafana:80`. |
| `READY_TIMEOUT`, `LOAD_BALANCER_TIMEOUT` | All | Wait limits; `10m`. |

Scripts `11`, `13` and `15` read TLS files from `certificates/` beside them.

### 4.3. Deployment Files

Each script writes the files it applies to `deployment-files/` beside it. Both clusters hold the same set: [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) · [`qa-cluster-02/deployment-files/`](./qa-cluster-02/deployment-files/). Each rerun overwrites them.

| Script | Files | Used for |
|--------|-------|----------|
| `10` | [`cert-manager-default-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-default-data-values.yaml) | Exported release defaults (reference only). |
| `10` | [`cert-manager-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-data-values.yaml) | Values passed to `vcf addon install` (4.4). |
| `11` | [`istio-default-data-values.yaml`](./dev-cluster-01/deployment-files/istio-default-data-values.yaml) | Exported release defaults (reference only). |
| `11` | [`istio-gateway-api-data-values.yaml`](./dev-cluster-01/deployment-files/istio-gateway-api-data-values.yaml) | Values passed to `vcf addon install` (4.5). |
| `11` | [`istio-gateway-namespace.yaml`](./dev-cluster-01/deployment-files/istio-gateway-namespace.yaml) · [`istio-gateway-resource.yaml`](./dev-cluster-01/deployment-files/istio-gateway-resource.yaml) | Namespace `istio-gateway` and the shared Gateway. |
| `12` | [`prometheus-default-data-values.yaml`](./dev-cluster-01/deployment-files/prometheus-default-data-values.yaml) | Exported release defaults (reference only). |
| `12` | [`prometheus-data-values.yaml`](./dev-cluster-01/deployment-files/prometheus-data-values.yaml) | Values passed to `vcf addon install` (4.6). |
| `13` | [`13-create-prometheus-gateway.yaml`](./dev-cluster-01/deployment-files/13-create-prometheus-gateway.yaml) · [`13-prometheus-httproutes.yaml`](./dev-cluster-01/deployment-files/13-prometheus-httproutes.yaml) | Prometheus Gateway and HTTPRoutes (7.1). |
| `14` | [`grafana-data-values.yaml`](./dev-cluster-01/deployment-files/grafana-data-values.yaml) | Values passed to `helm upgrade --install` (4.8). |
| `14` | [`vks-overview-dashboard.json`](./dev-cluster-01/deployment-files/vks-overview-dashboard.json) · [`vks-best.json`](./dev-cluster-01/deployment-files/vks-best.json) | Embedded dashboards. |
| `14` | Eight `*.json` dashboards and their `*-download.json` originals | Adapted grafana.com dashboards (4.8). |
| `15` | [`15-create-grafana-gateway.yaml`](./dev-cluster-01/deployment-files/15-create-grafana-gateway.yaml) · [`15-grafana-httproutes.yaml`](./dev-cluster-01/deployment-files/15-grafana-httproutes.yaml) | Grafana Gateway and HTTPRoutes (7.3). |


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
| `istio.meshConfig.enablePrometheusMerge` | `true` | Merge Envoy and app metrics for the `kubernetes-pods` scrape job. |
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

After the install, script `11` also creates namespace `istio-gateway` (privileged Pod Security), TLS Secret `platformlab-wildcard-tls` and the shared Gateway `istio-gateway`: HTTP 80 and HTTPS 443 for `*.platformlab.vcf`, routes allowed from all namespaces. It adds `spec.addresses` only when `ENVOY_LB_IP` is set.

### 4.6. Prometheus Values

Script `12` exports the release defaults to [`prometheus-default-data-values.yaml`](./dev-cluster-01/deployment-files/prometheus-default-data-values.yaml), then writes the lab values to [`prometheus-data-values.yaml`](./dev-cluster-01/deployment-files/prometheus-data-values.yaml).

| Setting | Value | Purpose |
|---------|-------|---------|
| `namespace` | `tanzu-system-monitoring` | Dedicated monitoring namespace. |
| `deploycomponents.prometheus` | `true` | Install the Prometheus server. |
| `deploycomponents.kube-state-metrics` | `true` | Kubernetes object and workload state metrics. |
| `deploycomponents.node-exporter` | `true` | Node OS and hardware metrics. |
| `deploycomponents.alertmanager` / `pushgateway` / `prometheus-operator` | `false` | Not needed for the lab. |
| `prometheus.deployment.replicas` / `updateStrategy` | `1` / `Recreate` | One server with one single-writer volume. |
| `prometheus.deployment.containers.args` | Stock flags + `--storage.tsdb.retention.time=7d` | Keep the required flags; keep metrics for seven days. |
| `prometheus.deployment.containers.resources.requests` | `250m` CPU, `512Mi` memory | Baseline for the server. |
| `prometheus.pvc` | `30Gi`, `ReadWriteOnce`, `vsan-default-storage-policy` | Persistent metrics data. |
| `prometheus.service` | `ClusterIP`, port `80` → `9090` | Internal only; the Gateway publishes it. |
| `prometheus.config.prometheus_yml` | Replaced (section 4.7) | Fix the scrape targets. |
| `nsLimitRange.defaultRequests` | `100m` CPU, `128Mi` memory | Defaults for pods without requests. |
| `priorityClassName` | `""` | Normal scheduling priority. |

<details>
<summary><code>prometheus-data-values.yaml</code> — full file</summary>

```yaml
namespace: tanzu-system-monitoring

deploycomponents:
  alertmanager: false
  kube-state-metrics: true
  node-exporter: true
  prometheus: true
  prometheus-operator: false
  pushgateway: false

nsLimitRange:
  defaultRequests:
    cpu: 100m
    memory: 128Mi

priorityClassName: ""

prometheus:
  deployment:
    replicas: 1
    updateStrategy: Recreate
    containers:
      # The package exposes container args as a list; retain the stock required flags.
      args:
        - --storage.tsdb.retention.time=7d
        - --config.file=/etc/config/prometheus.yml
        - --storage.tsdb.path=/data
        - --web.console.libraries=/etc/prometheus/console_libraries
        - --web.console.templates=/etc/prometheus/consoles
        - --web.enable-lifecycle
      resources:
        requests:
          cpu: 250m
          memory: 512Mi
  pvc:
    accessMode: ReadWriteOnce
    storage: 30Gi
    storageClassName: vsan-default-storage-policy
  service:
    type: ClusterIP
    port: 80
    targetPort: 9090

  config:
    # Replaces the packaged prometheus.yml. The exported default referenced the
    # nonexistent 'prometheus' namespace for kube-state-metrics and node-exporter.
    # Scrape Services in tanzu-system-monitoring instead.
    prometheus_yml: |
      global:
        scrape_interval: 1m
        scrape_timeout: 10s
        evaluation_interval: 1m

      rule_files:
        - /etc/config/alerting_rules.yml
        - /etc/config/recording_rules.yml
        - /etc/config/alerts
        - /etc/config/rules

      scrape_configs:
        - job_name: prometheus
          scrape_interval: 15s
          static_configs:
            - targets: ['localhost:9090']

        # The headless Service resolves to Pods that expose metrics on port 8080.
        - job_name: kube-state-metrics
          static_configs:
            - targets:
                - prometheus-kube-state-metrics.tanzu-system-monitoring.svc.cluster.local:8080

        # Discover each node-exporter Pod endpoint, rather than load-balancing
        # all node scrapes through a single ClusterIP Service address.
        - job_name: node-exporter
          kubernetes_sd_configs:
            - role: endpoints
              namespaces:
                names:
                  - tanzu-system-monitoring
          relabel_configs:
            - action: keep
              source_labels: [__meta_kubernetes_service_name]
              regex: prometheus-node-exporter
            - action: replace
              source_labels: [__meta_kubernetes_endpoint_node_name]
              target_label: node

        # Scrape application Pods explicitly annotated for Prometheus discovery.
        - job_name: kubernetes-pods
          kubernetes_sd_configs:
            - role: pod
          relabel_configs:
            - action: keep
              source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_scrape]
              regex: 'true'
            # The dedicated node-exporter job already scrapes these pods.
            - action: drop
              source_labels: [__meta_kubernetes_namespace, __meta_kubernetes_pod_label_app, __meta_kubernetes_pod_label_component]
              regex: 'tanzu-system-monitoring;prometheus;node-exporter'
            - action: replace
              source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_scheme]
              target_label: __scheme__
              regex: (https?)
            - action: replace
              source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_path]
              target_label: __metrics_path__
              regex: (.+)
            - action: replace
              source_labels: [__address__, __meta_kubernetes_pod_annotation_prometheus_io_port]
              target_label: __address__
              regex: '([^:]+)(?::\d+)?;(\d+)'
              replacement: '$1:$2'
            - action: replace
              source_labels: [__meta_kubernetes_namespace]
              target_label: kubernetes_namespace
            - action: replace
              source_labels: [__meta_kubernetes_pod_name]
              target_label: kubernetes_pod_name

        # Container CPU, memory, filesystem and network usage via the API proxy.
        - job_name: kubernetes-nodes-cadvisor
          kubernetes_sd_configs:
            - role: node
          scheme: https
          bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
          tls_config:
            ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
          relabel_configs:
            - action: labelmap
              regex: __meta_kubernetes_node_label_(.+)
            - action: replace
              target_label: __address__
              replacement: kubernetes.default.svc:443
            - action: replace
              source_labels: [__meta_kubernetes_node_name]
              target_label: __metrics_path__
              regex: (.+)
              replacement: /api/v1/nodes/$1/proxy/metrics/cadvisor

        # Scrape kubelet volume usage and capacity metrics.
        - job_name: kubelet
          kubernetes_sd_configs:
            - role: node
          scheme: https
          bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
          tls_config:
            ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
          relabel_configs:
            - action: labelmap
              regex: __meta_kubernetes_node_label_(.+)
            - action: replace
              target_label: __address__
              replacement: kubernetes.default.svc:443
            - action: replace
              source_labels: [__meta_kubernetes_node_name]
              target_label: __metrics_path__
              regex: (.+)
              replacement: /api/v1/nodes/$1/proxy/metrics
            - action: replace
              source_labels: [__meta_kubernetes_node_name]
              target_label: node
            - action: replace
              target_label: metrics_path
              replacement: /metrics

        # Kubernetes API Server metrics.
        - job_name: kubernetes-apiservers
          kubernetes_sd_configs:
            - role: endpointslice
          scheme: https
          bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
          tls_config:
            ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
          relabel_configs:
            - action: keep
              source_labels:
                - __meta_kubernetes_namespace
                - __meta_kubernetes_service_name
                - __meta_kubernetes_endpointslice_port_name
              separator: ';'
              regex: default;kubernetes;https
```

</details>

### 4.7. Prometheus Scrape Jobs

The packaged `prometheus.yml` points kube-state-metrics and node-exporter at a `prometheus` namespace that does not exist. The lab replaces it. Global interval: `1m` (timeout `10s`).

| Job | Target | What it collects |
|-----|--------|------------------|
| `prometheus` | `localhost:9090`, every `15s` | Prometheus itself. |
| `kube-state-metrics` | `prometheus-kube-state-metrics.tanzu-system-monitoring.svc.cluster.local:8080` | Deployments, pods, PVCs, nodes and other object state. |
| `node-exporter` | Each endpoint of `prometheus-node-exporter`, labelled with `node` | Node CPU, memory, disk and network. |
| `kubernetes-pods` | Pods annotated `prometheus.io/scrape: "true"` (node-exporter pods dropped) | Application metrics, including Istio Envoy. |
| `kubernetes-nodes-cadvisor` | `/api/v1/nodes/<node>/proxy/metrics/cadvisor` via the API server | Container CPU, memory, filesystem and network. |
| `kubelet` | `/api/v1/nodes/<node>/proxy/metrics` via the API server | Kubelet and volume usage and capacity. |
| `kubernetes-apiservers` | `default/kubernetes` endpoint, port `https` | API server requests, latency and errors. |

### 4.8. Grafana Values and Dashboards

Script `14` writes [`grafana-data-values.yaml`](./dev-cluster-01/deployment-files/grafana-data-values.yaml) and installs release `grafana` in namespace `grafana`.

| Setting | Value |
|---------|-------|
| Replicas / strategy | `1` / `Recreate` |
| Service | `ClusterIP`, port `80` → `3000` |
| Persistence | `10Gi`, `ReadWriteOnce`, `vsan-default-storage-policy` |
| Resources | Requests `100m` / `256Mi`, limits `500m` / `512Mi` |
| Data source | `VKS Prometheus` (uid `vks-prometheus`), `http://prometheus-server.tanzu-system-monitoring.svc.cluster.local:80`, default, `1m` interval |
| Sign-up / anonymous access | Off / off |
| Home dashboard | VKS Best |
| Dashboard import | Sidecar loads ConfigMaps labelled `grafana_dashboard=1` in `grafana` |

The ten dashboards. Two are embedded in the script. Eight are downloaded from grafana.com, then adapted with jq to the `vks-prometheus` data source, the VKS scrape labels and a `1m` interval.

| Dashboard | Source | JSON |
|-----------|--------|------|
| VKS Cluster Overview | Embedded | [`vks-overview-dashboard.json`](./dev-cluster-01/deployment-files/vks-overview-dashboard.json) |
| VKS Best (home) | Embedded | [`vks-best.json`](./dev-cluster-01/deployment-files/vks-best.json) |
| Node Exporter Full | [1860][ref-dash-1860] | [`node-exporter-full.json`](./dev-cluster-01/deployment-files/node-exporter-full.json) |
| Kubernetes Cluster Monitoring | [15479][ref-dash-15479] | [`kubernetes-cluster-monitoring.json`](./dev-cluster-01/deployment-files/kubernetes-cluster-monitoring.json) |
| Kubernetes Views Global | [15757][ref-dash-15757] | [`kubernetes-global.json`](./dev-cluster-01/deployment-files/kubernetes-global.json) |
| Kubernetes Views Nodes | [15759][ref-dash-15759] | [`kubernetes-nodes.json`](./dev-cluster-01/deployment-files/kubernetes-nodes.json) |
| Kubernetes Views Pods | [15760][ref-dash-15760] | [`kubernetes-pods.json`](./dev-cluster-01/deployment-files/kubernetes-pods.json) |
| Kubernetes Persistent Volumes | [17092][ref-dash-17092] | [`kubernetes-persistent-volumes.json`](./dev-cluster-01/deployment-files/kubernetes-persistent-volumes.json) |
| Istio Mesh | [7639][ref-dash-7639] | [`istio-mesh.json`](./dev-cluster-01/deployment-files/istio-mesh.json) |
| Kubernetes System API Server | [15761][ref-dash-15761] | [`kubernetes-api-server.json`](./dev-cluster-01/deployment-files/kubernetes-api-server.json) |

The `*-download.json` files beside them are the unmodified downloads.

<details>
<summary><code>grafana-data-values.yaml</code> — full file</summary>

```yaml
# Grafana for VMware VKS — Helm community chart, not a VKS Add-on.
# Verify the Prometheus Service name and the StorageClass before deploying.
# Deploy to the `grafana` namespace with release name `grafana`.

replicas: 1

# Release the single-writer volume before starting the replacement Pod.
deploymentStrategy:
  type: Recreate

service:
  type: ClusterIP
  port: 80
  targetPort: 3000

persistence:
  type: pvc
  enabled: true
  storageClassName: vsan-default-storage-policy
  accessModes:
    - ReadWriteOnce
  size: 10Gi

resources:
  requests:
    cpu: 100m
    memory: 256Mi
  limits:
    cpu: 500m
    memory: 512Mi

# The chart creates an administrator Secret automatically.
# Retrieve the password using `helm get notes grafana -n grafana`.
grafana.ini:
  dashboards:
    default_home_dashboard_path: /tmp/dashboards/vks-best.json
  users:
    allow_sign_up: false
  auth.anonymous:
    enabled: false

# Grafana queries the existing VKS-managed Prometheus server internally.
# Verify Service name: kubectl get svc -n tanzu-system-monitoring
datasources:
  datasources.yaml:
    apiVersion: 1
    datasources:
      - name: VKS Prometheus
        uid: vks-prometheus
        type: prometheus
        access: proxy
        url: http://prometheus-server.tanzu-system-monitoring.svc.cluster.local:80
        isDefault: true
        jsonData:
          timeInterval: 1m
        editable: true

# Import dashboards automatically from labeled ConfigMaps in grafana.
sidecar:
  dashboards:
    enabled: true
    label: grafana_dashboard
    labelValue: "1"
    searchNamespace: grafana
```

</details>

### 4.9. DNS Records and Certificates

Create one A record per host name, pointing at its Gateway IP:

| Host name | A record |
|-----------|----------|
| `dev-prometheus.platformlab.vcf` | `192.168.208.112` |
| `dev-grafana.platformlab.vcf` | `192.168.208.113` |
| `qa-prometheus.platformlab.vcf` | `192.168.208.114` |
| `qa-grafana.platformlab.vcf` | `192.168.208.115` |

The certificate utilities write to `utilities/certificates/`. Each server certificate is 4096-bit, valid 3650 days and signed by the lab CA.

| Script | Creates |
|--------|---------|
| [`01-create-custom-ca-cert.sh`](./utilities/01-create-custom-ca-cert.sh) | The lab CA for `platformlab.vcf`. Run once. |
| [`02-create-wildcard.platformlab.vcf.sh`](./utilities/02-create-wildcard.platformlab.vcf.sh) | `*.platformlab.vcf`, used by the shared Istio Gateway (script `11`). |
| [`03-create-dev-prometheus.platformlab.vcf.sh`](./utilities/03-create-dev-prometheus.platformlab.vcf.sh) | `dev-prometheus.platformlab.vcf` |
| [`04-create-qa-prometheus.platformlab.vcf.sh`](./utilities/04-create-qa-prometheus.platformlab.vcf.sh) | `qa-prometheus.platformlab.vcf` |
| [`05-create-dev-grafana.platformlab.vcf.sh`](./utilities/05-create-dev-grafana.platformlab.vcf.sh) | `dev-grafana.platformlab.vcf` |
| [`06-create-qa-grafana.platformlab.vcf.sh`](./utilities/06-create-qa-grafana.platformlab.vcf.sh) | `qa-grafana.platformlab.vcf` |

Copy each host's certificate chain (`<FQDN>.cer.plusCA`) and private key into the `certificates/` folder beside the cluster scripts. Scripts `11`, `13` and `15` load them into TLS Secrets.

---

## 5. Install Prometheus with the VCF CLI

These steps install Prometheus on `dev-cluster-01`. cert-manager and Istio must already be `Ready`. For QA, use `qa-namespace` and `qa-cluster-02`.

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

**Check:** The prerequisites are installed and `Ready`:

```text
  ADDONNAME        NAMESPACE      ADDONRELEASENAME                                                     PAUSED  READY  DELETE/UPGRADE
  cert-manager     dev-namespace  cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1             false   True   Allowed
  contour          dev-namespace  contour.kubernetes.vmware.com.1.33.4-vmware.1-vks.1                  false   True   Allowed
  headlamp         dev-namespace  headlamp.kubernetes.vmware.com.0.42.0-vmware.1-vks.1                 false   True   Allowed
  helm-controller  dev-namespace  helm-controller.kubernetes.vmware.com.1.5.4-v4.01.04-vmware.1-vks.1  false   True   NotAllowed
  istio            dev-namespace  istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1                    false   True   Allowed
```

### 5.2. Discover the Prometheus Releases

```bash
# List every add-on in the configured repositories
vcf addon available list

# List the Prometheus releases
vcf addon available list prometheus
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
  NAMESPACE                 ADDONNAME   VERSION               ADDON-RELEASE-NAME                                     PACKAGE
  vmware-system-vks-public  prometheus  3.5.3+vmware.1-vks.1  prometheus.kubernetes.vmware.com.3.5.3-vmware.1-vks.1  prometheus.kubernetes.vmware.com/3.5.3+vmware.1-vks.1
```

**Check:** Release `prometheus.kubernetes.vmware.com.3.5.3-vmware.1-vks.1` is listed.

### 5.3. Write the Package Values

```bash
# Export the defaults of the exact release you will install
vcf addon available-releases get prometheus.kubernetes.vmware.com.3.5.3-vmware.1-vks.1 \
  --values-config-file-output prometheus-default-data-values.yaml
```

Then write `prometheus-data-values.yaml`. Use the full file in [section 4.6](#46-prometheus-values), or copy [`deployment-files/prometheus-data-values.yaml`](./dev-cluster-01/deployment-files/prometheus-data-values.yaml).

### 5.4. Install Prometheus

```bash
# Install the add-on with the lab values
vcf addon install create prometheus --cluster-name ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE} \
  --addon-release-name prometheus.kubernetes.vmware.com.3.5.3-vmware.1-vks.1 \
  --values-config-file prometheus-data-values.yaml

# Wait for the ClusterAddon to be Ready
kubectl wait clusteraddon/${CLUSTER_NAME}-prometheus -n ${CLUSTER_NAMESPACE} \
  --for=condition=Ready --timeout=10m

# Show the add-on and its details
vcf addon install list --cluster-name ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE}
vcf addon install get prometheus --cluster-name ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE}
```

**Check:** `prometheus` shows `READY True`. To change values later, use `vcf addon install update prometheus` with the same values file and no `--addon-release-name`.

### 5.5. Verify in the Workload Cluster

```bash
# Select the workload cluster
vcf context use ${CLUSTER_NAME}:${CLUSTER_NAME}

# Prometheus, kube-state-metrics and node-exporter
kubectl get all -n tanzu-system-monitoring

# The 30Gi metrics volume
kubectl get pvc -n tanzu-system-monitoring

# Gateway API CRDs and the Istio GatewayClass (needed in section 7)
kubectl get crd gateways.gateway.networking.k8s.io
kubectl get gatewayclass
```

```text
NAME                                 CREATED AT
gateways.gateway.networking.k8s.io   2026-11-15T22:24:16Z

NAME           CONTROLLER                    ACCEPTED   AGE
istio          istio.io/gateway-controller   True       12m
istio-remote   istio.io/unmanaged-gateway    True       12m
```

**Check:** All pods are `Running`, one node-exporter pod per node, the PVC is `Bound`, and GatewayClass `istio` is `ACCEPTED True`. Next: [Publish Prometheus and Grafana](#7-publish-prometheus-and-grafana).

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
| 5 | [`12-install-prometheus-addon-vcf-cli.sh`](./dev-cluster-01/12-install-prometheus-addon-vcf-cli.sh) | Supervisor, then workload | Exports the release defaults, writes the values (section 4.6), installs or updates Prometheus, waits for `Ready`, then lists the monitoring resources and PVC. |
| 6 | [`13-create-prometheus-gateway.sh`](./dev-cluster-01/13-create-prometheus-gateway.sh) | Workload | Creates TLS Secret `prometheus-tls`, Gateway `prometheus-gateway` and two HTTPRoutes (HTTPS backend, HTTP→HTTPS redirect). Prints the Gateway IP, DNS record and a test command. |
| 7 | [`14-install-grafana-using-helm.sh`](./dev-cluster-01/14-install-grafana-using-helm.sh) | Workload | Writes the Grafana values and two dashboards, downloads and adapts eight more, installs Grafana with Helm, loads the ten dashboard ConfigMaps and prints the admin password. |
| 8 | [`15-create-grafana-gateway.sh`](./dev-cluster-01/15-create-grafana-gateway.sh) | Workload | Checks the `grafana` Service, then creates `grafana-tls`, `grafana-gateway` and its two HTTPRoutes. Prints the Gateway IP, DNS record and a test command. |

```bash
# Run each script in turn
bash ./01-create-supervisor-context.sh
bash ./02-create-vks-cluster-context.sh
bash ./10-install-cert-manager-addon-vcf-cli.sh
bash ./11-install-istio-addon-vcf-cli.sh
bash ./12-install-prometheus-addon-vcf-cli.sh
bash ./13-create-prometheus-gateway.sh
bash ./14-install-grafana-using-helm.sh
bash ./15-create-grafana-gateway.sh
```

Skip `10` and `11` if cert-manager and Istio are already installed from the [Istio project](../50-install-vks-addon-istio/Readme.md).

| Behavior | Scripts |
|----------|---------|
| Stop on the first error (`set -e`) | `01`, `02`, `13`, `14`, `15` |
| Keep going after a failed command; read the output | `10`, `11`, `12` |
| Safe to rerun (create or update) | `10`, `12`, `13`, `14`, `15` |
| Create only; fails if Istio is already installed | `11` |
| Stops if the installed Prometheus release differs from `PROMETHEUS_RELEASE` | `12` |

> **Note:** Script `14` prints the generated Grafana admin password to the terminal. Clear your terminal history if others can read it.

---

## 7. Publish Prometheus and Grafana

Both UIs use the same pattern. A dedicated Gateway in `istio-gateway` terminates TLS on port 443 for one host name, and redirects port 80 to HTTPS. Its listeners accept routes only from the backend's namespace.

```mermaid
sequenceDiagram
    participant C as Client
    participant G as prometheus-gateway<br/>(Envoy, 192.168.208.112)
    participant R as HTTPRoutes<br/>tanzu-system-monitoring
    participant P as prometheus-server:80
    C->>G: HTTP :80 dev-prometheus.platformlab.vcf
    G-->>C: 301 → https://dev-prometheus.platformlab.vcf
    C->>G: HTTPS :443 (SNI, TLS prometheus-tls)
    G->>R: match host, prometheus-https
    R->>P: forward
    P-->>C: Prometheus UI
```

### 7.1. Prometheus Gateway

Script `13` writes [`13-create-prometheus-gateway.yaml`](./dev-cluster-01/deployment-files/13-create-prometheus-gateway.yaml) and [`13-prometheus-httproutes.yaml`](./dev-cluster-01/deployment-files/13-prometheus-httproutes.yaml), then applies them.

| Resource | Namespace | Settings |
|----------|-----------|----------|
| Secret `prometheus-tls` | `istio-gateway` | `dev-prometheus.platformlab.vcf` chain and key |
| Gateway `prometheus-gateway` | `istio-gateway` | Class `istio`, address `192.168.208.112`, listeners `http` 80 and `https` 443 (Terminate) |
| HTTPRoute `prometheus-https` | `tanzu-system-monitoring` | `https` listener → `prometheus-server:80` |
| HTTPRoute `prometheus-http-redirect` | `tanzu-system-monitoring` | `http` listener → `301` to `https:443` |

```bash
bash ./13-create-prometheus-gateway.sh
```

DEV output:

```text
Gateway IP Address : 192.168.208.112
DNS A Record       : dev-prometheus.platformlab.vcf -> 192.168.208.112

curl -fkv --max-time 15 --resolve dev-prometheus.platformlab.vcf:443:192.168.208.112 https://dev-prometheus.platformlab.vcf/

# Prometheus HTTPS endpoint: https://dev-prometheus.platformlab.vcf/
# Prometheus Targets https://dev-prometheus.platformlab.vcf/targets
```

QA output:

```text
Gateway IP Address : 192.168.208.114
DNS A Record       : qa-prometheus.platformlab.vcf -> 192.168.208.114

curl -fkv --max-time 15 --resolve qa-prometheus.platformlab.vcf:443:192.168.208.114 https://qa-prometheus.platformlab.vcf/
```

**Check:** The Gateway is `Programmed`, and both HTTPRoutes are `Accepted` with `ResolvedRefs` (the script waits for all three).

### 7.2. Grafana with Helm

```bash
bash ./14-install-grafana-using-helm.sh
```

The script runs these steps:

1. Write [`grafana-data-values.yaml`](./dev-cluster-01/deployment-files/grafana-data-values.yaml) and the two embedded dashboards.
2. Download the eight grafana.com dashboards and adapt them with jq (section 4.8).
3. Add Helm repository `grafana-community` (`https://grafana-community.github.io/helm-charts`) and update it.
4. Create namespace `grafana`, then run `helm upgrade --install grafana grafana-community/grafana --wait`.
5. Create and label one ConfigMap per dashboard (`grafana_dashboard=1`). The sidecar imports them.
6. Print user `admin` and the generated password.

To read the password again later:

```bash
# Decode the Grafana admin password
kubectl --context dev-cluster-01:dev-cluster-01 get secret grafana -n grafana \
  -o jsonpath='{.data.admin-password}' | base64 --decode
```

**Check:** `helm list -n grafana` shows `grafana` as `deployed`, the pod is `Running`, the PVC is `Bound`, and `kubectl get configmap -n grafana -l grafana_dashboard=1` lists ten ConfigMaps.

### 7.3. Grafana Gateway

Script `15` does the same as `13` for Grafana: `grafana-tls`, `grafana-gateway` and HTTPRoutes `grafana-https` and `grafana-http-redirect` in namespace `grafana`, backend `grafana:80`. It writes [`15-create-grafana-gateway.yaml`](./dev-cluster-01/deployment-files/15-create-grafana-gateway.yaml) and [`15-grafana-httproutes.yaml`](./dev-cluster-01/deployment-files/15-grafana-httproutes.yaml).

```bash
bash ./15-create-grafana-gateway.sh
```

DEV output:

```text
Gateway IP Address : 192.168.208.113
DNS A Record       : dev-grafana.platformlab.vcf -> 192.168.208.113

curl -fkv --max-time 15 --resolve dev-grafana.platformlab.vcf:443:192.168.208.113 https://dev-grafana.platformlab.vcf/

# Grafana HTTPS endpoint: https://dev-grafana.platformlab.vcf/
# Grafana login https://dev-grafana.platformlab.vcf/login
# Username admin
```

QA output:

```text
Gateway IP Address : 192.168.208.115
DNS A Record       : qa-grafana.platformlab.vcf -> 192.168.208.115

curl -fkv --max-time 15 --resolve qa-grafana.platformlab.vcf:443:192.168.208.115 https://qa-grafana.platformlab.vcf/

# Grafana HTTPS endpoint: https://qa-grafana.platformlab.vcf/
# Grafana login https://qa-grafana.platformlab.vcf/login
# Username admin
```

**Check:** The Gateway is `Programmed` and both routes are `Accepted`. Create the DNS records from section 4.9.

---

## 8. Verify the Deployment

### 8.1. Installation Checks

```bash
# On the Supervisor: add-on state
vcf context use supervisor:dev-namespace
vcf addon install list --cluster-name dev-cluster-01 -n dev-namespace

# In the workload cluster: monitoring, Grafana and Gateways
kubectl config use-context dev-cluster-01:dev-cluster-01
kubectl get pods,svc,pvc -n tanzu-system-monitoring
kubectl get pods,svc,pvc -n grafana
kubectl get gateways.gateway.networking.k8s.io -n istio-gateway
kubectl get httproute -n tanzu-system-monitoring
kubectl get httproute -n grafana
```

| Check | Expected |
|-------|----------|
| Add-ons | `cert-manager`, `istio` and `prometheus` `READY True` |
| Monitoring pods | Prometheus server and kube-state-metrics `Running`; one node-exporter per node |
| PVCs | Prometheus `30Gi` and Grafana `10Gi`, both `Bound` |
| Gateways | `prometheus-gateway` and `grafana-gateway` `PROGRAMMED True`, with the requested IPs |
| HTTPRoutes | Two per namespace, attached to their Gateway |

### 8.2. HTTPS and UI Checks

```bash
# Test Prometheus through the Gateway IP, before DNS exists (-k skips CA validation)
curl -fkv --max-time 15 --resolve dev-prometheus.platformlab.vcf:443:192.168.208.112 https://dev-prometheus.platformlab.vcf/

# Test the HTTP-to-HTTPS redirect (expect 301)
curl -sI --resolve dev-prometheus.platformlab.vcf:80:192.168.208.112 http://dev-prometheus.platformlab.vcf/

# Test Grafana
curl -fkv --max-time 15 --resolve dev-grafana.platformlab.vcf:443:192.168.208.113 https://dev-grafana.platformlab.vcf/
```

| URL | Check |
|-----|-------|
| `https://dev-prometheus.platformlab.vcf/targets` | Every job from section 4.7 is **UP**. |
| `https://dev-grafana.platformlab.vcf/login` | Log in as `admin`. VKS Best opens as the home dashboard. |
| **Grafana → Dashboards** | Ten dashboards, all with data (section 11). |
| **Grafana → Connections → Data sources** | `VKS Prometheus` is the default and **Save & test** succeeds. |

Next step: point the [Headlamp](../52-install-vks-addon-headlamp/) Prometheus plugin at the internal `prometheus-server` Service.

---

## 9. Remove Prometheus and Grafana

> **Note:** Removing Grafana deletes its namespace and PVC. Removing the Prometheus add-on deletes the stored metrics.

Run the remove scripts in this order, from `dev-cluster-01/` (or `qa-cluster-02/`). Stop after `23` to keep cert-manager and Istio for other projects.

| Order | Script | What it does |
|-------|--------|--------------|
| 1 | [`20-delete-grafana-gateway.sh`](./dev-cluster-01/20-delete-grafana-gateway.sh) | Deletes the Grafana HTTPRoutes, `grafana-gateway` and `grafana-tls`. |
| 2 | [`21-delete-grafana-using-helm.sh`](./dev-cluster-01/21-delete-grafana-using-helm.sh) | Uninstalls the `grafana` release, deletes namespace `grafana` (dashboards and PVC), removes the files script `14` wrote and the `grafana-community` Helm repository. |
| 3 | [`22-delete-prometheus-gateway.sh`](./dev-cluster-01/22-delete-prometheus-gateway.sh) | Deletes the Prometheus HTTPRoutes, `prometheus-gateway` and `prometheus-tls`. |
| 4 | [`23-delete-prometheus-addon-vcf-cli.sh`](./dev-cluster-01/23-delete-prometheus-addon-vcf-cli.sh) | Deletes the Prometheus add-on, waits for its `ClusterAddon` to go and deletes any retained `AddonConfig`. |
| 5 | [`24-delete-istio-addon-vcf-cli.sh`](./dev-cluster-01/24-delete-istio-addon-vcf-cli.sh) | Deletes the Istio add-on and its `AddonConfig`, then the shared Gateway, the `istio` and `istio-remote` GatewayClasses and namespace `istio-gateway`. |
| 6 | [`25-delete-cert-manager-addon-vcf-cli.sh`](./dev-cluster-01/25-delete-cert-manager-addon-vcf-cli.sh) | Deletes the cert-manager add-on and any retained `AddonConfig`. |

Then remove the DNS records from section 4.9.

---

## 10. Troubleshooting

| Symptom | Check or action |
|---------|-----------------|
| Script or file not found | Run scripts from `dev-cluster-01/` or `qa-cluster-02/`. |
| Authentication fails | Run `vcf context refresh supervisor` (or the cluster name) to see the error. Rerun `01` or `02`. |
| `ClusterAddon` never `Ready` | On the Supervisor: `kubectl describe clusteraddon dev-cluster-01-prometheus -n dev-namespace`. Check the values file against the exported defaults. |
| Script `12` stops: `Expected Prometheus release …` | The installed release differs from `PROMETHEUS_RELEASE`. Set the variable to the installed release, or remove and reinstall. |
| Prometheus PVC `Pending` | Check that StorageClass `vsan-default-storage-policy` exists in the workload cluster: `kubectl get storageclass`. |
| Targets `DOWN` for kube-state-metrics or node-exporter | The values still use the packaged `prometheus.yml`. Rerun `12`; it replaces the config (section 4.7). |
| Gateway not `Programmed` or no address | Check that the Istio add-on is `Ready`, GatewayClass `istio` is accepted, and the requested `ENVOY_LB_IP` is free and valid for your Supervisor networking. |
| HTTPRoute not `Accepted` | The listener accepts routes only from the backend namespace. Check the route namespace and `parentRefs`. |
| TLS error or wrong certificate | Check that `certificates/<FQDN>.cer.plusCA` and its key match `APP_FQDN`, then rerun `13` or `15`. Import the lab CA into the client. |
| Script `14` fails on a dashboard | grafana.com or the Helm repository is not reachable. Check outbound HTTPS and rerun; the script is safe to rerun. |
| Grafana panels show **No data** | Check the targets page first. Some panels need metrics from a specific job (cAdvisor, kubelet, Istio Envoy). |
| Grafana pod stuck after an upgrade | The volume is single-writer. The `Recreate` strategy stops the old pod first; wait or delete the old pod. |

---

## 11. Screenshots

Grafana dashboards on a running cluster, after scripts `12` to `15`.

| Dashboard | Screenshot |
|-----------|------------|
| **Dashboard list** | [![Grafana dashboards](./screen-captures/01-Grafana-Dashboards.png)](./screen-captures/01-Grafana-Dashboards.png) |
| **VKS Cluster Overview** | [![VKS Cluster Overview](./screen-captures/02-VKS-Cluster-Overview.png)](./screen-captures/02-VKS-Cluster-Overview.png) |
| **VKS Best** | [![VKS Best](./screen-captures/03-VKS-BEST.png)](./screen-captures/03-VKS-BEST.png) [![VKS Best, continued](./screen-captures/04-VKS-BEST-02.png)](./screen-captures/04-VKS-BEST-02.png) |
| **Node Exporter Full** | [![Node Exporter Full](./screen-captures/05-Node-Exporter-Full.png)](./screen-captures/05-Node-Exporter-Full.png) [![Node Exporter Full, continued](./screen-captures/06-Node-Exporter-Full-02.png)](./screen-captures/06-Node-Exporter-Full-02.png) |
| **Kubernetes Persistent Volumes** | [![Kubernetes Persistent Volumes](./screen-captures/07-Kubernetes-Persistent-Volumes.png)](./screen-captures/07-Kubernetes-Persistent-Volumes.png) |
| **Kubernetes Cluster Monitoring** | [![Kubernetes Cluster Monitoring](./screen-captures/08-Kubernetes-cluster-monitoring.png)](./screen-captures/08-Kubernetes-cluster-monitoring.png) |
| **Kubernetes Views Pods** | [![Kubernetes Views Pods](./screen-captures/09-Kubernetes-Views-Pods.png)](./screen-captures/09-Kubernetes-Views-Pods.png) |
| **Kubernetes Views Nodes** | [![Kubernetes Views Nodes](./screen-captures/10-Kubernetes-Views-Nodes.png)](./screen-captures/10-Kubernetes-Views-Nodes.png) |
| **Kubernetes Views Global** | [![Kubernetes Views Global](./screen-captures/11-Kubernetes-Views-Global.png)](./screen-captures/11-Kubernetes-Views-Global.png) |
| **Kubernetes System API Server** | [![Kubernetes System API Server](./screen-captures/12-Kubernetes-System-API-Server.png)](./screen-captures/12-Kubernetes-System-API-Server.png) |

---

## 12. References

- [VKS Add-ons Release Notes (VCF 9.1)][ref-release]
- [Install the Prometheus Add-on Using VCF CLI][ref-prom-vcf-cli]
- [Install the Prometheus Add-on Using kubectl][ref-prom-kubectl]
- [VCF CLI Context Command Reference][ref-vcf-context]
- [Prometheus: Configuration][ref-prom-config]
- [Grafana Community Helm Charts][ref-grafana-helm]
- [Grafana: Provisioning][ref-grafana-provisioning]
- [Istio 1.30: Kubernetes Gateway API][ref-istio-gateway-api]
- [Kubernetes Gateway API][ref-gateway-api]
- [Gateway API: TLS Configuration][ref-gateway-tls]
- [Gateway API: HTTP Redirects and Rewrites][ref-gateway-redirect]
- Grafana dashboards: [1860][ref-dash-1860] · [15479][ref-dash-15479] · [15757][ref-dash-15757] · [15759][ref-dash-15759] · [15760][ref-dash-15760] · [15761][ref-dash-15761] · [17092][ref-dash-17092] · [7639][ref-dash-7639]

[ref-release]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-1/release-notes/vks-addons-release-notes.html
[ref-prom-vcf-cli]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/installing-addons-on-vks-clusters/installing-standard-packages-on-tkg-service-clusters-installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x-install-prometheus-install-prometheus-addon-using-vcf-cli.html
[ref-prom-kubectl]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/installing-addons-on-vks-clusters/installing-standard-packages-on-tkg-service-clusters-installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x-install-prometheus-install-prometheus-addon-using-kubectl.html
[ref-vcf-context]: <https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/consumer-interfaces-in-vcf/installing-and-using-vcf-cli-v9/command-reference2/system-commands(1)/context2.html>
[ref-prom-config]: https://prometheus.io/docs/prometheus/latest/configuration/configuration/
[ref-grafana-helm]: https://grafana-community.github.io/helm-charts
[ref-grafana-provisioning]: https://grafana.com/docs/grafana/latest/administration/provisioning/
[ref-istio-gateway-api]: https://istio.io/v1.30/docs/tasks/traffic-management/ingress/gateway-api/
[ref-gateway-api]: https://gateway-api.sigs.k8s.io/
[ref-gateway-tls]: https://gateway-api.sigs.k8s.io/guides/user-guides/tls/
[ref-gateway-redirect]: https://gateway-api.sigs.k8s.io/guides/user-guides/http-redirect-rewrite/
[ref-dash-1860]: https://grafana.com/grafana/dashboards/1860
[ref-dash-15479]: https://grafana.com/grafana/dashboards/15479
[ref-dash-15757]: https://grafana.com/grafana/dashboards/15757
[ref-dash-15759]: https://grafana.com/grafana/dashboards/15759
[ref-dash-15760]: https://grafana.com/grafana/dashboards/15760
[ref-dash-15761]: https://grafana.com/grafana/dashboards/15761
[ref-dash-17092]: https://grafana.com/grafana/dashboards/17092
[ref-dash-7639]: https://grafana.com/grafana/dashboards/7639
