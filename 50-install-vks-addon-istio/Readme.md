<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-12-03"
description: Install the Istio add-on on VKS clusters in VCF 9.1.1 with the VCF CLI or kubectl, then publish Assembly WebApp and Mongo Express over HTTPS through Kubernetes Gateway API, using one shared Gateway or one dedicated Gateway per application.
keywords: VCF 9.1.1, VKS, VKS Add-ons, Istio, istiod, Envoy, Gateway API, GatewayClass, Gateway, HTTPRoute, TLS, cert-manager, NSX VPC
lang: en
-->

# Install the Istio Add-on on VKS

This guide shows how to install the **Istio** add-on on a VKS cluster in VMware Cloud Foundation (VCF) 9.1.1 and use it as a **Kubernetes Gateway API** controller. You then publish **Assembly WebApp** and **Mongo Express** over HTTPS through either **one shared Gateway** or **one dedicated Gateway per application**.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Istio gives the VKS clusters from [Create VKS Clusters](../44-create-vks-cluster/Readme.md) a managed HTTP and HTTPS entry point, as an alternative to [Contour](../49-install-vks-addon-contour/Readme.md).

For the design background (Gateway provisioning, request flow, shared versus dedicated Gateways, TLS placement and observed results), see the **[detailed guide](./Readme-Detailed.md)**.

| Readme |
|--------|
| [Short guide](./Readme.md) · [Detailed guide](./Readme-Detailed.md) |

## Project Overview

**Deployment objective:** Install the Istio add-on on `dev-cluster-01` and `qa-cluster-02`, and on each create a shared HTTP/HTTPS Gateway that Istio backs with its own Envoy proxy and NSX VPC LoadBalancer IP. Then publish two applications over HTTPS, with HTTP redirected to HTTPS, through the shared Gateway or through one dedicated Gateway each. Each VKS cluster gets a supported, Gateway API–based ingress point that can grow from one shared entry point to one per application.

**Project scope:** Three ways to reach the same configuration (VCF CLI commands run by hand, Bash scripts that use the VCF CLI, or Bash scripts that apply `AddonInstall` and `AddonConfig` with kubectl), backed by step-by-step procedures, package values, Gateway and HTTPRoute manifests, certificate utilities, validation checks, as-built reports and screenshots.

| What | Where |
|------|-------|
| **Manual steps** – step-by-step VCF CLI installation with captured output | This guide + [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) |
| **Add-on scripts** – create the contexts, then install and remove Istio (and, optionally, cert-manager) with the VCF CLI or kubectl | [`dev-cluster-01/`](./dev-cluster-01/) · [`qa-cluster-02/`](./qa-cluster-02/) |
| **Application scripts** – deploy and remove the applications on the shared Gateway or on a dedicated Gateway | DEV: [`deploy-assembly-webapp/`](./dev-cluster-01/deploy-assembly-webapp/) · [`deploy-mongo-express/`](./dev-cluster-01/deploy-mongo-express/)<br>QA: [`deploy-assembly-webapp/`](./qa-cluster-02/deploy-assembly-webapp/) · [`deploy-mongo-express/`](./qa-cluster-02/deploy-mongo-express/) |
| **Certificate utilities** – create the lab CA, the wildcard certificate and the application certificates | [`utilities/`](./utilities/) |
| **Reporting scripts** – as-built reports of each application namespace, its Gateways, listeners, certificates and routes | [`91-document-application-namespace.sh`](./dev-cluster-01/deploy-assembly-webapp/91-document-application-namespace.sh) (Assembly) · [`91-document-application-namespace.sh`](./dev-cluster-01/deploy-mongo-express/91-document-application-namespace.sh) (Mongo Express); same names in `qa-cluster-02/` |
| **Screenshots and reports** – application screenshots and saved namespace reports | [Screenshots and As-Built Reports](#11-screenshots-and-as-built-reports) |

DEV is the worked example in this guide. QA uses the same steps and file names from `qa-cluster-02/`, with its own namespace, cluster, IPs and host names (section 1). This guide covers installation and operation; the [detailed guide](./Readme-Detailed.md) explains the design.

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Prerequisites](#2-prerequisites)
3. [Istio Installation Workflow](#3-istio-installation-workflow)
4. [Add-ons and Configuration](#4-add-ons-and-configuration)
5. [Install Istio with the VCF CLI](#5-install-istio-with-the-vcf-cli)
6. [Install Istio with Scripts](#6-install-istio-with-scripts)
7. [Deploy the Applications](#7-deploy-the-applications)
8. [Verify the Deployment](#8-verify-the-deployment)
9. [Remove Istio](#9-remove-istio)
10. [Troubleshooting](#10-troubleshooting)
11. [Screenshots and As-Built Reports](#11-screenshots-and-as-built-reports)
12. [References](#12-references)

---

## 1. Reference Environment

Everything in this guide was built and tested with these versions:

| Component | Version |
|-----------|---------|
| VMware Cloud Foundation | 9.1.1.0-545627-2026-09 |
| Supervisor Release | v1.34.9+vmware.1-vsc9.1.1.0-25712839 |
| vSphere Kubernetes Service | 3.7.0-embedded+v1.36 |
| VKS Release | v1.35.6---vmware.2-vkr.3 |
| VKS Add-ons Release | 3.7.0+20260618 |
| Istio add-on | 1.30.0+vmware.1-vks.1 |
| cert-manager add-on (optional) | 1.20.2+vmware.1-vks.1 |
| Supervisor endpoint | `192.168.208.4` (set in the context scripts) |

| Target | Supervisor namespace | VKS cluster | Supervisor context | Workload context |
|--------|----------------------|-------------|--------------------|------------------|
| DEV | `dev-namespace` | `dev-cluster-01` | `supervisor:dev-namespace` | `dev-cluster-01:dev-cluster-01` |
| QA | `qa-namespace` | `qa-cluster-02` | `supervisor:qa-namespace` | `qa-cluster-02:qa-cluster-02` |

| Setting | DEV | QA |
|---------|-----|----|
| Application namespaces | `dev-assembly-istio`, `dev-mongodb-istio` | `qa-assembly-istio`, `qa-mongodb-istio` |
| Assembly WebApp host name | `dev-assembly-istio.platformlab.vcf` | `qa-assembly-istio.platformlab.vcf` |
| Mongo Express host name | `dev-mongo-express-istio.platformlab.vcf` | `qa-mongo-express-istio.platformlab.vcf` |
| Gateway namespace and names | `istio-gateway`: `istio-gateway`, `istio-assembly-gateway`, `istio-mongo-express-gateway` | Same |
| Requested IPs (commented out in the scripts) | `10.55.16.104` / `.105` / `.106` | `10.55.16.107` / `.108` / `.109` |

The lab was run twice on DEV. Each Gateway gets its own Envoy LoadBalancer IP. The IP depends on the Supervisor networking and on `ENVOY_LB_IP` (section 4.3):

| Run | Supervisor networking | `ENVOY_LB_IP` | Shared Gateway | Assembly Gateway | Mongo Express Gateway |
|-----|-----------------------|---------------|----------------|------------------|-----------------------|
| 2026-11-18 | Centralized NSX VPC | Requested IPs | `10.55.16.104` | `10.55.16.105` | `10.55.16.106` |
| 2026-12-02 | Distributed NSX VPC | Empty (provider-assigned) | `192.168.208.14` | `192.168.208.15` | `192.168.208.15` |

On 2026-12-02 the two dedicated Gateways were tested one after the other, so both received `192.168.208.15`. QA results are not captured yet (section 11).

Add-on resources (`AddonInstall`, `AddonConfig`, `ClusterAddon`) live on the **Supervisor**. `istiod`, the Gateways, their Envoy proxies, TLS Secrets, HTTPRoutes and the applications live in the **VKS workload cluster**.

### 1.1. Add-on Compatibility in VKS Add-ons v3.8.0+20261021

Newer Istio releases are available in VKS Add-ons v3.8.0+20261021. This lab still uses the 1.30.0 release above.

| Package | Support tier | Package version | v1.37 | v1.36 | v1.35 | v1.34 | v1.33 |
|---------|--------------|-----------------|-------|-------|-------|-------|-------|
| Istio | Product | `1.31.0+vmware.1-vks.1` | Yes | Yes | Yes | Yes | |
| Istio | Product | `1.30.4+vmware.1-vks.1` | | Yes | Yes | Yes | Yes |
| Istio | Product | `1.28.10+vmware.1-vks.1` | | | Yes | Yes | Yes |

> **Note:** These are lab values. Run `vcf addon available list istio` on your own Supervisor, and check the [VKS Add-ons release notes][ref-release] before you pick a release.

---

## 2. Prerequisites

| Requirement | Details |
|-------------|---------|
| VKS clusters | `dev-cluster-01` and `qa-cluster-02` running. See [Create VKS Clusters](../44-create-vks-cluster/Readme.md). |
| CLI tools | VCF CLI 9.1.1 and a compatible kubectl. See [Install VCF CLI and kubectl](../41-install-vcf-cli-kubectl/Readme.md). |
| Contexts | A `supervisor` context and a workload context per cluster. See [Create the VKS Context](../42-create-vks-context/Readme.md). |
| Shell tools | Bash, jq and curl. The kubectl installer also uses sed. Certificate utilities need OpenSSL 3.3 or later. |
| Permissions | Manage add-ons in the Supervisor namespace. In the workload cluster: manage namespaces, Secrets, Deployments, Services, Gateways and HTTPRoutes, and read GatewayClasses and CRDs. |
| Gateway API | GatewayClass, Gateway and HTTPRoute CRDs in the workload cluster (checked in section 5.5). |
| Load balancer | NSX VPC load balancing with one free IP per Gateway: one for the shared Gateway, plus one per dedicated Gateway (section 4.3). |
| DNS | Records for the application host names (section 4.5). |
| Certificates | The lab CA, wildcard and application certificates (section 4.6). Clients must trust the lab CA. |
| Storage | StorageClass `vsan-default-storage-policy` for the 5Gi MongoDB volume. |

> **Note:** The Gateway and application namespaces use privileged Pod Security labels, and MongoDB uses sample credentials. Change both before you reuse the manifests outside a lab.

---

## 3. Istio Installation Workflow

You install the add-on from the **Supervisor**. VKS deploys `istiod` and Istio CNI into the workload cluster. You then create Gateways **in the workload cluster**, and Istio creates an Envoy Deployment and a LoadBalancer Service for each one.

```mermaid
flowchart TB
    PREP["Prepare certificates, DNS and package values<br/>(4)"]
    subgraph SUPERVISOR["Supervisor context · supervisor:dev-namespace"]
        DISCOVER["Discover Istio releases<br/>(5.2)"]
        VALUES["Write Gateway API package values<br/>(5.3)"]
        INSTALL["Install Istio<br/>Wait for ClusterAddon Ready (5.4)"]
        DISCOVER --> VALUES --> INSTALL
    end
    subgraph WORKLOAD["Workload context · dev-cluster-01:dev-cluster-01"]
        CHECK["Check CRDs, GatewayClass and istiod<br/>(5.5, 5.6)"]
        GW["Import wildcard TLS Secret<br/>Create shared Gateway (5.7)"]
        MODE{"Gateway option<br/>(7)"}
        SHARED["Attach routes to<br/>the shared Gateway"]
        DEDICATED["Create one Gateway<br/>per application"]
        VERIFY["Verify routes, DNS, TLS and redirects<br/>(8)"]
        CHECK --> GW --> MODE
        MODE -->|"Shared"| SHARED --> VERIFY
        MODE -->|"Dedicated"| DEDICATED --> VERIFY
    end
    PREP --> DISCOVER
    INSTALL --> CHECK
    classDef supervisor fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef prep fill:#fff2d5,stroke:#a47519,color:#513600;
    class DISCOVER,VALUES,INSTALL supervisor;
    class CHECK,GW,SHARED,DEDICATED,VERIFY workload;
    class PREP,MODE prep;
```

Choose how the applications reach their Gateway. Both options use **one Istio installation and one GatewayClass `istio`** per cluster.

| Option | Gateways | LoadBalancer IPs | TLS certificate | Application script |
|--------|----------|------------------|-----------------|--------------------|
| **Shared Gateway** | `istio-gateway` for both applications | One | Wildcard `*.platformlab.vcf` | `03-deploy-*-shared-gateway.sh` |
| **Dedicated Gateways** | `istio-assembly-gateway` and `istio-mongo-express-gateway` | One per application | One certificate per host name | `02-deploy-*-dedicated-gateway.sh` |

Pick one option per application. The installer always creates the shared Gateway, so a dedicated setup still keeps the shared Gateway and its IP. See [Shared and Dedicated Compared](./Readme-Detailed.md#8-shared-and-dedicated-gateways-compared) in the detailed guide.

---

## 4. Add-ons and Configuration

### 4.1. Add-ons and Dependencies

This project needs one VKS add-on, Istio. cert-manager is optional. Install them in this order. The **Depends on** column shows what each one needs.

| Order | Component | Type | Release | Script (VCF CLI / kubectl) | Namespace | Depends on | Used by |
|-------|-----------|------|---------|----------------------------|-----------|------------|---------|
| — | helm-controller | VKS system add-on, preinstalled | `1.5.4-v4.01.04-vmware.1-vks.1` | — | — | — | Not used here. Cannot be deleted (`NotAllowed`). |
| 1 | cert-manager (optional) | VKS add-on | `1.20.2+vmware.1-vks.1` | `10` / `30` | `cert-manager` | Gateway API CRDs (`enableGatewayAPI: true`) | Not used by this workflow. Kept for later certificate automation; no Issuer is created. |
| 2 | Istio | VKS add-on | `1.30.0+vmware.1-vks.1` | `11` / `31` | `istio-system`, `istio-gateway` | Gateway API CRDs, NSX VPC LoadBalancer, wildcard certificate | GatewayClass `istio`, the shared Gateway and the dedicated Gateways (section 7) |

```mermaid
flowchart TB
    CRD["Gateway API CRDs<br/>(in the VKS cluster)"]
    LB["NSX VPC LoadBalancer<br/>(4.3)"]
    CERT["Lab CA and certificates<br/>(4.6)"]
    CM["1 · cert-manager add-on (optional)<br/>scripts 10 / 30"]
    IST["2 · Istio add-on<br/>GatewayClass istio · scripts 11 / 31"]
    SGW["Shared Gateway istio-gateway<br/>(5.7)"]
    DGW["Dedicated Gateways<br/>(7)"]
    APPS["Assembly WebApp and Mongo Express<br/>HTTPRoutes (7)"]
    CRD --> CM
    CRD --> IST
    LB --> IST
    CM -.->|"optional, installed first"| IST
    IST --> SGW
    IST --> DGW
    CERT --> SGW
    CERT --> DGW
    SGW --> APPS
    DGW --> APPS
    classDef base fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef addon fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    class CRD,LB,CERT base;
    class CM,IST addon;
    class SGW,DGW,APPS workload;
```

Istio installs and runs without cert-manager. The Gateways in this guide serve imported certificates (section 4.6).

The values files each add-on was installed with:

| Add-on | Version | Install release | Values file | Full file |
|--------|---------|-----------------|-------------|-----------|
| cert-manager (optional) | `1.20.2+vmware.1-vks.1` | `cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1` | [`cert-manager-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-data-values.yaml) | Below |
| Istio | `1.30.0+vmware.1-vks.1` | `istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1` | [`istio-gateway-api-data-values.yaml`](./dev-cluster-01/deployment-files/istio-gateway-api-data-values.yaml) | [4.4](#44-istio-package-values) |

The VCF CLI scripts install with `vcf addon install create <name> --addon-release-name <release> --values-config-file <file>`. The kubectl scripts put the same values into an `AddonConfig` and apply it with an `AddonInstall`: [`cert-manager-addonconfig.yaml`](./dev-cluster-01/deployment-files/cert-manager-addonconfig.yaml) · [`cert-manager-addoninstall.yaml`](./dev-cluster-01/deployment-files/cert-manager-addoninstall.yaml) · [`istio-addon-config.yaml`](./dev-cluster-01/deployment-files/istio-addon-config.yaml) · [`istio-addon-install.yaml`](./dev-cluster-01/deployment-files/istio-addon-install.yaml).

The links show the DEV files. The QA scripts write the same files to `qa-cluster-02/deployment-files/` on their first run; only the cluster name and namespace differ.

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

### 4.2. Script Settings

Each script holds its settings at the top of the file. Replace the lab values with your own.

| Setting | DEV value | QA value | Purpose |
|---------|-----------|----------|---------|
| `CONTEXT_NAME` | `supervisor` | `supervisor` | Supervisor context name. |
| `CLUSTER_NAMESPACE` | `dev-namespace` | `qa-namespace` | Supervisor namespace of the cluster. |
| `CLUSTER_NAME` | `dev-cluster-01` | `qa-cluster-02` | Target VKS cluster. |
| `NAMESPACE` | `dev-assembly-istio`, `dev-mongodb-istio` | `qa-assembly-istio`, `qa-mongodb-istio` | Application namespace (application scripts). |
| `APP_FQDN` | `dev-assembly-istio.platformlab.vcf`, `dev-mongo-express-istio.platformlab.vcf` | `qa-assembly-istio.platformlab.vcf`, `qa-mongo-express-istio.platformlab.vcf` | Host name matched by the HTTPRoutes and by a dedicated Gateway's HTTPS listener. |
| `ISTIO_RELEASE` | `istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1` | Same | Exact Istio AddonRelease name. |
| `CERT_MANAGER_RELEASE` | `cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1` | Same | Exact cert-manager AddonRelease name (optional add-on). |
| `READY_TIMEOUT` | `10m` | `10m` | Wait for the add-on and the Gateway. |
| `GATEWAY_NAME` / `GATEWAY_NAMESPACE` | `istio-gateway` / `istio-gateway` | Same | Shared Gateway and the namespace for all Gateways. |
| `ENVOY_LB_IP` | `""` (empty) | `""` (empty) | Requested Gateway IP. Empty lets the provider assign one (section 4.3). |
| `STORAGE_CLASS` | `vsan-default-storage-policy` | Same | StorageClass of the MongoDB PVC. |
| `ROLLOUT_TIMEOUT` / `LOAD_BALANCER_TIMEOUT` | `300s` / `300s` | Same | Waits in the application scripts. |

The add-on scripts, the context scripts and each application folder (`01-create-vks-cluster-context.sh`) hold their own copy of these values. Keep them in step.

| Workload namespace | Contents |
|--------------------|----------|
| `istio-system` | `istiod` (2 replicas), Istio CNI and `istio-support`. |
| `istio-gateway` | All Gateways, their Envoy Deployments and LoadBalancer Services, and the TLS Secrets. |
| `dev-assembly-istio` / `qa-assembly-istio` | Assembly Deployment, Service and HTTPRoutes. |
| `dev-mongodb-istio` / `qa-mongodb-istio` | MongoDB, Mongo Express, credentials Secret, PVC, Services and HTTPRoutes. |

### 4.3. Gateway LoadBalancer IP

Istio creates one LoadBalancer Service per Gateway, and NSX VPC assigns its IP from the external IP block. `istiod` does not assign IPs.

| `ENVOY_LB_IP` | What happens |
|---------------|--------------|
| Empty (default) | The scripts leave out `spec.addresses`. NSX assigns a free IP. |
| An IP address | The scripts add `spec.addresses` with `type: IPAddress`. NSX tries to use that IP. It must be free and inside the external block. |

The Gateway reports the IP it actually got in `status.addresses`. Create DNS records from that value, not from the request.

### 4.4. Istio Package Values

Here Istio acts mainly as a **Gateway API controller**. The values file turns off the built-in ingress and egress gateways, because each Gateway API `Gateway` gets its own Envoy proxy.

| Setting | Lab value | Why |
|---------|-----------|-----|
| `gateways.ingress.enabled` | `false` | No preconfigured ingress gateway. Gateway API provisions its own Envoy. |
| `gateways.egress.enabled` | `false` | No egress gateway is needed. |
| `enableGatewayAPIInference` | `false` | The AI inference extension is not needed. Standard Gateway API still works. |
| `ambientMode.enabled` | `false` | No Ambient Mesh or ztunnel. |
| `enableStrictMTLS` | `false` | No mesh-wide strict mTLS for the non-mesh application backends. |
| `istioCNI.enabled` | `true` | Keep Istio CNI for later sidecar tests. |
| `meshConfig.accessLogFile` | `/dev/stdout` | Envoy access logs. |
| `meshConfig.enablePrometheusMerge` | `true` | Merge application and Envoy metrics. |
| `meshConfig.enableTracing` | `false` | No tracing back end in the lab. |
| `pilot.replicas` | `2` | Two `istiod` replicas. |

Turning off `gateways.ingress` does **not** turn off Gateway API. When a Gateway uses `gatewayClassName: istio`, `istiod` creates its Envoy Deployment and LoadBalancer Service. No sidecars are injected into the applications.

This is the exact file the DEV cluster was installed with. Section 5.3 writes the same settings with shorter comments.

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

### 4.5. Application DNS Records

Both options use the same host names. Point each name at the Gateway that serves it.

| Host name | Shared Gateway | Dedicated Gateway |
|-----------|----------------|-------------------|
| `dev-assembly-istio.platformlab.vcf` | Shared Gateway IP | Assembly Gateway IP |
| `dev-mongo-express-istio.platformlab.vcf` | Shared Gateway IP | Mongo Express Gateway IP |
| `qa-assembly-istio.platformlab.vcf` | QA shared Gateway IP | QA Assembly Gateway IP |
| `qa-mongo-express-istio.platformlab.vcf` | QA shared Gateway IP | QA Mongo Express Gateway IP |

For the shared Gateway, one A record per cluster plus CNAMEs keeps the IP in one place. These are the 2026-11-18 lab records in the `platformlab.vcf` zone:

```dns
dev-istio-gateway        IN A      10.55.16.104
dev-assembly-istio       IN CNAME  dev-istio-gateway.platformlab.vcf.
dev-mongo-express-istio  IN CNAME  dev-istio-gateway.platformlab.vcf.

qa-istio-gateway         IN A      10.55.16.107
qa-assembly-istio        IN CNAME  qa-istio-gateway.platformlab.vcf.
qa-mongo-express-istio   IN CNAME  qa-istio-gateway.platformlab.vcf.
```

For dedicated Gateways, replace each application CNAME with an A record for that Gateway's IP. A name cannot have both a CNAME and an A record. On 2026-12-02 the DEV shared Gateway was `192.168.208.14`; update the records for each run. The QA scripts carry commented-out requests for `10.55.16.107` (shared), `.108` (Assembly) and `.109` (Mongo Express).

### 4.6. Application Certificates

The [`utilities/`](./utilities/) scripts create a lab CA and the server certificates. They save their files in `utilities/certificates/` and never overwrite an existing certificate.

| Script | Creates |
|--------|---------|
| [`01-create-custom-ca-cert.sh`](./utilities/01-create-custom-ca-cert.sh) | The lab CA `CA.platformlab.vcf`. Run once. |
| [`02-create-wildcard.platformlab.vcf.sh`](./utilities/02-create-wildcard.platformlab.vcf.sh) | `*.platformlab.vcf` wildcard certificate (shared Gateway). |
| [`03-create-dev-assembly-istio.platformlab.vcf.sh`](./utilities/03-create-dev-assembly-istio.platformlab.vcf.sh) | DEV Assembly WebApp certificate. |
| [`04-create-dev-mongo-express-istio.platformlab.vcf.sh`](./utilities/04-create-dev-mongo-express-istio.platformlab.vcf.sh) | DEV Mongo Express certificate. |
| [`05-create-qa-assembly-istio.platformlab.vcf.sh`](./utilities/05-create-qa-assembly-istio.platformlab.vcf.sh) | QA Assembly WebApp certificate. |
| [`06-create-qa-mongo-express-istio.platformlab.vcf.sh`](./utilities/06-create-qa-mongo-express-istio.platformlab.vcf.sh) | QA Mongo Express certificate. |

```bash
# Create the CA once, then the wildcard certificate
bash utilities/01-create-custom-ca-cert.sh
bash utilities/02-create-wildcard.platformlab.vcf.sh

# DEV application certificates
bash utilities/03-create-dev-assembly-istio.platformlab.vcf.sh
bash utilities/04-create-dev-mongo-express-istio.platformlab.vcf.sh

# QA application certificates
bash utilities/05-create-qa-assembly-istio.platformlab.vcf.sh
bash utilities/06-create-qa-mongo-express-istio.platformlab.vcf.sh
```

Each script that imports a certificate reads the full chain `<name>.cer.plusCA` and the private key with the same base name from **its own** `certificates/` folder. Copy the files there first.

| Operation | DEV folder | QA folder | Certificate (DEV / QA) | TLS Secret in `istio-gateway` |
|-----------|------------|-----------|------------------------|-------------------------------|
| Install Istio, shared Gateway (section 5 or 6) | [`dev-cluster-01/certificates/`](./dev-cluster-01/certificates/) | [`qa-cluster-02/certificates/`](./qa-cluster-02/certificates/) | `wildcard.platformlab.vcf` | `platformlab-wildcard-tls` |
| Dedicated Assembly Gateway | [`deploy-assembly-webapp/certificates/`](./dev-cluster-01/deploy-assembly-webapp/certificates/) | [`deploy-assembly-webapp/certificates/`](./qa-cluster-02/deploy-assembly-webapp/certificates/) | `dev-assembly-istio` / `qa-assembly-istio` `.platformlab.vcf` | `assembly-tls` |
| Dedicated Mongo Express Gateway | [`deploy-mongo-express/certificates/`](./dev-cluster-01/deploy-mongo-express/certificates/) | [`deploy-mongo-express/certificates/`](./qa-cluster-02/deploy-mongo-express/certificates/) | `dev-mongo-express-istio` / `qa-mongo-express-istio` `.platformlab.vcf` | `mongo-express-tls` |

The application scripts test HTTPS with the lab CA in `utilities/certificates/ca_platformlab_vcf.crt`. These workflows import certificates; they do not use cert-manager for renewal. Keep private keys out of version control.

---

## 5. Install Istio with the VCF CLI

These steps install Istio on `dev-cluster-01` by hand and create the shared Gateway. Run them in one Bash session from this folder. For QA, set `CLUSTER_NAMESPACE=qa-namespace` and `CLUSTER_NAME=qa-cluster-02` and work from `qa-cluster-02/`. For an automated run, use the scripts in section 6 instead.

### 5.1. Select the Supervisor Context

```bash
# Lab settings (section 4.2)
CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01
ISTIO_RELEASE=istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1
READY_TIMEOUT=10m
GATEWAY_NAME=istio-gateway
GATEWAY_NAMESPACE=istio-gateway

# Work from the DEV folder
cd dev-cluster-01
DEPLOYMENT_FILES=$(pwd)/deployment-files
CERTIFICATES_DIR=$(pwd)/certificates
mkdir -p ${DEPLOYMENT_FILES}

# Refresh the Supervisor login and select the cluster's namespace
vcf context refresh ${CONTEXT_NAME}
vcf context use ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}
kubectl config use-context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}
```

**Check:** The current context is `supervisor:dev-namespace`. If the context does not exist, run [`01-create-supervisor-context.sh`](./dev-cluster-01/01-create-supervisor-context.sh) first.

### 5.2. Discover the Istio Releases

```bash
# List the add-ons installed on the cluster
vcf addon install list --cluster-name ${CLUSTER_NAME}
```

Output before Istio was installed:

```text
  ADDONNAME        NAMESPACE      ADDONRELEASENAME                                                     PAUSED  READY  DELETE/UPGRADE
  helm-controller  dev-namespace  helm-controller.kubernetes.vmware.com.1.5.4-v4.01.04-vmware.1-vks.1  false   True   NotAllowed
```

```bash
# List all add-ons in the repository
vcf addon available list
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

```bash
# List the Istio releases
vcf addon available list istio
```

```text
  NAMESPACE                 ADDONNAME  VERSION                ADDON-RELEASE-NAME                                 PACKAGE
  vmware-system-vks-public  istio      1.28.7+vmware.1-vks.1  istio.kubernetes.vmware.com.1.28.7-vmware.1-vks.1  istio.kubernetes.vmware.com/1.28.7+vmware.1-vks.1
  vmware-system-vks-public  istio      1.30.0+vmware.1-vks.1  istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1  istio.kubernetes.vmware.com/1.30.0+vmware.1-vks.1
```

```bash
# Check the pinned release and export its default values
vcf addon available-releases get ${ISTIO_RELEASE}
vcf addon available-releases get ${ISTIO_RELEASE} \
  --values-config-file-output ${DEPLOYMENT_FILES}/istio-default-data-values.yaml
```

**Check:** `1.30.0+vmware.1-vks.1` is listed. Use the exact `ADDON-RELEASE-NAME` your Supervisor returns. The defaults are saved in [`istio-default-data-values.yaml`](./dev-cluster-01/deployment-files/istio-default-data-values.yaml).

### 5.3. Write the Package Values

This file holds the settings from section 4.4. The scripts write the same file.

```bash
# Write the Istio Gateway API values
cat << 'EOF' > ${DEPLOYMENT_FILES}/istio-gateway-api-data-values.yaml
istio:
  # 1. Standard sidecar model; no Ambient Mesh / ztunnel.
  ambientMode:
    enabled: false
    ztunnel:
      resources:
        requests:
          cpu: 200m
          memory: 512Mi

  # 2. Standard Gateway API needs no AI inference extension.
  enableGatewayAPIInference: false

  # 3. No mesh-wide STRICT mTLS for non-mesh backends.
  enableStrictMTLS: false

  # 4. No preconfigured Istio gateways: Gateway API provisions its own proxy.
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

  # 5. Keep Istio CNI for later sidecar tests.
  istioCNI:
    enabled: true
    resources:
      requests:
        cpu: 100m
        memory: 100Mi

  # 6. Access logs and metrics; no tracing back end.
  meshConfig:
    accessLogFile: /dev/stdout
    connectTimeout: 10s
    enableDNSProxy: false
    enablePrometheusMerge: true
    enableTracing: false
    externalIstiod: false
    # Governs classic Ingress handling, not Gateway API.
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

  # 7. Control-plane namespace.
  namespace: istio-system

  # 8. Default requests in the control-plane namespace.
  namespaceLimitRange:
    defaultRequests:
      cpu: 100m
      memory: 64Mi

  # 9. Two istiod replicas, no autoscaler.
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

  # 10. Add-on support resources.
  support:
    priorityClassName: ""
    resources:
      requests:
        cpu: 100m
        memory: 64Mi

vks_cluster_version: ""
EOF
```

**Check:** The file is saved as [`istio-gateway-api-data-values.yaml`](./dev-cluster-01/deployment-files/istio-gateway-api-data-values.yaml). It is package input, not a Kubernetes manifest; do not `kubectl apply` it.

### 5.4. Install Istio

```bash
# Install the pinned Istio release with the saved values
vcf addon install create istio \
  --cluster-name ${CLUSTER_NAME} \
  --namespace ${CLUSTER_NAMESPACE} \
  --addon-release-name ${ISTIO_RELEASE} \
  --values-config-file ${DEPLOYMENT_FILES}/istio-gateway-api-data-values.yaml \
  --yes

# Wait for the ClusterAddon to appear, then to become Ready
kubectl wait clusteraddon/${CLUSTER_NAME}-istio -n ${CLUSTER_NAMESPACE} \
  --for=create --timeout=${READY_TIMEOUT}
kubectl wait clusteraddon/${CLUSTER_NAME}-istio -n ${CLUSTER_NAMESPACE} \
  --for=condition=Ready --timeout=${READY_TIMEOUT}

# Show the installed add-ons
vcf addon install list --cluster-name ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE}
```

```text
  ADDONNAME        NAMESPACE      ADDONRELEASENAME                                                     PAUSED  READY  DELETE/UPGRADE
  helm-controller  dev-namespace  helm-controller.kubernetes.vmware.com.1.5.4-v4.01.04-vmware.1-vks.1  false   True   NotAllowed
  istio            dev-namespace  istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1                    false   True   Allowed
```

**Check:** `istio` shows `READY True`. To change values later, run `vcf addon install update istio` with the same values file; the scripts do this when Istio is already installed.

### 5.5. Verify Gateway API

```bash
# Select the workload cluster
vcf context refresh ${CLUSTER_NAME}
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

# Check the Gateway API CRDs
kubectl get crd gateways.gateway.networking.k8s.io \
  gatewayclasses.gateway.networking.k8s.io httproutes.gateway.networking.k8s.io

# List the GatewayClasses created by Istio
kubectl get gatewayclass
```

```text
NAME                                 CREATED AT
gateways.gateway.networking.k8s.io   2026-11-15T22:24:16Z
```

```text
NAME           CONTROLLER                    ACCEPTED   AGE
istio          istio.io/gateway-controller   True       15m
istio-remote   istio.io/unmanaged-gateway    True       15m
```

**Check:** All three CRDs exist and GatewayClass `istio` is `ACCEPTED True`. Use `istio` for managed Envoy proxies; `istio-remote` is for unmanaged gateways. If a CRD is missing, install the Gateway API bundle supported by your VKS and Istio releases.

### 5.6. Verify the Istio Control Plane

```bash
# Check istiod, Istio CNI and the support pod
kubectl get pods -n istio-system
```

```text
NAME                             READY   STATUS    RESTARTS   AGE
istio-cni-node-4cptv             1/1     Running   0          16m
istio-cni-node-9rjfn             1/1     Running   0          16m
istio-cni-node-c2ltb             1/1     Running   0          16m
istio-cni-node-l49jm             1/1     Running   0          16m
istio-cni-node-pr7l7             1/1     Running   0          16m
istio-cni-node-s7zvl             1/1     Running   0          16m
istio-support-54d6c5466f-sdlbz   1/1     Running   0          16m
istiod-6686b58697-5f9rp          1/1     Running   0          16m
istiod-6686b58697-m2rpq          1/1     Running   0          16m
```

**Check:** Two `istiod` pods, one `istio-support` pod and one `istio-cni-node` pod per node (six nodes here) are `Running`.

### 5.7. Create the Shared Gateway

The shared Gateway has an HTTP listener on port 80 and a wildcard HTTPS listener on port 443. Both accept HTTPRoutes from all namespaces. Copy the wildcard certificate into `dev-cluster-01/certificates/` first (section 4.6).

```bash
# Create the Gateway namespace and import the wildcard certificate
kubectl create namespace ${GATEWAY_NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret tls platformlab-wildcard-tls \
  --cert="${CERTIFICATES_DIR}/wildcard.platformlab.vcf.cer.plusCA" \
  --key="${CERTIFICATES_DIR}/wildcard.platformlab.vcf.key" \
  --namespace=${GATEWAY_NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -

# Write the shared Gateway (no spec.addresses: the provider assigns the IP)
cat << EOF > ${DEPLOYMENT_FILES}/istio-gateway-resource.yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: ${GATEWAY_NAME}
  namespace: ${GATEWAY_NAMESPACE}
spec:
  gatewayClassName: istio
  listeners:
    - name: http
      protocol: HTTP
      port: 80
      allowedRoutes:
        namespaces:
          from: All
    - name: https
      hostname: "*.platformlab.vcf"
      protocol: HTTPS
      port: 443
      tls:
        mode: Terminate
        certificateRefs:
          - kind: Secret
            name: platformlab-wildcard-tls
      allowedRoutes:
        namespaces:
          from: All
EOF

# Apply the Gateway and wait until Istio has programmed it
kubectl apply -f ${DEPLOYMENT_FILES}/istio-gateway-resource.yaml
kubectl wait gateways.gateway.networking.k8s.io/${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
  --for=condition=Programmed --timeout=${READY_TIMEOUT}

# Show the Gateway, its Envoy Deployment and its LoadBalancer Service
kubectl get gateways.gateway.networking.k8s.io -n ${GATEWAY_NAMESPACE}
kubectl get deployments,pods,services -n ${GATEWAY_NAMESPACE}
```

To request a fixed IP, add this under `spec:` before `listeners:` (section 4.3):

```yaml
  addresses:
    - type: IPAddress
      value: 10.55.16.104
```

Output from the 2026-12-02 run:

```text
NAMESPACE       NAME            CLASS   ADDRESS          PROGRAMMED   AGE
istio-gateway   istio-gateway   istio   192.168.208.14   True         29m
```

```text
NAMESPACE       NAME                                  READY   UP-TO-DATE   AVAILABLE   AGE
istio-gateway   deployment.apps/istio-gateway-istio   1/1     1            1           29m

NAMESPACE       NAME                                      READY   STATUS    RESTARTS   AGE
istio-gateway   pod/istio-gateway-istio-bb7c6fb8b-l4qss   1/1     Running   0          29m

NAMESPACE       NAME                          TYPE           CLUSTER-IP    EXTERNAL-IP      PORT(S)                                      AGE
istio-gateway   service/istio-gateway-istio   LoadBalancer   10.100.5.92   192.168.208.14   15021:31558/TCP,80:30372/TCP,443:30740/TCP   29m
```

**Check:** The Gateway is `PROGRAMMED True` and has an address. Istio created `istio-gateway-istio` (Deployment and LoadBalancer Service) with ports 80, 443 and the health port 15021. Use this IP for DNS (section 4.5). The generated manifest is [`istio-gateway-resource.yaml`](./dev-cluster-01/deployment-files/istio-gateway-resource.yaml).

---

## 6. Install Istio with Scripts

Run the scripts from `dev-cluster-01/` or `qa-cluster-02/`. Both folders hold the same scripts with their own values. Create the contexts first, then pick **one** installer: VCF CLI or kubectl. Both install the same release with the same values and create the same shared Gateway as section 5.

```bash
# Enter the cluster folder (use qa-cluster-02 for QA) and create the contexts
cd dev-cluster-01
bash ./01-create-supervisor-context.sh
bash ./02-create-vks-cluster-context.sh
```

| Step | VCF CLI | kubectl (`AddonInstall` / `AddonConfig`) |
|------|---------|------------------------------------------|
| Optional: install cert-manager | [`10-install-cert-manager-addon-vcf-cli.sh`](./dev-cluster-01/10-install-cert-manager-addon-vcf-cli.sh) | [`30-install-cert-manager-addon-kubectl.sh`](./dev-cluster-01/30-install-cert-manager-addon-kubectl.sh) |
| Install Istio and create the shared Gateway | [`11-install-istio-addon-vcf-cli.sh`](./dev-cluster-01/11-install-istio-addon-vcf-cli.sh) | [`31-install-istio-addon-kubectl.sh`](./dev-cluster-01/31-install-istio-addon-kubectl.sh) |
| Run as | `bash ./11-install-istio-addon-vcf-cli.sh` | `bash ./31-install-istio-addon-kubectl.sh` |

What the Istio installers do:

- **Both** write the values file, create or update the add-on, wait for `ClusterAddon` `Ready`, check the Gateway API CRDs, create `istio-gateway` with privileged Pod Security labels, import `platformlab-wildcard-tls`, create the shared Gateway, wait for `Programmed` and print its IP.
- **Script 11** uses `vcf addon install create` (or `update` when Istio is already installed).
- **Script 31** writes [`istio-addon-config.yaml`](./dev-cluster-01/deployment-files/istio-addon-config.yaml) and [`istio-addon-install.yaml`](./dev-cluster-01/deployment-files/istio-addon-install.yaml), applies them on the Supervisor, and checks that the `AddonConfig` is bound to the right cluster and release. It still uses the VCF CLI to refresh logins.

cert-manager is optional. The Istio workflow in this guide imports its certificates and does not need it. The cert-manager scripts write [`cert-manager-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-data-values.yaml) with Gateway API support turned on, for later certificate automation.

> **Note:** Scripts 10 and 11 have `set -e` turned off and keep going after a failed command or wait. Read their output and check the add-on and Gateway state before you continue. Scripts 30 and 31 stop on the first error.

Generated files land in the cluster folder's `deployment-files/` (DEV: [`deployment-files/`](./dev-cluster-01/deployment-files/)); QA creates its folder on the first run. Each run overwrites them; to change a setting for good, edit the script.

---

## 7. Deploy the Applications

### 7.1. Deploy Assembly WebApp and Mongo Express

Run the application scripts from `dev-cluster-01/` (or `qa-cluster-02/` for QA) after Istio is installed and DNS and certificates are ready. Pick one option per application. The QA scripts have the same names under [`qa-cluster-02/deploy-assembly-webapp/`](./qa-cluster-02/deploy-assembly-webapp/) and [`qa-cluster-02/deploy-mongo-express/`](./qa-cluster-02/deploy-mongo-express/).

| Option | Assembly WebApp | Mongo Express |
|--------|-----------------|---------------|
| **Shared Gateway** | [`03-deploy-assembly-webapp-shared-gateway.sh`](./dev-cluster-01/deploy-assembly-webapp/03-deploy-assembly-webapp-shared-gateway.sh) | [`03-deploy-mongo-express-shared-gateway.sh`](./dev-cluster-01/deploy-mongo-express/03-deploy-mongo-express-shared-gateway.sh) |
| **Dedicated Gateway** | [`02-deploy-assembly-webapp-dedicated-gateway.sh`](./dev-cluster-01/deploy-assembly-webapp/02-deploy-assembly-webapp-dedicated-gateway.sh) | [`02-deploy-mongo-express-dedicated-gateway.sh`](./dev-cluster-01/deploy-mongo-express/02-deploy-mongo-express-dedicated-gateway.sh) |

```bash
# Option 1: both applications on the shared Gateway
bash ./deploy-assembly-webapp/03-deploy-assembly-webapp-shared-gateway.sh
bash ./deploy-mongo-express/03-deploy-mongo-express-shared-gateway.sh

# Option 2: each application on its own Gateway
bash ./deploy-assembly-webapp/02-deploy-assembly-webapp-dedicated-gateway.sh
bash ./deploy-mongo-express/02-deploy-mongo-express-dedicated-gateway.sh
```

What the scripts do:

| Step | Shared (`03`) | Dedicated (`02`) |
|------|---------------|------------------|
| Gateway | Uses the existing `istio-gateway` | Imports the host certificate as `assembly-tls` or `mongo-express-tls`, and creates `istio-assembly-gateway` or `istio-mongo-express-gateway` in `istio-gateway` |
| Application | Namespace, Deployment, Service; for Mongo Express also Secret, 5Gi PVC and MongoDB | Same |
| Routes | HTTPS route on listener `https`, HTTP→HTTPS redirect (301) on listener `http`, parent `istio-gateway` | Same routes, parent is the dedicated Gateway |
| Checks | Rollout, Gateway `Programmed`, route status, then HTTPS through the Gateway IP with the lab CA | Same |

| Application | Namespace (DEV / QA) | Workload | Service | Image |
|-------------|----------------------|----------|---------|-------|
| Assembly WebApp | `dev-assembly-istio` / `qa-assembly-istio` | `assembly-deployment`, 3 replicas | `assembly-service:8080` | `jmnicolescu/assembly-webapp:latest` |
| Mongo Express | `dev-mongodb-istio` / `qa-mongodb-istio` | `mongo-express-deployment`, 2 replicas | `mongo-express-service:8081` | `mongo-express:1.0.2` |
| MongoDB (internal) | `dev-mongodb-istio` / `qa-mongodb-istio` | `mongodb-deployment`, 1 replica, PVC `mongodb-pvc` | `mongodb-service:27017` | `mongo:8.0` |

The scripts stop on the first error. They write their manifests to each application's `deployment-files/` folder, for example [`13-dev-assembly-istio-httproute.yaml`](./dev-cluster-01/deploy-assembly-webapp/deployment-files/13-dev-assembly-istio-httproute.yaml) and [`10-istio-gateway-gateway-tls.yaml`](./dev-cluster-01/deploy-assembly-webapp/deployment-files/10-istio-gateway-gateway-tls.yaml).

### 7.2. Switch Between Shared and Dedicated

Rerun the other script for the same application. It reapplies the HTTPRoutes with the new parent Gateway; the application and its data stay.

```mermaid
flowchart LR
    RUN["1. Run the other script<br/>02 or 03"] --> TEST["2. Test with curl --resolve<br/>against the new Gateway IP"]
    TEST --> DNS["3. Point DNS at<br/>the new Gateway IP"]
    DNS --> CLEAN["4. Delete the unused<br/>dedicated Gateway"]
    classDef step fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    class RUN,TEST,DNS,CLEAN step;
```

The shared scripts do not delete an existing dedicated Gateway. Remove it once DNS has moved:

```bash
# Delete the unused dedicated Gateway (its Envoy and LoadBalancer IP go with it)
kubectl delete gateway istio-assembly-gateway -n istio-gateway
```

> **Note:** Do not delete the MongoDB namespace to switch options. That deletes the PVC and its data.

---

## 8. Verify the Deployment

The commands use the DEV names. For QA, select the `qa-cluster-02:qa-cluster-02` context and replace `dev` with `qa` in namespaces and host names.

### 8.1. Installation Checks

| Check | Command | Expected |
|-------|---------|----------|
| Add-on ready | `kubectl -n dev-namespace get clusteraddon dev-cluster-01-istio` (Supervisor) | `Ready=True` |
| Control plane | `kubectl -n istio-system get pods` | `istiod` 2/2, CNI and support pods `Running` |
| GatewayClass | `kubectl get gatewayclass istio` | `ACCEPTED True` |
| Gateway | `kubectl -n istio-gateway get gateways.gateway.networking.k8s.io` | `PROGRAMMED True` with an address |
| Envoy | `kubectl -n istio-gateway get deploy,svc` | One Deployment and one LoadBalancer Service per Gateway |
| HTTPS listener | Listener `ResolvedRefs` condition | `True` (the TLS Secret was found) |

### 8.2. Application Checks

```bash
# Gateways, listeners and attached routes
kubectl get gateways.gateway.networking.k8s.io -A
kubectl get httproutes.gateway.networking.k8s.io -A

# Application pods, Services and endpoints
kubectl get all,endpointslices -n dev-assembly-istio
kubectl get all,pvc -n dev-mongodb-istio
```

Gateway listeners from the 2026-12-02 reports, with **both applications on the shared Gateway**:

```text
NAMESPACE      GATEWAY        LISTENER  PROTOCOL  PORT  HOSTNAME           CERTIFICATE_SECRET                      ATTACHED_ROUTES  ACCEPTED  PROGRAMMED  RESOLVED_REFS
istio-gateway  istio-gateway  http      HTTP      80    All                -                                       2                True      True        True
istio-gateway  istio-gateway  https     HTTPS     443   *.platformlab.vcf  istio-gateway/platformlab-wildcard-tls  2                True      True        True
```

```text
NAMESPACE           HTTPROUTE                    HOSTNAMES                                PARENT_GATEWAY               LISTENER  ACCEPTED  RESOLVED_REFS
dev-assembly-istio  assembly-http-redirect       dev-assembly-istio.platformlab.vcf       istio-gateway/istio-gateway  http      True      True
dev-assembly-istio  assembly-httproute           dev-assembly-istio.platformlab.vcf       istio-gateway/istio-gateway  https     True      True
dev-mongodb-istio   mongo-express-http-redirect  dev-mongo-express-istio.platformlab.vcf  istio-gateway/istio-gateway  http      True      True
dev-mongodb-istio   mongo-express-httproute      dev-mongo-express-istio.platformlab.vcf  istio-gateway/istio-gateway  https     True      True
```

With **Assembly on its dedicated Gateway**, the shared Gateway stays with no routes:

```text
NAMESPACE      GATEWAY                 LISTENER  PROTOCOL  PORT  HOSTNAME                            CERTIFICATE_SECRET                      ATTACHED_ROUTES  ACCEPTED  PROGRAMMED  RESOLVED_REFS
istio-gateway  istio-assembly-gateway  http      HTTP      80    All                                 -                                       1                True      True        True
istio-gateway  istio-assembly-gateway  https     HTTPS     443   dev-assembly-istio.platformlab.vcf  istio-gateway/assembly-tls              1                True      True        True
istio-gateway  istio-gateway           http      HTTP      80    All                                 -                                       0                True      True        True
istio-gateway  istio-gateway           https     HTTPS     443   *.platformlab.vcf                   istio-gateway/platformlab-wildcard-tls  0                True      True        True
```

```text
NAMESPACE       NAME                                   TYPE           CLUSTER-IP    EXTERNAL-IP      PORT(S)
istio-gateway   service/istio-assembly-gateway-istio   LoadBalancer   10.96.8.234   192.168.208.15   15021:30289/TCP,80:31244/TCP,443:30789/TCP
istio-gateway   service/istio-gateway-istio            LoadBalancer   10.100.5.92   192.168.208.14   15021:31558/TCP,80:30372/TCP,443:30740/TCP
```

Mongo Express workloads (2026-12-02, shared Gateway):

```text
NAME                                       READY   UP-TO-DATE   AVAILABLE   AGE   CONTAINERS      IMAGES
deployment.apps/mongo-express-deployment   2/2     2            2           24s   mongo-express   mongo-express:1.0.2
deployment.apps/mongodb-deployment         1/1     1            1           39s   mongodb         mongo:8.0
```

| Check | Expected |
|-------|----------|
| HTTPRoute parents | `Accepted=True` and `ResolvedRefs=True`, on the intended Gateway and listener |
| Listener routes | Shared: 2 routes per listener. Dedicated: 1 route per listener. |
| Workloads | Assembly 3/3, Mongo Express 2/2, MongoDB 1/1 |
| MongoDB PVC | `Bound` |
| HTTPS | HTTP 2xx with the lab CA trusted; HTTP 301 to HTTPS |

### 8.3. HTTPS Tests

Test before you change DNS: `--resolve` sends the host name to a chosen IP and keeps SNI and certificate checks.

```bash
# Read the Gateway IP (use istio-assembly-gateway or istio-mongo-express-gateway for dedicated)
LB_IP=$(kubectl get gateways.gateway.networking.k8s.io istio-gateway -n istio-gateway \
  -o jsonpath='{.status.addresses[0].value}')

# HTTPS through the Gateway, verified against the lab CA
curl --cacert utilities/certificates/ca_platformlab_vcf.crt \
  --resolve "dev-assembly-istio.platformlab.vcf:443:${LB_IP}" \
  -o /dev/null -w '%{http_code}\n' https://dev-assembly-istio.platformlab.vcf/

# HTTP must redirect to HTTPS (301)
curl --resolve "dev-assembly-istio.platformlab.vcf:80:${LB_IP}" \
  -o /dev/null -w '%{http_code} %{redirect_url}\n' http://dev-assembly-istio.platformlab.vcf/

# Show the certificate the Gateway serves for this host name
openssl s_client -connect ${LB_IP}:443 -servername dev-assembly-istio.platformlab.vcf </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -ext subjectAltName
```

**Check:** HTTPS returns a 2xx status, and HTTP returns `301` to the `https://` URL. The shared Gateway serves `CN=*.platformlab.vcf`; a dedicated Gateway serves `CN=dev-assembly-istio.platformlab.vcf`. Mongo Express uses basic authentication, so its scripts test `https://dev-mongo-express-istio.platformlab.vcf/status` instead of `/`; a `401` on `/` still proves the route works.

### 8.4. Save As-Built Reports

The report scripts save `<namespace>-report.txt` in each application's `output-YYYY-MM-DD/` folder. They change nothing.

```bash
# From dev-cluster-01 (or qa-cluster-02): save both namespace reports
bash ./deploy-assembly-webapp/91-document-application-namespace.sh
bash ./deploy-mongo-express/91-document-application-namespace.sh
```

Each report holds the namespace, workloads, endpoints, GatewayClasses, every Gateway and listener, TLS certificate details, HTTPRoute status, `istiod` and the Envoy proxies. A second run on the same day overwrites the file, so rename it first (for example `-report-shared-gateway.txt`).

---

## 9. Remove Istio

> **Note:** Remove the applications first. Deleting the MongoDB namespace also deletes its PVC; back up any data you need.

```mermaid
flowchart LR
    APPS["1. Delete the applications<br/>04-delete-*.sh"] --> ISTIO["2. Remove Istio<br/>Gateways and GatewayClasses"] --> CM["3. Remove cert-manager<br/>(optional)"]
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef supervisor fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    class APPS workload;
    class ISTIO,CM supervisor;
```

```bash
# From dev-cluster-01 (or qa-cluster-02): delete the application namespaces and dedicated Gateways
bash ./deploy-assembly-webapp/04-delete-assembly-webapp-gateway.sh
bash ./deploy-mongo-express/04-delete-mongo-express-gateway.sh
```

The `04` scripts delete the HTTPRoutes, the workloads and the namespace, then the application's dedicated Gateway if it exists. The shared Gateway and its TLS Secret stay.

Then remove the add-ons with the method that installed them. Run the scripts from the cluster folder; QA uses the same names in [`qa-cluster-02/`](./qa-cluster-02/).

| Step | VCF CLI | kubectl |
|------|---------|---------|
| 1. Remove Istio, the Gateways and the GatewayClasses | [`20-delete-istio-addon-vcf-cli.sh`](./dev-cluster-01/20-delete-istio-addon-vcf-cli.sh) | [`40-delete-istio-addon-kubectl.sh`](./dev-cluster-01/40-delete-istio-addon-kubectl.sh) |
| 2. Remove cert-manager (if installed) | [`21-delete-cert-manager-addon-vcf-cli.sh`](./dev-cluster-01/21-delete-cert-manager-addon-vcf-cli.sh) | [`41-delete-cert-manager-addon-kubectl.sh`](./dev-cluster-01/41-delete-cert-manager-addon-kubectl.sh) |

The Istio scripts delete the add-on and its `AddonConfig`, wait for the ClusterAddon to go, delete the shared Gateway and GatewayClasses `istio` and `istio-remote`, then delete the whole `istio-gateway` namespace with all Gateways and TLS Secrets in it. They keep the Gateway API CRDs, the VKS cluster and local files.

---

## 10. Troubleshooting

| Symptom | Check or action |
|---------|-----------------|
| VCF CLI cannot find the cluster or release | Select `supervisor:dev-namespace`. Check the cluster name and run `vcf addon available list istio`. |
| ClusterAddon stays not ready | `kubectl -n dev-namespace describe clusteraddon dev-cluster-01-istio` on the Supervisor. Check events, image pulls, capacity and release support for the VKr. |
| Gateway resource type unknown | Select the workload context. Check the Gateway API CRDs (section 5.5). |
| GatewayClass `istio` missing | Check the add-on and `istiod`. Do not use `istio-remote` instead; it does not create Envoy proxies. |
| Gateway has no address or `Programmed=False` | Describe the Gateway and its `<gateway>-istio` Service. Check the NSX external IP block; a requested IP may be in use or out of range. |
| Listener `ResolvedRefs=False` | The TLS Secret is missing, in another namespace, or invalid. Check its name in `istio-gateway`. |
| HTTPRoute not accepted | Check `parentRefs` (name, namespace, `sectionName`), the listener `hostname` and `allowedRoutes`. |
| HTTPS returns 404 | No route matches the host name or path, or DNS points at another Gateway. |
| HTTPS returns 503 | The Service has no ready endpoints. Check pods, selectors and ports. |
| `--resolve` works but the URL does not | DNS is missing, cached, or points at the other option's Gateway. |
| Certificate error | Trust the lab CA; use the host name, not the IP; check the SAN covers the host. |
| MongoDB PVC `Pending` | Check StorageClass `vsan-default-storage-policy`, quota and PVC events. |
| Script continues after an error | Scripts 10, 11, 20 and 21 have `set -e` off. Check each wait and resource state. |

```bash
# Envoy access logs of the shared Gateway
kubectl logs deployment/istio-gateway-istio -n istio-gateway --tail=100
```

---

## 11. Screenshots and As-Built Reports

Screenshots from 2026-11-18 show Assembly WebApp version **2.0** and Mongo Express with its database list and server status, both served over HTTPS through Istio. The browser shows **Not Secure** because it does not trust the lab CA.

| Application | DEV — `dev-cluster-01` |
|-------------|------------------------|
| **Assembly WebApp** | [![DEV Assembly WebApp](./dev-cluster-01/deploy-assembly-webapp/output-2026-11-18/dev-assembly-istio.platformlab.vcf.jpg)](./dev-cluster-01/deploy-assembly-webapp/output-2026-11-18/dev-assembly-istio.platformlab.vcf.jpg) |
| **Mongo Express** | [![DEV Mongo Express](./dev-cluster-01/deploy-mongo-express/output-2026-11-18/dev-mongo-express-istio.platformlab.vcf.jpg)](./dev-cluster-01/deploy-mongo-express/output-2026-11-18/dev-mongo-express-istio.platformlab.vcf.jpg) |

| Report | What it found |
|--------|---------------|
| **DEV Assembly WebApp — shared Gateway**<br>[`2026-12-02`](./dev-cluster-01/deploy-assembly-webapp/output-2026-12-02/dev-assembly-istio-report-shared-gateway.txt) · [`2026-11-18`](./dev-cluster-01/deploy-assembly-webapp/output-2026-11-18/dev-assembly-istio-report-shared-gateway.txt) | `istio-gateway` `Programmed True` at `192.168.208.14` (2026-12-02) and `10.55.16.104` (2026-11-18). Wildcard listener `CN=*.platformlab.vcf`. Assembly 3/3. HTTPS and redirect routes accepted. |
| **DEV Assembly WebApp — dedicated Gateway**<br>[`2026-12-02`](./dev-cluster-01/deploy-assembly-webapp/output-2026-12-02/dev-assembly-istio-report-dedicated-gateway.txt) · [`2026-11-18`](./dev-cluster-01/deploy-assembly-webapp/output-2026-11-18/dev-assembly-istio-report-dedicated-gateway.txt) | `istio-assembly-gateway` at `192.168.208.15` (2026-12-02) and `10.55.16.105` (2026-11-18), certificate `assembly-tls` with SAN `dev-assembly-istio.platformlab.vcf`. Shared Gateway kept with 0 routes. |
| **DEV Mongo Express — shared Gateway**<br>[`2026-12-02`](./dev-cluster-01/deploy-mongo-express/output-2026-12-02/dev-mongodb-istio-report-shared-gateway.txt) · [`2026-11-18`](./dev-cluster-01/deploy-mongo-express/output-2026-11-18/dev-mongodb-istio-report-shared-gateway.txt) | Both applications on `istio-gateway`: 2 routes per listener. Mongo Express 2/2 (`mongo-express:1.0.2`), MongoDB 1/1 (`mongo:8.0`). |
| **DEV Mongo Express — dedicated Gateway**<br>[`2026-12-02`](./dev-cluster-01/deploy-mongo-express/output-2026-12-02/dev-mongodb-istio-report-dedicated-gateway.txt) · [`2026-11-18`](./dev-cluster-01/deploy-mongo-express/output-2026-11-18/dev-mongodb-istio-report-dedicated-gateway.txt) | `istio-mongo-express-gateway` at `192.168.208.15` (2026-12-02) and `10.55.16.106` (2026-11-18), certificate `mongo-express-tls`. On 2026-11-18 three Gateways ran at once (shared plus two dedicated). |

Each application's `output-2026-11-18/` folder also holds a copy of both screenshots. The 2026-11-18 reports have an empty `Captured:` field; the folder name gives the date.

**QA:** the [`qa-cluster-02/`](./qa-cluster-02/) scripts are in place, but no QA reports or screenshots have been saved yet. Run the `91` scripts from `qa-cluster-02/` after a QA deployment to add them. The detailed guide walks through these results in [Observed Results](./Readme-Detailed.md#12-observed-results).

---

## 12. References

- [VKS Add-ons Release Notes (VCF 9.1)][ref-release]
- [Installing and Using Istio on VKS][ref-vks-istio]
- [Using Istio on VKS][ref-vks-using]
- [VCF CLI Context Command Reference][ref-vcf-context]
- [Istio 1.30: Kubernetes Gateway API][ref-istio-gateway-api]
- [Istio: Installing Gateways][ref-istio-gateways]
- [Kubernetes Gateway API][ref-gateway-api]
- [Gateway API: TLS Configuration][ref-gateway-tls]
- [Gateway API: Cross-Namespace Routing][ref-cross-namespace]

[ref-release]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-1/release-notes/vks-addons-release-notes.html
[ref-vks-istio]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-0/managing-vsphere-kuberenetes-service-clusters-and-workloads/installing-standard-packages-on-tkg-service-clusters/installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x/installaing-and-using-istio.html
[ref-vks-using]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-0/managing-vsphere-kuberenetes-service-clusters-and-workloads/installing-standard-packages-on-tkg-service-clusters/installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x/installaing-and-using-istio/using-istio.html
[ref-vcf-context]: <https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/consumer-interfaces-in-vcf/installing-and-using-vcf-cli-v9/command-reference2/system-commands(1)/context2.html>
[ref-istio-gateway-api]: https://istio.io/v1.30/docs/tasks/traffic-management/ingress/gateway-api/
[ref-istio-gateways]: https://istio.io/latest/docs/setup/additional-setup/gateway/
[ref-gateway-api]: https://gateway-api.sigs.k8s.io/
[ref-gateway-tls]: https://gateway-api.sigs.k8s.io/guides/user-guides/tls/
[ref-cross-namespace]: https://gateway-api.sigs.k8s.io/guides/user-guides/multiple-ns/
