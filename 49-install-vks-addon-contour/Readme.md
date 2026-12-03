<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-12-03"
description: Install the cert-manager and Contour add-ons on DEV and QA VKS clusters in VCF 9.1.1, then publish Assembly WebApp and Mongo Express through one shared Gateway API Gateway with wildcard or individual TLS certificates.
keywords: VCF 9.1.1, VKS, VKS Add-ons, Contour, Envoy, cert-manager, Gateway API, GatewayClass, HTTPRoute, TLS, SNI, NSX VPC
lang: en
-->

# Install the Contour Add-on on VKS

This guide shows how to install the **cert-manager** and **Contour** add-ons on DEV and QA VKS clusters in VMware Cloud Foundation (VCF) 9.1.1. You then publish **Assembly WebApp** and **Mongo Express** through one shared **Kubernetes Gateway API** Gateway per cluster, using either a **wildcard** certificate or **individual** TLS certificates.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Contour gives the VKS clusters from [Create VKS Clusters](../44-create-vks-cluster/Readme.md) a shared HTTP and HTTPS entry point.

For the design background (static and dynamic provisioning, SNI, wildcard and individual TLS, and switching between them), see the **[detailed guide](./Readme-Detailed.md)**.

| Readme |
|--------|
| [Short guide](./Readme.md) · [Detailed guide](./Readme-Detailed.md) |

## Project Overview

**Deployment objective:** Install cert-manager and Contour on `dev-cluster-01` and `qa-cluster-02`, and create one shared `contour-gateway` per cluster behind a single NSX VPC LoadBalancer IP. Then publish two applications through that Gateway over HTTPS, with HTTP redirected to HTTPS. Each VKS cluster gets one supported, shared ingress point for all its applications.

**Project scope:** Three ways to reach the same configuration (VCF CLI commands run by hand, Bash scripts that use the VCF CLI, or Bash scripts that apply `AddonInstall` and `AddonConfig` with kubectl), backed by step-by-step procedures, package values, Gateway and HTTPRoute manifests, certificate utilities, validation checks, as-built reports and screenshots.

| What | Where |
|------|-------|
| **Manual steps** – step-by-step VCF CLI installation with captured output | This guide + [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) |
| **Add-on scripts** – create the contexts, then install and remove cert-manager and Contour with the VCF CLI or kubectl | [`dev-cluster-01/`](./dev-cluster-01/) · [`qa-cluster-02/`](./qa-cluster-02/) |
| **Application scripts** – deploy and remove the applications, and switch the Gateway between wildcard and individual TLS | [`deploy-assembly-webapp/`](./dev-cluster-01/deploy-assembly-webapp/) · [`deploy-mongo-express/`](./dev-cluster-01/deploy-mongo-express/) |
| **Certificate utilities** – create the lab CA, the wildcard certificate and the application certificates | [`utilities/`](./utilities/) |
| **Reporting scripts** – as-built reports of each application namespace and the shared Gateway | [`91-document-application-namespace.sh`](./dev-cluster-01/deploy-assembly-webapp/91-document-application-namespace.sh) (Assembly) · [`91-document-application-namespace.sh`](./dev-cluster-01/deploy-mongo-express/91-document-application-namespace.sh) (Mongo Express) |
| **Screenshots and reports** – application screenshots and saved namespace reports | [Screenshots and As-Built Reports](#11-screenshots-and-as-built-reports) |

DEV is the worked example in this guide. QA uses the same steps and file names from `qa-cluster-02/`, with its own namespace, cluster, IP and host names (section 1). This guide covers installation and operation; the [detailed guide](./Readme-Detailed.md) explains the design.

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Prerequisites](#2-prerequisites)
3. [Contour Installation Workflow](#3-contour-installation-workflow)
4. [Add-ons and Configuration](#4-add-ons-and-configuration)
5. [Install Contour with the VCF CLI](#5-install-contour-with-the-vcf-cli)
6. [Install Contour with Scripts](#6-install-contour-with-scripts)
7. [Deploy the Applications](#7-deploy-the-applications)
8. [Verify the Deployment](#8-verify-the-deployment)
9. [Remove Contour](#9-remove-contour)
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
| cert-manager add-on | 1.20.2+vmware.1-vks.1 |
| Contour add-on | 1.33.4+vmware.1-vks.1 |
| Supervisor endpoint | `192.168.208.4` (set in the context scripts) |

| Target | Supervisor namespace | VKS cluster | Supervisor context | Workload context |
|--------|----------------------|-------------|--------------------|------------------|
| DEV | `dev-namespace` | `dev-cluster-01` | `supervisor:dev-namespace` | `dev-cluster-01:dev-cluster-01` |
| QA | `qa-namespace` | `qa-cluster-02` | `supervisor:qa-namespace` | `qa-cluster-02:qa-cluster-02` |

The lab was run twice. The Envoy LoadBalancer IP depends on the Supervisor networking and on `ENVOY_LB_IP` (section 4.3):

| Run | Supervisor networking | `ENVOY_LB_IP` | DEV Envoy IP | QA Envoy IP |
|-----|-----------------------|---------------|--------------|-------------|
| 2026-11-18 | Centralized NSX VPC | `10.55.16.102` / `10.55.16.103` | `10.55.16.102` | `10.55.16.103` |
| 2026-12-02 | Distributed NSX VPC | Empty (provider-assigned) | `192.168.208.14` | Not captured |

Add-on resources (`AddonInstall`, `AddonConfig`, `ClusterAddon`) live on the **Supervisor**. Contour, Envoy, the Gateway, TLS Secrets, HTTPRoutes and the applications live in the **VKS workload cluster**.

### 1.1. Add-on Compatibility in VKS Add-ons v3.8.0+20261021

Newer add-on releases are available in VKS Add-ons v3.8.0+20261021. This lab still uses the 1.20.2 and 1.33.4 releases above.

| Package | Support tier | Package version | v1.37 | v1.36 | v1.35 | v1.34 | v1.33 |
|---------|--------------|-----------------|-------|-------|-------|-------|-------|
| cert-manager | Product | `1.21.2+vmware.1-vks.1` | Yes | Yes | Yes | Yes | Yes |
| cert-manager | Product | `1.20.4+vmware.1-vks.1` | Yes | Yes | Yes | Yes | Yes |
| cert-manager | Product | `1.19.6+vmware.4-vks.1` | Yes | Yes | Yes | Yes | Yes |
| Contour | Ecosystem | `1.33.7+vmware.1-vks.1` | Yes | Yes | Yes | Yes | Yes |

> **Note:** These are lab values. Run `vcf addon available list` on your own Supervisor, and check the [VKS Add-ons release notes][ref-release] before you pick a release.

---

## 2. Prerequisites

| Requirement | Details |
|-------------|---------|
| VKS clusters | `dev-cluster-01` and `qa-cluster-02` running. See [Create VKS Clusters](../44-create-vks-cluster/Readme.md). |
| CLI tools | VCF CLI 9.1.1 and a compatible kubectl. See [Install VCF CLI and kubectl](../41-install-vcf-cli-kubectl/Readme.md). |
| Contexts | A `supervisor` context and a workload context per cluster. See [Create the VKS Context](../42-create-vks-context/Readme.md). |
| Shell tools | Bash, jq and `column`. Tests use curl, nslookup and OpenSSL. Certificate utilities need OpenSSL 3.3 or later. |
| Permissions | Manage add-ons in the Supervisor namespace. In the workload cluster: manage namespaces, Secrets, Deployments, Services, Gateways and HTTPRoutes. |
| Gateway API | GatewayClass, Gateway and HTTPRoute CRDs in the workload cluster (checked in section 5.6). |
| Load balancer | NSX VPC load balancing with a free IP in the external block for each cluster (section 4.3). |
| DNS | Records for the Gateway and application host names (section 4.5). |
| Certificates | The lab CA, wildcard and application certificates (section 4.6). Clients must trust the lab CA. |
| Storage | StorageClass `vsan-default-storage-policy` for the 5Gi MongoDB volume. |

> **Note:** The application namespaces use privileged Pod Security labels, and MongoDB uses sample credentials. Change both before you reuse the manifests outside a lab.

---

## 3. Contour Installation Workflow

You install the add-ons from the **Supervisor**. VKS deploys cert-manager, Contour and Envoy into the workload cluster. You then create the Gateway and deploy the applications **in the workload cluster**.

```mermaid
flowchart TB
    PREP["Prepare certificates, DNS and package values<br/>(4)"]
    subgraph SUPERVISOR["Supervisor context · supervisor:dev-namespace"]
        DISCOVER["Discover add-on releases<br/>(5.2)"]
        CM["Install cert-manager<br/>Wait for ClusterAddon Ready (5.4)"]
        CT["Install Contour with gatewayRef<br/>Wait for ClusterAddon Ready (5.5)"]
        DISCOVER --> CM --> CT
    end
    subgraph WORKLOAD["Workload context · dev-cluster-01:dev-cluster-01"]
        CHECK["Check CRDs, Contour, Envoy and IP<br/>(5.6)"]
        GW["Import wildcard TLS Secret<br/>Create GatewayClass and Gateway (5.7)"]
        APPS["Deploy Assembly and Mongo Express<br/>(7)"]
        VERIFY["Verify routes, DNS, TLS and redirects<br/>(8)"]
        CHECK --> GW --> APPS --> VERIFY
    end
    PREP --> DISCOVER
    CT --> CHECK
    classDef supervisor fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    class DISCOVER,CM,CT supervisor;
    class CHECK,GW,APPS,VERIFY workload;
```

The result is one shared ingress per cluster. Both applications use the same Envoy proxies and the same external IP. Each application has its own namespace and HTTPRoutes.

```mermaid
flowchart TB
    CLIENT["Client<br/>Application DNS name + trusted CA"] --> LB["NSX VPC LoadBalancer<br/>One Envoy IP per cluster"]
    subgraph INGRESS["tanzu-system-ingress"]
        SERVICE["Service/envoy<br/>LoadBalancer · ports 80 and 443"] --> ENVOY["Envoy · 2 replicas<br/>TLS termination"]
        CLASS["GatewayClass/contour"] -.-> CONTROL["Contour controller · 2 replicas"]
        GATEWAY["Gateway/contour-gateway<br/>Listeners + TLS Secrets"] -.-> CONTROL
        CONTROL -.-> ENVOY
    end
    LB --> SERVICE
    ENVOY --> ASVC["assembly-service :8080"] --> APODS["Assembly · 3 replicas"]
    ENVOY --> MSVC["mongo-express-service :8081"] --> MPODS["Mongo Express · 2 replicas"]
    MPODS --> DB["mongodb-service :27017<br/>MongoDB · 1 replica + 5Gi PVC"]
    AROUTE["Assembly HTTPRoutes"] -.-> CONTROL
    MROUTE["Mongo Express HTTPRoutes"] -.-> CONTROL
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef app fill:#eaf7ee,stroke:#318453,color:#153d24;
    class SERVICE,ENVOY,CLASS,CONTROL,GATEWAY,LB platform;
    class ASVC,APODS,MSVC,MPODS,DB,AROUTE,MROUTE app;
```

Solid arrows carry requests; dashed arrows carry configuration. Envoy terminates HTTPS and forwards plain HTTP to the application Services. MongoDB stays internal to the cluster.

---

## 4. Add-ons and Configuration

### 4.1. Add-ons and Dependencies

This project uses two VKS add-ons. Install them in this order. The **Depends on** column shows what each one needs.

| Order | Component | Type | Release | Script (VCF CLI / kubectl) | Namespace | Depends on | Used by |
|-------|-----------|------|---------|----------------------------|-----------|------------|---------|
| — | helm-controller | VKS system add-on, preinstalled | `1.5.4-v4.01.04-vmware.1-vks.1` | — | — | — | Not used here. Cannot be deleted (`NotAllowed`). |
| 1 | cert-manager | VKS add-on | `1.20.2+vmware.1-vks.1` | `10` / `30` | `cert-manager` | Gateway API CRDs (`enableGatewayAPI: true`) | Lab baseline, installed before Contour. No Issuer is created; the Gateway uses imported certificates. |
| 2 | Contour | VKS add-on | `1.33.4+vmware.1-vks.1` | `11` / `31` | `tanzu-system-ingress` | Gateway API CRDs, NSX VPC LoadBalancer, `gatewayRef` to `contour-gateway`, wildcard certificate | GatewayClass `contour` and Gateway `contour-gateway` for the application HTTPRoutes (section 7) |

```mermaid
flowchart TB
    CRD["Gateway API CRDs<br/>(in the VKS cluster)"]
    LB["NSX VPC LoadBalancer<br/>(4.3)"]
    CERT["Lab CA and certificates<br/>(4.6)"]
    CM["1 · cert-manager add-on<br/>scripts 10 / 30"]
    CT["2 · Contour add-on<br/>gatewayRef contour-gateway · scripts 11 / 31"]
    GW["GatewayClass contour<br/>Gateway contour-gateway (5.7)"]
    APPS["Assembly WebApp and Mongo Express<br/>HTTPRoutes (7)"]
    CRD --> CM
    CRD --> CT
    LB --> CT
    CM -.->|"installed first"| CT
    CT --> GW
    CERT --> GW
    GW --> APPS
    classDef base fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef addon fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    class CRD,LB,CERT base;
    class CM,CT addon;
    class GW,APPS workload;
```

The Contour scripts list cert-manager as a prerequisite, so install it first. The Contour `certificates.*` values cover only the internal Contour–Envoy certificates. The Gateway serves imported application certificates (section 4.6).

The values files each add-on was installed with:

| Add-on | Version | Install release | Values file | Full file |
|--------|---------|-----------------|-------------|-----------|
| cert-manager | `1.20.2+vmware.1-vks.1` | `cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1` | [`cert-manager-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-data-values.yaml) | [4.4](#44-contour-package-values) |
| Contour | `1.33.4+vmware.1-vks.1` | `contour.kubernetes.vmware.com.1.33.4-vmware.1-vks.1` | [`contour-data-values.yaml`](./dev-cluster-01/deployment-files/contour-data-values.yaml) | [4.4](#44-contour-package-values) |

The VCF CLI scripts install with `vcf addon install create <name> --addon-release-name <release> --values-config-file <file>`. The kubectl scripts put the same values into an `AddonConfig` and apply it with an `AddonInstall`: [`cert-manager-addonconfig.yaml`](./dev-cluster-01/deployment-files/cert-manager-addonconfig.yaml) · [`cert-manager-addoninstall.yaml`](./dev-cluster-01/deployment-files/cert-manager-addoninstall.yaml) · [`contour-addonconfig.yaml`](./dev-cluster-01/deployment-files/contour-addonconfig.yaml) · [`contour-addoninstall.yaml`](./dev-cluster-01/deployment-files/contour-addoninstall.yaml).

The links show the DEV files. The QA scripts write the same files to `qa-cluster-02/deployment-files/` on their first run; only the cluster name and namespace differ.

### 4.2. Script Settings

Each script holds its settings at the top of the file. Replace the lab values with your own. Keep credentials local; do not commit them.

| Setting | DEV value | Purpose |
|---------|-----------|---------|
| `CONTEXT_NAME` | `supervisor` | Supervisor context name. |
| `CLUSTER_NAMESPACE` / `CLUSTER_NAME` | `dev-namespace` / `dev-cluster-01` | Target Supervisor namespace and VKS cluster. |
| `CERT_MANAGER_RELEASE` | `cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1` | Exact cert-manager add-on release. |
| `CONTOUR_RELEASE` | `contour.kubernetes.vmware.com.1.33.4-vmware.1-vks.1` | Exact Contour add-on release. |
| `ENVOY_LB_IP` | `""` (provider-assigned) | Optional Envoy LoadBalancer IP request (section 4.3). |
| `GATEWAY_NAMESPACE` / `GATEWAY_NAME` | `tanzu-system-ingress` / `contour-gateway` | The shared Gateway. |
| `READY_TIMEOUT` | `10m` | Wait for add-ons and the Gateway. |
| `NAMESPACE` / `APP_FQDN` | Per application (table below) | Application namespace and host name. |
| `STORAGE_CLASS` | `vsan-default-storage-policy` | MongoDB volume. |

| Workload component | DEV namespace | QA namespace |
|--------------------|---------------|--------------|
| cert-manager | `cert-manager` | `cert-manager` |
| Contour, Envoy, Gateway and TLS Secrets | `tanzu-system-ingress` | `tanzu-system-ingress` |
| Assembly WebApp | `dev-assembly-contour` | `qa-assembly-contour` |
| MongoDB and Mongo Express | `dev-mongodb-contour` | `qa-mongodb-contour` |

### 4.3. Envoy LoadBalancer IP

The Contour install scripts (`11`, `31`) leave `ENVOY_LB_IP` empty, so the NSX VPC load balancer assigns the address. To get a fixed address for DNS, uncomment the line that matches your Supervisor:

| Supervisor networking | External LoadBalancer range | DEV request | QA request |
|-----------------------|-----------------------------|-------------|------------|
| [Distributed NSX VPC](../10-enable-supervisor-with-distributed-nsx-vpc/Readme.md) | `192.168.208.0/24` | `192.168.208.102` | `192.168.208.103` |
| [Centralized NSX VPC](../20-enable-supervisor-with-centralized-nsx-vpc/Readme.md) | `10.55.16.0/24` | `10.55.16.102` | `10.55.16.103` |
| [VDS networking](../30-enable-supervisor-with-vds-networking/Readme.md) | `192.168.197.30`–`192.168.197.199` | `192.168.197.102` | `192.168.197.103` |

```mermaid
flowchart LR
    START{"ENVOY_LB_IP set?"} -->|"No (default)"| AUTO["Provider assigns an IP<br/>2026-12-02: 192.168.208.14"]
    START -->|"Yes"| FIXED["Provider is asked for that IP<br/>2026-11-18: 10.55.16.102"]
    AUTO --> DNS["Point the DNS A record<br/>at the assigned IP (4.5)"]
    FIXED --> DNS
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    class START,AUTO,FIXED platform;
    class DNS workload;
```

> **Note:** `loadBalancerIP` is a request; the provider decides. Script `11` accepts an empty value. Script `31` waits for the exact `ENVOY_LB_IP`, so set it before you run `31`. Always read the assigned IP from `Service/envoy`.

### 4.4. Contour Package Values

The Contour add-on uses **static provisioning**. `gatewayRef` tells Contour which Gateway to serve. It must match the Gateway you create in section 5.7.

```yaml
contour:
  configFileContents:
    gateway:
      gatewayRef:
        name: contour-gateway
        namespace: tanzu-system-ingress
```

> **Note:** Without `gatewayRef`, the Contour and Envoy pods are healthy but the Gateway is never programmed.

| Setting | Lab value | Purpose |
|---------|-----------|---------|
| `controller.enableGatewayAPI` (cert-manager) | `true` | Enable Gateway API support in cert-manager. |
| `issuers` (cert-manager) | `[]` | No issuer; application certificates are imported. |
| `contour.replicas` | `2` | Two Contour controllers. |
| `contour.disableGRPCRoutes` | `true` | Use HTTPRoute only. |
| `contour.listenIPFamily` / `envoy.listenIPFamily` | `IPv4` | IPv4 listeners. |
| `envoy.workload.type` / `replicas` | `Deployment` / `2` | Two shared Envoy proxies. |
| `envoy.service.type` | `LoadBalancer` | External access through NSX VPC load balancing. |
| `envoy.service.loadBalancerIP` | `""` or the `ENVOY_LB_IP` value | Optional IP request (section 4.3). |
| `envoy.service.externalTrafficPolicy` | `Cluster` | Forward to Envoy pods on any node. |
| `envoy.service.loadBalancerTLSTermination` | `false` | TLS terminates in Envoy. |
| `envoy.hostNetwork` / `envoy.hostPorts.enable` | `false` / `false` | Normal pod networking. |
| `certificates.*` | CA `8760h`, leaf `720h` | Internal Contour–Envoy certificates only. |
| `namespace` | `tanzu-system-ingress` | Contour and Envoy namespace. |

See the [Contour package reference][ref-contour-package] for every value.

The files below are the exact values the DEV cluster was installed with. Section 5.3 writes the same settings with shell variables for the Gateway and the IP.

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

<details>
<summary><code>contour-data-values.yaml</code> — full file</summary>

```yaml
# --------------------------------------------------------------------------------------------------
# VCF 9.1.1 / VKS 3.7.0 / contour.kubernetes.vmware.com.1.33.4-vmware.1-vks.1
# --------------------------------------------------------------------------------------------------
# Goal:
#   - Use Kubernetes Gateway API (GatewayClass, Gateway, HTTPRoute) for HTTP/HTTPS application routing.
#   - Do NOT use traditional Kubernetes Ingress or Contour HTTPProxy resources.
#   - Deploy two Contour controller replicas and two Envoy proxy replicas.
#   - Expose Envoy through a Kubernetes LoadBalancer Service using IPv4 networking.
#   - Terminate application TLS in Envoy using certificates referenced by Gateway listeners.
#   - Retain standard logging and package-managed internal certificates for Contour/Envoy.
#
# Prerequisites (not configured by this file):
#   - Compatible Gateway API CRDs installed in the VKS workload cluster.
#   - cert-manager installed and configured if required for certificate management.
#   - Verify or create a GatewayClass using the Contour controller and supported provisioning mode.
#   - A working VKS LoadBalancer provider (NSX or Avi, as configured) and available IPv4 addresses.
#   - A Gateway and application HTTPRoutes created separately in the workload cluster.
#   - Application-facing TLS Secrets and DNS records configured separately.
# --------------------------------------------------------------------------------------------------

certificates:
  caDuration: 8760h
  caRenewBefore: 720h
  leafDuration: 720h
  leafRenewBefore: 360h

contour:
  configFileContents:
    gateway:
      gatewayRef:
        name: contour-gateway
        namespace: tanzu-system-ingress
  disableGRPCRoutes: true
  listenIPFamily: IPv4
  logLevel: info
  pspNames: vmware-system-restricted
  replicas: 2
  resources:
    contour:
      requests:
        cpu: 128m
        memory: 256Mi
  service:
    ipFamilies: []
    ipFamilyPolicy: ""
  useProxyProtocol: false

enableSupervisorServiceRbac: false

envoy:
  bootstrap:
    overloadManager:
      downstreamMaxConnections: 0
      maxHeap: 0
  hostNetwork: false
  hostPorts:
    enable: false
    http: 80
    https: 443
  listenIPFamily: IPv4
  logLevel: info
  pspNames: ""
  service:
    aws:
      LBType: classic
    disableWait: false
    externalTrafficPolicy: Cluster
    ipFamilies: []
    ipFamilyPolicy: ""
    # Request this address from the LoadBalancer provider; allocation must be verified.
    loadBalancerIP: ""
    loadBalancerTLSTermination: false
    nodePorts:
      http: 0
      https: 0
    # Exactly one 'type' field. A later type: "" would override this and could cause NodePort fallback.
    type: LoadBalancer
  terminationGracePeriodSeconds: 300
  workload:
    replicas: 2
    resources:
      envoy:
        requests:
          cpu: 128m
          memory: 256Mi
      envoyInitConfig:
        requests:
          cpu: 128m
          memory: 256Mi
      shutdownManager:
        requests:
          cpu: 10m
          memory: 16Mi
    type: Deployment

infrastructure_provider: vsphere
kubernetes_distribution: ""
kubernetes_version: 0.0.0
namespace: tanzu-system-ingress
nsLimitRange:
  defaultRequests:
    cpu: 128m
    memory: 256Mi
priorityClassName: ""
registry_secret_names:
  - contour-reg-creds
```

</details>

### 4.5. Application DNS Records

Use the same names in DNS, certificate SANs, Gateway listeners and HTTPRoutes. Each cluster needs one A record for its Envoy IP; the application names are CNAMEs to it.

| Name | DEV | QA |
|------|-----|----|
| Gateway (A record → Envoy IP) | `dev-contour-gateway.platformlab.vcf` | `qa-contour-gateway.platformlab.vcf` |
| Assembly WebApp (CNAME) | `dev-assembly-contour.platformlab.vcf` | `qa-assembly-contour.platformlab.vcf` |
| Mongo Express (CNAME) | `dev-mongo-express-contour.platformlab.vcf` | `qa-mongo-express-contour.platformlab.vcf` |

Records used in the 2026-11-18 run (fixed Centralized NSX VPC requests):

```dns
; Forward zone platformlab.vcf
dev-contour-gateway         IN A      10.55.16.102
dev-assembly-contour        IN CNAME  dev-contour-gateway.platformlab.vcf.
dev-mongo-express-contour   IN CNAME  dev-contour-gateway.platformlab.vcf.

qa-contour-gateway          IN A      10.55.16.103
qa-assembly-contour         IN CNAME  qa-contour-gateway.platformlab.vcf.
qa-mongo-express-contour    IN CNAME  qa-contour-gateway.platformlab.vcf.

; Reverse zone for 10.55.16.0/24
102  IN PTR  dev-contour-gateway.platformlab.vcf.
103  IN PTR  qa-contour-gateway.platformlab.vcf.
```

With a provider-assigned IP, update the A record after the install. In the 2026-12-02 run, `dev-contour-gateway` pointed to `192.168.208.14`.

> **Note:** Earlier DNS records used `*-assembly-gateway` and `*-mongo-express-gateway` aliases. Those names do not match the current certificates, listeners or routes. Use the `*-contour` names.

### 4.6. Application Certificates

The [`utilities/`](./utilities/) scripts create a lab CA and the server certificates. They save their files in `utilities/certificates/` and never overwrite an existing certificate.

| Script | Creates |
|--------|---------|
| [`01-create-custom-ca-cert.sh`](./utilities/01-create-custom-ca-cert.sh) | The lab CA `CA.platformlab.vcf`. Run once. |
| [`02-create-wildcard.platformlab.vcf.sh`](./utilities/02-create-wildcard.platformlab.vcf.sh) | `*.platformlab.vcf` wildcard certificate. |
| [`03-create-dev-assembly-contour.platformlab.vcf.sh`](./utilities/03-create-dev-assembly-contour.platformlab.vcf.sh) | DEV Assembly WebApp certificate. |
| [`04-create-dev-mongo-express-contour.platformlab.vcf.sh`](./utilities/04-create-dev-mongo-express-contour.platformlab.vcf.sh) | DEV Mongo Express certificate. |
| [`05-create-qa-assembly-contour.platformlab.vcf.sh`](./utilities/05-create-qa-assembly-contour.platformlab.vcf.sh) | QA Assembly WebApp certificate. |
| [`06-create-qa-mongo-express-contour.platformlab.vcf.sh`](./utilities/06-create-qa-mongo-express-contour.platformlab.vcf.sh) | QA Mongo Express certificate. |

```bash
# Create the CA once, then the wildcard and DEV application certificates
bash utilities/01-create-custom-ca-cert.sh
bash utilities/02-create-wildcard.platformlab.vcf.sh
bash utilities/03-create-dev-assembly-contour.platformlab.vcf.sh
bash utilities/04-create-dev-mongo-express-contour.platformlab.vcf.sh
```

Each script that imports a certificate reads the full chain `<name>.cer.plusCA` and the private key with the same base name from **its own** `certificates/` folder. Copy the files there first.

| Operation | Folder | Certificates needed |
|-----------|--------|---------------------|
| Install Contour (section 5 or 6) | [`dev-cluster-01/certificates/`](./dev-cluster-01/certificates/) | `wildcard.platformlab.vcf` |
| Switch TLS from the Assembly folder | [`deploy-assembly-webapp/certificates/`](./dev-cluster-01/deploy-assembly-webapp/certificates/) | Wildcard, or **both** application certificates |
| Switch TLS from the Mongo Express folder | [`deploy-mongo-express/certificates/`](./dev-cluster-01/deploy-mongo-express/certificates/) | Wildcard, or **both** application certificates |

The TLS Secrets are created in `tanzu-system-ingress`, next to the Gateway. Keep private keys out of version control.

---

## 5. Install Contour with the VCF CLI

These steps install cert-manager and Contour on `dev-cluster-01` and create the shared Gateway. Run them in one Bash session. For QA, use the QA values from section 1.

### 5.1. Select the Supervisor Context

```bash
# Work from the DEV folder
cd dev-cluster-01

# Lab settings
CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01
CERT_MANAGER_RELEASE=cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1
CONTOUR_RELEASE=contour.kubernetes.vmware.com.1.33.4-vmware.1-vks.1
ENVOY_LB_IP=""                      # empty = provider-assigned (section 4.3)
GATEWAY_NAME=contour-gateway
GATEWAY_NAMESPACE=tanzu-system-ingress
READY_TIMEOUT=10m
DEPLOYMENT_FILES=$(pwd)/deployment-files
CERTIFICATES_DIR=$(pwd)/certificates
mkdir -p "${DEPLOYMENT_FILES}"

# Refresh the Supervisor login and select the namespace context
vcf context refresh ${CONTEXT_NAME}
vcf context use ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}
kubectl config use-context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}
```

**Check:** The current context is `supervisor:dev-namespace`. If it does not exist, run [`01-create-supervisor-context.sh`](./dev-cluster-01/01-create-supervisor-context.sh) first.

### 5.2. Discover the Add-on Releases

```bash
# List add-ons already installed on the cluster
vcf addon install list --cluster-name ${CLUSTER_NAME}
```

```text
  ADDONNAME        NAMESPACE      ADDONRELEASENAME                                                     PAUSED  READY  DELETE/UPGRADE
  helm-controller  dev-namespace  helm-controller.kubernetes.vmware.com.1.5.4-v4.01.04-vmware.1-vks.1  false   True   NotAllowed
```

```bash
# List every add-on the Supervisor offers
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
# List the cert-manager and Contour releases
vcf addon available list cert-manager
vcf addon available list contour
```

```text
  NAMESPACE                 ADDONNAME     VERSION                ADDON-RELEASE-NAME                                        PACKAGE
  vmware-system-vks-public  cert-manager  1.19.4+vmware.2-vks.1  cert-manager.kubernetes.vmware.com.1.19.4-vmware.2-vks.1  cert-manager.kubernetes.vmware.com/1.19.4+vmware.2-vks.1
  vmware-system-vks-public  cert-manager  1.20.2+vmware.1-vks.1  cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1  cert-manager.kubernetes.vmware.com/1.20.2+vmware.1-vks.1

  NAMESPACE                 ADDONNAME  VERSION                ADDON-RELEASE-NAME                                   PACKAGE
  vmware-system-vks-public  contour    1.33.4+vmware.1-vks.1  contour.kubernetes.vmware.com.1.33.4-vmware.1-vks.1  contour.kubernetes.vmware.com/1.33.4+vmware.1-vks.1
```

```bash
# Export the default values of the selected releases, for comparison
vcf addon available-releases get ${CERT_MANAGER_RELEASE} \
  --values-config-file-output "${DEPLOYMENT_FILES}/cert-manager-default-data-values.yaml"
vcf addon available-releases get ${CONTOUR_RELEASE} \
  --values-config-file-output "${DEPLOYMENT_FILES}/contour-default-data-values.yaml"
```

**Check:** Both release names exist. The defaults are saved as [`cert-manager-default-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-default-data-values.yaml) and [`contour-default-data-values.yaml`](./dev-cluster-01/deployment-files/contour-default-data-values.yaml).

### 5.3. Write the Package Values

The cert-manager values enable Gateway API support and leave the issuers empty:

```bash
# Write the cert-manager values
cat << 'EOF' > "${DEPLOYMENT_FILES}/cert-manager-data-values.yaml"
certManager:
  pspNames:
    - vmware-system-privileged
controller:
  enableGatewayAPI: true
  enableGatewayAPIListenerSet: false
deploymentMode:
  resources:
    requests:
      cpu: 10m
      memory: 64Mi
issuers: []
kubernetes_distribution: ""
kubernetes_version: ""
namespace: cert-manager
nsLimitRange:
  defaultRequests:
    cpu: 10m
    memory: 64Mi
priorityClassName: ""
EOF
```

The Contour values set `gatewayRef`, two controllers, two Envoy proxies and the optional IP request:

```bash
# Write the Contour values
cat << EOF > "${DEPLOYMENT_FILES}/contour-data-values.yaml"
certificates:
  caDuration: 8760h
  caRenewBefore: 720h
  leafDuration: 720h
  leafRenewBefore: 360h

contour:
  configFileContents:
    gateway:
      gatewayRef:
        name: ${GATEWAY_NAME}
        namespace: ${GATEWAY_NAMESPACE}
  disableGRPCRoutes: true
  listenIPFamily: IPv4
  logLevel: info
  pspNames: vmware-system-restricted
  replicas: 2
  resources:
    contour:
      requests:
        cpu: 128m
        memory: 256Mi
  service:
    ipFamilies: []
    ipFamilyPolicy: ""
  useProxyProtocol: false

enableSupervisorServiceRbac: false

envoy:
  bootstrap:
    overloadManager:
      downstreamMaxConnections: 0
      maxHeap: 0
  hostNetwork: false
  hostPorts:
    enable: false
    http: 80
    https: 443
  listenIPFamily: IPv4
  logLevel: info
  pspNames: ""
  service:
    aws:
      LBType: classic
    disableWait: false
    externalTrafficPolicy: Cluster
    ipFamilies: []
    ipFamilyPolicy: ""
    loadBalancerIP: "${ENVOY_LB_IP}"
    loadBalancerTLSTermination: false
    nodePorts:
      http: 0
      https: 0
    type: LoadBalancer
  terminationGracePeriodSeconds: 300
  workload:
    replicas: 2
    resources:
      envoy:
        requests:
          cpu: 128m
          memory: 256Mi
      envoyInitConfig:
        requests:
          cpu: 128m
          memory: 256Mi
      shutdownManager:
        requests:
          cpu: 10m
          memory: 16Mi
    type: Deployment

infrastructure_provider: vsphere
kubernetes_distribution: ""
kubernetes_version: 0.0.0
namespace: tanzu-system-ingress
nsLimitRange:
  defaultRequests:
    cpu: 128m
    memory: 256Mi
priorityClassName: ""
registry_secret_names:
  - contour-reg-creds
EOF
```

**Check:** The files match [`cert-manager-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-data-values.yaml) and [`contour-data-values.yaml`](./dev-cluster-01/deployment-files/contour-data-values.yaml).

### 5.4. Install cert-manager

```bash
# Install cert-manager from the Supervisor context
kubectl config use-context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}
vcf addon install create cert-manager \
  --cluster-name ${CLUSTER_NAME} --namespace ${CLUSTER_NAMESPACE} \
  --addon-release-name ${CERT_MANAGER_RELEASE} \
  --values-config-file "${DEPLOYMENT_FILES}/cert-manager-data-values.yaml" --yes

# Wait for the ClusterAddon to exist, then to be Ready
kubectl wait clusteraddon/${CLUSTER_NAME}-cert-manager -n ${CLUSTER_NAMESPACE} \
  --for=create --timeout=${READY_TIMEOUT}
kubectl wait clusteraddon/${CLUSTER_NAME}-cert-manager -n ${CLUSTER_NAMESPACE} \
  --for=condition=Ready --timeout=${READY_TIMEOUT}

# Show the installed add-ons
vcf addon install list --cluster-name ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE}
```

```text
  ADDONNAME        NAMESPACE      ADDONRELEASENAME                                                     PAUSED  READY  DELETE/UPGRADE
  cert-manager     dev-namespace  cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1             false   True   Allowed
  helm-controller  dev-namespace  helm-controller.kubernetes.vmware.com.1.5.4-v4.01.04-vmware.1-vks.1  false   True   NotAllowed
```

```bash
# Check cert-manager in the workload cluster
vcf context refresh ${CLUSTER_NAME}
vcf context use ${CLUSTER_NAME}:${CLUSTER_NAME}
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}
kubectl get all -n cert-manager
```

```text
NAME                                           READY   STATUS    RESTARTS   AGE
pod/cert-manager-bbd7cbf87-c485c               1/1     Running   0          2m58s
pod/cert-manager-cainjector-7d8fbc48cf-584tz   1/1     Running   0          2m58s
pod/cert-manager-webhook-7dc4b456cc-n4m7l      1/1     Running   0          2m58s

NAME                              TYPE        CLUSTER-IP       EXTERNAL-IP   PORT(S)            AGE
service/cert-manager              ClusterIP   10.111.187.154   <none>        9402/TCP           2m58s
service/cert-manager-cainjector   ClusterIP   10.102.52.181    <none>        9402/TCP           2m58s
service/cert-manager-webhook      ClusterIP   10.96.116.195    <none>        443/TCP,9402/TCP   2m58s

NAME                                      READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/cert-manager              1/1     1            1           2m58s
deployment.apps/cert-manager-cainjector   1/1     1            1           2m58s
deployment.apps/cert-manager-webhook      1/1     1            1           2m58s

NAME                                                 DESIRED   CURRENT   READY   AGE
replicaset.apps/cert-manager-bbd7cbf87               1         1         1       2m58s
replicaset.apps/cert-manager-cainjector-7d8fbc48cf   1         1         1       2m58s
replicaset.apps/cert-manager-webhook-7dc4b456cc      1         1         1       2m58s
```

**Check:** cert-manager is `READY True` on the Supervisor, and its three Deployments are `1/1` in the workload cluster.

### 5.5. Install Contour

```bash
# Return to the Supervisor context and install Contour
vcf context use ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}
kubectl config use-context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}
vcf addon install create contour \
  --cluster-name ${CLUSTER_NAME} --namespace ${CLUSTER_NAMESPACE} \
  --addon-release-name ${CONTOUR_RELEASE} \
  --values-config-file "${DEPLOYMENT_FILES}/contour-data-values.yaml" --yes

# Wait for the ClusterAddon to exist, then to be Ready
kubectl wait clusteraddon/${CLUSTER_NAME}-contour -n ${CLUSTER_NAMESPACE} \
  --for=create --timeout=${READY_TIMEOUT}
kubectl wait clusteraddon/${CLUSTER_NAME}-contour -n ${CLUSTER_NAMESPACE} \
  --for=condition=Ready --timeout=${READY_TIMEOUT}

# Show the installed add-ons
vcf addon install list --cluster-name ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE}
```

```text
  ADDONNAME        NAMESPACE      ADDONRELEASENAME                                                     PAUSED  READY  DELETE/UPGRADE
  cert-manager     dev-namespace  cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1             false   True   Allowed
  contour          dev-namespace  contour.kubernetes.vmware.com.1.33.4-vmware.1-vks.1                  false   True   Allowed
  helm-controller  dev-namespace  helm-controller.kubernetes.vmware.com.1.5.4-v4.01.04-vmware.1-vks.1  false   True   NotAllowed
```

**Check:** Both cert-manager and Contour are `READY True`.

### 5.6. Verify Gateway API, Contour and Envoy

```bash
# Switch to the workload cluster
vcf context refresh ${CLUSTER_NAME}
vcf context use ${CLUSTER_NAME}:${CLUSTER_NAME}
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

# Check the Gateway API CRDs
kubectl get crd gateways.gateway.networking.k8s.io
kubectl get crd gatewayclasses.gateway.networking.k8s.io
kubectl get crd httproutes.gateway.networking.k8s.io

# Check for an existing GatewayClass
kubectl get gatewayclass

# Wait for the Envoy LoadBalancer IP, then show Contour and Envoy
kubectl wait service/envoy -n ${GATEWAY_NAMESPACE} \
  --for=jsonpath='{.status.loadBalancer.ingress[0].ip}' --timeout=${READY_TIMEOUT}
kubectl get service -n ${GATEWAY_NAMESPACE}
kubectl get pods -n ${GATEWAY_NAMESPACE}
```

Output from the Centralized NSX VPC run, with `ENVOY_LB_IP=10.55.16.102`:

```text
NAME                                 CREATED AT
gateways.gateway.networking.k8s.io   2026-11-15T22:24:16Z

NAME      CONTROLLER                             ACCEPTED   AGE
contour   projectcontour.io/gateway-controller   Unknown    4m21s

NAME      TYPE           CLUSTER-IP      EXTERNAL-IP    PORT(S)                      AGE
contour   ClusterIP      10.107.101.60   <none>         8001/TCP                     9m58s
envoy     LoadBalancer   10.100.114.28   10.55.16.102   80:31655/TCP,443:32559/TCP   9m58s

NAME                       READY   STATUS    RESTARTS   AGE
contour-7fb6f47d78-6zzbz   1/1     Running   0          10m
contour-7fb6f47d78-pdd5d   1/1     Running   0          10m
envoy-dd74d884b-fds4s      2/2     Running   0          10m
envoy-dd74d884b-hkt8g      2/2     Running   0          10m
```

**Check:** The three CRDs exist. `Service/envoy` has an external IP. There are two Contour pods and two Envoy pods (`2/2` is containers per pod, not replicas). Healthy pods alone do not prove the Gateway works; that comes next.

### 5.7. Create the Shared Gateway

```bash
# Import the wildcard certificate as a TLS Secret next to the Gateway
kubectl create namespace ${GATEWAY_NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret tls platformlab-wildcard-tls \
  --cert="${CERTIFICATES_DIR}/wildcard.platformlab.vcf.cer.plusCA" \
  --key="${CERTIFICATES_DIR}/wildcard.platformlab.vcf.key" \
  --namespace=${GATEWAY_NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -
```

```bash
# Write the GatewayClass and the Gateway (HTTP :80, HTTPS :443 with wildcard TLS)
cat << EOF > "${DEPLOYMENT_FILES}/${GATEWAY_NAME}-resource.yaml"
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata:
  name: contour
spec:
  controllerName: projectcontour.io/gateway-controller
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: ${GATEWAY_NAME}
  namespace: ${GATEWAY_NAMESPACE}
spec:
  gatewayClassName: contour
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
          - group: ""
            kind: Secret
            name: platformlab-wildcard-tls
      allowedRoutes:
        namespaces:
          from: All
EOF

# Apply it and wait for the Gateway to be programmed
kubectl apply -f "${DEPLOYMENT_FILES}/${GATEWAY_NAME}-resource.yaml"
kubectl wait gateway/${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
  --for=condition=Programmed --timeout=${READY_TIMEOUT}
```

The saved manifest is [`contour-gateway-resource.yaml`](./dev-cluster-01/deployment-files/contour-gateway-resource.yaml). `GatewayClass` is cluster-scoped: if one already exists, check that it uses `projectcontour.io/gateway-controller` before you change it.

```bash
# Check the GatewayClass, the Gateway and the Contour and Envoy resources
kubectl get gatewayclass
kubectl get gateways -A
kubectl get deployments,pods,services -n ${GATEWAY_NAMESPACE}
```

Output from the 2026-12-02 run (Distributed NSX VPC, provider-assigned IP):

```text
NAME      CONTROLLER                             ACCEPTED   AGE
contour   projectcontour.io/gateway-controller   Unknown    4m24s

NAMESPACE              NAME              CLASS     ADDRESS          PROGRAMMED   AGE
tanzu-system-ingress   contour-gateway   contour   192.168.208.14   True         4m24s

NAME                      READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/contour   2/2     2            2           4m52s
deployment.apps/envoy     2/2     2            2           4m52s

NAME                          READY   STATUS    RESTARTS   AGE
pod/contour-684d46549-m8kcw   1/1     Running   0          4m52s
pod/contour-684d46549-x84bc   1/1     Running   0          4m52s
pod/envoy-6c58dcf765-9skhj    2/2     Running   0          4m52s
pod/envoy-6c58dcf765-l5tr7    2/2     Running   0          4m52s

NAME              TYPE           CLUSTER-IP      EXTERNAL-IP      PORT(S)                      AGE
service/contour   ClusterIP      10.103.126.83   <none>           8001/TCP                     4m52s
service/envoy     LoadBalancer   10.109.16.85    192.168.208.14   80:32109/TCP,443:30650/TCP   4m52s
```

**Check:** `contour-gateway` is `PROGRAMMED True` and its address is the Envoy LoadBalancer IP. The GatewayClass shows `ACCEPTED Unknown` in every run; judge the Gateway, not the class. Next, deploy the applications (section 7).

> **Note:** A Gateway whose name or namespace does not match `gatewayRef` stays `Unknown`, even with healthy pods.

---

## 6. Install Contour with Scripts

The scripts run the same steps as section 5. Each one works from its own folder and writes its files to `deployment-files/`.

```bash
# Enter the DEV folder (use qa-cluster-02 for QA) and create the contexts
cd dev-cluster-01
bash ./01-create-supervisor-context.sh
bash ./02-create-vks-cluster-context.sh
```

Then choose **one** method:

| Step | VCF CLI | kubectl |
|------|---------|---------|
| 1. Install cert-manager and wait | [`10-install-cert-manager-addon-vcf-cli.sh`](./dev-cluster-01/10-install-cert-manager-addon-vcf-cli.sh) | [`30-install-cert-manager-addon-kubectl.sh`](./dev-cluster-01/30-install-cert-manager-addon-kubectl.sh) |
| 2. Install Contour, import wildcard TLS, create the Gateway | [`11-install-contour-addon-vcf-cli.sh`](./dev-cluster-01/11-install-contour-addon-vcf-cli.sh) | [`31-install-contour-addon-kubectl.sh`](./dev-cluster-01/31-install-contour-addon-kubectl.sh) |
| Run as | `bash ./10-install-cert-manager-addon-vcf-cli.sh`<br>`bash ./11-install-contour-addon-vcf-cli.sh` | `bash ./30-install-cert-manager-addon-kubectl.sh`<br>`bash ./31-install-contour-addon-kubectl.sh` |

What the scripts do:

- **VCF CLI scripts** export the package defaults, write the values, run `vcf addon install create` and wait for `Ready`. If the add-on already exists, they run `vcf addon install update` with the new values instead.
- **kubectl scripts** write and apply `AddonConfig` and `AddonInstall` resources on the Supervisor, then wait for `Ready`.
- **Contour scripts** (`11`, `31`) also wait for the Envoy IP, import `platformlab-wildcard-tls`, apply the GatewayClass and Gateway, wait for `Programmed`, and print the requested and assigned IPs.

| Generated file | Written by |
|----------------|------------|
| [`cert-manager-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-data-values.yaml) · [`cert-manager-default-data-values.yaml`](./dev-cluster-01/deployment-files/cert-manager-default-data-values.yaml) | `10`, `30` |
| [`contour-data-values.yaml`](./dev-cluster-01/deployment-files/contour-data-values.yaml) · [`contour-default-data-values.yaml`](./dev-cluster-01/deployment-files/contour-default-data-values.yaml) | `11`, `31` |
| [`cert-manager-addonconfig.yaml`](./dev-cluster-01/deployment-files/cert-manager-addonconfig.yaml) · [`cert-manager-addoninstall.yaml`](./dev-cluster-01/deployment-files/cert-manager-addoninstall.yaml) | `30` |
| [`contour-addonconfig.yaml`](./dev-cluster-01/deployment-files/contour-addonconfig.yaml) · [`contour-addoninstall.yaml`](./dev-cluster-01/deployment-files/contour-addoninstall.yaml) | `31` |
| [`contour-gateway-resource.yaml`](./dev-cluster-01/deployment-files/contour-gateway-resource.yaml) | `11`, `31` |

The saved `contour-addonconfig.yaml` is from the 2026-11-18 kubectl run and still requests `10.55.16.102`. The next run of `31` overwrites it.

> **Note:** The kubectl scripts (`30`, `31`) stop on the first error. The VCF CLI scripts (`10`, `11`) have `set -eo pipefail` commented out, so they continue after a failed wait. Read the output and check the conditions in section 8.1 before you continue.

---

## 7. Deploy the Applications

### 7.1. Deploy Assembly WebApp and Mongo Express

The application scripts create workloads, Services and HTTPRoutes that attach to the existing `contour-gateway`. They do not create Gateways.

```bash
# From dev-cluster-01: deploy Assembly WebApp
bash ./deploy-assembly-webapp/01-create-vks-cluster-context.sh
bash ./deploy-assembly-webapp/02-deploy-assembly-webapp-static-gateway.sh

# Deploy MongoDB and Mongo Express
bash ./deploy-mongo-express/01-create-vks-cluster-context.sh
bash ./deploy-mongo-express/02-deploy-mongo-express-static-gateway.sh
```

| Script | What it deploys |
|--------|-----------------|
| [`02-deploy-assembly-webapp-static-gateway.sh`](./dev-cluster-01/deploy-assembly-webapp/02-deploy-assembly-webapp-static-gateway.sh) | Namespace `dev-assembly-contour`, 3 Assembly replicas, `assembly-service:8080`, an HTTPS route and an HTTP-to-HTTPS redirect route. Routes select the listeners by name (`sectionName: https` / `http`). |
| [`02-deploy-mongo-express-static-gateway.sh`](./dev-cluster-01/deploy-mongo-express/02-deploy-mongo-express-static-gateway.sh) | Namespace `dev-mongodb-contour`, sample credentials, a 5Gi PVC, 1 MongoDB and 2 Mongo Express replicas, internal Services, an HTTPS route and a redirect route. Routes select the listeners by port (`443` / `80`). |

| Generated manifest | Assembly WebApp | Mongo Express |
|--------------------|-----------------|---------------|
| Namespace | [`11-dev-assembly-contour-namespace.yaml`](./dev-cluster-01/deploy-assembly-webapp/deployment-files/11-dev-assembly-contour-namespace.yaml) | [`11-dev-mongodb-contour-namespace.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/11-dev-mongodb-contour-namespace.yaml) |
| Credentials | — | [`12-dev-mongodb-contour-secret.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/12-dev-mongodb-contour-secret.yaml) |
| Storage | — | [`13-dev-mongodb-contour-pvc.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/13-dev-mongodb-contour-pvc.yaml) |
| Workloads and Services | [`12-dev-assembly-contour-deployment.yaml`](./dev-cluster-01/deploy-assembly-webapp/deployment-files/12-dev-assembly-contour-deployment.yaml) | [`14-dev-mongodb-contour-deployment.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/14-dev-mongodb-contour-deployment.yaml) · [`15-dev-mongodb-contour-mongoexpress-deployment.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/15-dev-mongodb-contour-mongoexpress-deployment.yaml) |
| HTTPRoutes | [`13-dev-assembly-contour-httproute.yaml`](./dev-cluster-01/deploy-assembly-webapp/deployment-files/13-dev-assembly-contour-httproute.yaml) | [`16-dev-mongodb-contour-httproute.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/16-dev-mongodb-contour-httproute.yaml) |
| Last Gateway written by a TLS switch | [`contour-gateway-resource.yaml`](./dev-cluster-01/deploy-assembly-webapp/deployment-files/contour-gateway-resource.yaml) | [`contour-gateway-resource.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/contour-gateway-resource.yaml) |

Workloads and endpoints from the 2026-12-02 reports:

```text
NAME                                  READY   UP-TO-DATE   AVAILABLE   CONTAINERS        IMAGES
deployment.apps/assembly-deployment   3/3     3            3           assembly-webapp   jmnicolescu/assembly-webapp:latest

NAME                                       READY   UP-TO-DATE   AVAILABLE   CONTAINERS      IMAGES
deployment.apps/mongo-express-deployment   2/2     2            2           mongo-express   mongo-express:1.0.2
deployment.apps/mongodb-deployment         1/1     1            1           mongodb         mongo:8.0

NAME                          ADDRESSTYPE   PORTS   ENDPOINTS
assembly-service-24npr        IPv4          8080    10.95.5.10,10.95.4.7,10.95.3.10
mongo-express-service-qgvdq   IPv4          8081    10.95.5.12,10.95.4.8
mongodb-service-mj5ts         IPv4          27017   10.95.5.11
```

**Check:** Both scripts wait for the rollouts and the Gateway, then print curl commands for you to run. Printed commands are not test results; run the checks in section 8.

### 7.2. Switch the TLS Mode

The Gateway serves HTTPS in one of two modes. Both keep the same Gateway, Envoy proxies and external IP.

| Mode | Script | Listeners | TLS Secrets |
|------|--------|-----------|-------------|
| **Wildcard** (default after install) | [`10-switch-to-wildcard-certificate.sh`](./dev-cluster-01/deploy-assembly-webapp/10-switch-to-wildcard-certificate.sh) | `http`, `https` | `platformlab-wildcard-tls` |
| **Individual** | [`11-switch-to-individual-certificates.sh`](./dev-cluster-01/deploy-assembly-webapp/11-switch-to-individual-certificates.sh) | `http`, `http-mongo-express`, `https`, `https-mongo-express` | `assembly-tls`, `mongo-express-tls` |

```mermaid
flowchart LR
    WILD["Wildcard mode<br/>2 listeners · platformlab-wildcard-tls"]
    IND["Individual mode<br/>4 listeners · assembly-tls + mongo-express-tls"]
    WILD -->|"11-switch-to-individual-certificates.sh"| IND
    IND -->|"10-switch-to-wildcard-certificate.sh"| WILD
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    class WILD,IND platform;
```

```bash
# From dev-cluster-01: save the current Gateway and routes first
kubectl config use-context dev-cluster-01:dev-cluster-01
kubectl get gateway contour-gateway -n tanzu-system-ingress -o yaml > gateway-before-tls-switch.yaml
kubectl get httproute -n dev-assembly-contour -o yaml > assembly-routes-before-tls-switch.yaml
kubectl get httproute -n dev-mongodb-contour -o yaml > mongo-routes-before-tls-switch.yaml

# Switch to individual certificates, or back to the wildcard
bash ./deploy-assembly-webapp/11-switch-to-individual-certificates.sh
bash ./deploy-assembly-webapp/10-switch-to-wildcard-certificate.sh
```

Each switch script imports its TLS Secrets, writes a complete Gateway manifest to its own `deployment-files/contour-gateway-resource.yaml` and runs `kubectl replace`. It does not change the HTTPRoutes.

> **Note:** A switch changes TLS for **both** applications, because they share the Gateway. The same scripts also exist in [`deploy-mongo-express/`](./dev-cluster-01/deploy-mongo-express/); run one copy, not both.

| Route | Parent selection | Wildcard mode | Individual mode |
|-------|------------------|---------------|-----------------|
| Assembly HTTPS | `sectionName: https` | `https` (wildcard) | `https` (Assembly) |
| Assembly redirect | `sectionName: http` | `http` (all hosts) | `http` (Assembly) |
| Mongo Express HTTPS | `port: 443` | `https` (wildcard) | `https-mongo-express` (by host name) |
| Mongo Express redirect | `port: 80` | `http` (all hosts) | `http-mongo-express` (by host name) |

### 7.3. TLS Switch Output

The switch scripts print a listener summary right after `kubectl replace`. **Pending** means the controller has not reported conditions for the new Gateway generation yet.

#### 7.3.1. DEV — Individual Certificates (Script 11)

```text
+--------------------------------------------------------------------------------------------------------------------------------------------------------+
| Gateway listener summary: tanzu-system-ingress/contour-gateway                                                                                         |
+--------------------------------------------------------------------------------------------------------------------------------------------------------+

LISTENER             PROTOCOL  PORT  HOSTNAME                                   CERTIFICATE_SECRET                      ACCEPTED  PROGRAMMED  RESOLVED_REFS
http                 HTTP      80    dev-assembly-contour.platformlab.vcf       -                                       True      True        True
http-mongo-express   HTTP      80    dev-mongo-express-contour.platformlab.vcf  -                                       True      True        True
https                HTTPS     443   dev-assembly-contour.platformlab.vcf       tanzu-system-ingress/assembly-tls       True      True        True
https-mongo-express  HTTPS     443   dev-mongo-express-contour.platformlab.vcf  tanzu-system-ingress/mongo-express-tls  True      True        True
Pending means the controller has not reported a condition for the current Gateway generation.
This table shows Gateway configuration and status; use script 91 for certificate details and HTTPRoute status.
```

#### 7.3.2. DEV — Wildcard Certificate (Script 10)

```text
+--------------------------------------------------------------------------------------------------------------------------------------------------------+
| Gateway listener summary: tanzu-system-ingress/contour-gateway                                                                                         |
+--------------------------------------------------------------------------------------------------------------------------------------------------------+

LISTENER  PROTOCOL  PORT  HOSTNAME           CERTIFICATE_SECRET                             ACCEPTED  PROGRAMMED  RESOLVED_REFS
http      HTTP      80    All                -                                              True      True        True
https     HTTPS     443   *.platformlab.vcf  tanzu-system-ingress/platformlab-wildcard-tls  True      True        True
Pending means the controller has not reported a condition for the current Gateway generation.
This table shows Gateway configuration and status; use script 91 for certificate details and HTTPRoute status.
```

#### 7.3.3. QA — Individual Certificates (Script 11)

```text
+--------------------------------------------------------------------------------------------------------------------------------------------------------+
| Gateway listener summary: tanzu-system-ingress/contour-gateway                                                                                         |
+--------------------------------------------------------------------------------------------------------------------------------------------------------+

LISTENER             PROTOCOL  PORT  HOSTNAME                                  CERTIFICATE_SECRET                      ACCEPTED  PROGRAMMED  RESOLVED_REFS
http                 HTTP      80    qa-assembly-contour.platformlab.vcf       -                                       True      True        True
http-mongo-express   HTTP      80    qa-mongo-express-contour.platformlab.vcf  -                                       True      True        True
https                HTTPS     443   qa-assembly-contour.platformlab.vcf       tanzu-system-ingress/assembly-tls       True      True        True
https-mongo-express  HTTPS     443   qa-mongo-express-contour.platformlab.vcf  tanzu-system-ingress/mongo-express-tls  True      True        True
```

#### 7.3.4. QA — Wildcard Certificate (Script 10)

```text
+--------------------------------------------------------------------------------------------------------------------------------------------------------+
| Gateway listener summary: tanzu-system-ingress/contour-gateway                                                                                         |
+--------------------------------------------------------------------------------------------------------------------------------------------------------+

LISTENER  PROTOCOL  PORT  HOSTNAME           CERTIFICATE_SECRET                             ACCEPTED  PROGRAMMED  RESOLVED_REFS
http      HTTP      80    All                -                                              True      True        True
https     HTTPS     443   *.platformlab.vcf  tanzu-system-ingress/platformlab-wildcard-tls  True      True        True
```

#### 7.3.5. Read the Listener Summary

| Column or value | Meaning |
|-----------------|---------|
| `HOSTNAME: All` | No host name limit on the listener. The HTTPRoutes still match host names. |
| `CERTIFICATE_SECRET` | The HTTPS listener's `namespace/Secret`. `-` means a plain HTTP listener. |
| `ACCEPTED=True` | Contour accepts the listener. |
| `PROGRAMMED=True` | Contour has programmed the listener into Envoy. |
| `RESOLVED_REFS=True` | The listener's references, such as its TLS Secret, resolve. |

**Check:** Every listener shows `True` in all three columns, in both modes and both clusters. Individual mode uses four listeners on only two ports (80 and 443). The listener summary does not show route status, DNS or certificate trust; check those in section 8.2.

---

## 8. Verify the Deployment

### 8.1. Installation Checks

| Check | Expected |
|-------|----------|
| Supervisor ClusterAddons `cert-manager` and `contour` | `Ready=True` |
| cert-manager Deployments | `1/1` each |
| Contour and Envoy Deployments | `2/2` each |
| GatewayClass `contour` | Uses `projectcontour.io/gateway-controller` |
| Gateway `contour-gateway` | `Accepted=True` and `Programmed=True`, address = Envoy IP |
| Gateway listeners | `Accepted`, `Programmed` and `ResolvedRefs` all `True` |
| `Service/envoy` | An external IP; equal to `ENVOY_LB_IP` when one was requested |

> **Note:** The reports show the GatewayClass as `ACCEPTED Unknown` even while the Gateway is `Programmed=True`. Judge the deployment by the Gateway, listener and route conditions.

### 8.2. Application Checks

```bash
# Show the Gateway, the routes and the backends
kubectl config use-context dev-cluster-01:dev-cluster-01
kubectl get gateway -A -o wide
kubectl get httproutes -n dev-assembly-contour -o yaml
kubectl get httproutes -n dev-mongodb-contour -o yaml
kubectl get endpointslices -n dev-assembly-contour
kubectl get endpointslices -n dev-mongodb-contour
kubectl get pvc -n dev-mongodb-contour
```

| Check | Expected |
|-------|----------|
| Every HTTPS and redirect HTTPRoute parent | `Accepted=True` and `ResolvedRefs=True` |
| Replicas | Assembly `3/3`, Mongo Express `2/2`, MongoDB `1/1` |
| Storage and endpoints | MongoDB PVC `Bound`; every Service has ready endpoints |
| DNS | Both application names resolve to the Envoy IP |
| HTTPS | Trusted request succeeds; SNI returns the expected certificate |
| HTTP | Returns `301` to HTTPS |

> **Note:** In every saved **wildcard** report (2026-11-18 and 2026-12-02, both applications), the HTTP redirect route was **rejected** with `Accepted=False`, reason `NoMatchingListenerHostname`. In every **individual** report, all routes were accepted. Check the redirect route after every switch to wildcard mode. The reports do not show the cause.

Redirect route status from the 2026-12-02 wildcard report:

```text
  status:
    parents:
    - conditions:
      - lastTransitionTime: "2026-12-02T18:33:50Z"
        message: No intersecting hostnames were found between the listener and the
          route.
        observedGeneration: 1
        reason: NoMatchingListenerHostname
        status: "False"
        type: Accepted
      - lastTransitionTime: "2026-12-02T18:33:50Z"
        message: References resolved
        observedGeneration: 1
        reason: ResolvedRefs
        status: "True"
        type: ResolvedRefs
      controllerName: projectcontour.io/gateway-controller
      parentRef:
        group: gateway.networking.k8s.io
        kind: Gateway
        name: contour-gateway
        namespace: tanzu-system-ingress
        sectionName: http
```

### 8.3. HTTPS and SNI Tests

```bash
# From dev-cluster-01: get the assigned Envoy IP
LB_IP=$(kubectl get svc envoy -n tanzu-system-ingress -o jsonpath='{.status.loadBalancer.ingress[0].ip}')

# Check DNS
nslookup dev-assembly-contour.platformlab.vcf
nslookup dev-mongo-express-contour.platformlab.vcf

# HTTPS with the lab CA (--resolve skips DNS but keeps the host name for SNI)
curl --cacert ../utilities/certificates/ca_platformlab_vcf.crt \
  --resolve dev-assembly-contour.platformlab.vcf:443:${LB_IP} \
  https://dev-assembly-contour.platformlab.vcf/
curl --cacert ../utilities/certificates/ca_platformlab_vcf.crt \
  --resolve dev-mongo-express-contour.platformlab.vcf:443:${LB_IP} \
  https://dev-mongo-express-contour.platformlab.vcf/

# HTTP should return 301 to HTTPS
curl -I --resolve dev-assembly-contour.platformlab.vcf:80:${LB_IP} \
  http://dev-assembly-contour.platformlab.vcf/
curl -I --resolve dev-mongo-express-contour.platformlab.vcf:80:${LB_IP} \
  http://dev-mongo-express-contour.platformlab.vcf/

# Show the certificate Envoy returns for each SNI name
openssl s_client -connect ${LB_IP}:443 -servername dev-assembly-contour.platformlab.vcf </dev/null \
  2>/dev/null | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
openssl s_client -connect ${LB_IP}:443 -servername dev-mongo-express-contour.platformlab.vcf </dev/null \
  2>/dev/null | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
```

Certificates in the TLS Secrets, from the 2026-12-02 reports:

| Mode | Secret | Subject CN and SAN | Valid until |
|------|--------|--------------------|-------------|
| Wildcard | `platformlab-wildcard-tls` | `*.platformlab.vcf` | Nov 14 2036 |
| Individual | `assembly-tls` | `dev-assembly-contour.platformlab.vcf` | Nov 14 2036 |
| Individual | `mongo-express-tls` | `dev-mongo-express-contour.platformlab.vcf` | Nov 14 2036 |

All three are issued by `CN=CA.platformlab.vcf`. The full certificate output is in [detailed guide section 12.2](./Readme-Detailed.md#122-certificates-served).

**Check:** In wildcard mode both names return `CN=*.platformlab.vcf`. In individual mode each name returns its own certificate. Repeat the HTTPS requests without `--resolve` to test real DNS. Mongo Express may ask for its basic-auth credentials; that is not a routing failure.

### 8.4. Save As-Built Reports

The report scripts change nothing. Each writes `<namespace>-report.txt` to `output-YYYY-MM-DD/` in its own folder.

| Script | What it reports |
|--------|-----------------|
| [`deploy-assembly-webapp/91-document-application-namespace.sh`](./dev-cluster-01/deploy-assembly-webapp/91-document-application-namespace.sh) | Assembly workloads, endpoints, Gateway listeners, public certificate details, HTTPRoutes and Envoy resources. |
| [`deploy-mongo-express/91-document-application-namespace.sh`](./dev-cluster-01/deploy-mongo-express/91-document-application-namespace.sh) | The same for MongoDB and Mongo Express. |

```bash
# From dev-cluster-01: write both reports
bash ./deploy-assembly-webapp/91-document-application-namespace.sh
bash ./deploy-mongo-express/91-document-application-namespace.sh
```

A second run on the same day overwrites the report. Rename it with a `-wildcard-tls` or `-individual-tls` suffix first, as in section 11.

---

## 9. Remove Contour

> **Note:** Remove the applications first. Deleting the MongoDB namespace also deletes its PVC; back up any data you need.

```mermaid
flowchart LR
    APPS["1. Delete the applications<br/>03-delete-*.sh"] --> CONTOUR["2. Remove Contour<br/>Gateway and GatewayClass"] --> CM["3. Remove cert-manager<br/>(optional)"]
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef supervisor fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    class APPS workload;
    class CONTOUR,CM supervisor;
```

```bash
# From dev-cluster-01: delete the application namespaces and their resources
bash ./deploy-assembly-webapp/03-delete-assembly-webapp-static-gateway.sh
bash ./deploy-mongo-express/03-delete-mongo-express-static-gateway.sh
```

Then remove the add-ons with the method that installed them. Remove Contour before cert-manager; keep cert-manager if other workloads use it.

| Step | VCF CLI | kubectl |
|------|---------|---------|
| 1. Remove Contour, the Gateway and the GatewayClass | [`20-delete-contour-addon-vcf-cli.sh`](./dev-cluster-01/20-delete-contour-addon-vcf-cli.sh) | [`40-delete-contour-addon-kubectl.sh`](./dev-cluster-01/40-delete-contour-addon-kubectl.sh) |
| 2. Remove cert-manager | [`21-delete-cert-manager-addon-vcf-cli.sh`](./dev-cluster-01/21-delete-cert-manager-addon-vcf-cli.sh) | [`41-delete-cert-manager-addon-kubectl.sh`](./dev-cluster-01/41-delete-cert-manager-addon-kubectl.sh) |

The Contour scripts delete the add-on and its `AddonConfig`, wait for the ClusterAddon to go, then delete `Gateway/contour-gateway` and `GatewayClass/contour`. They do not delete the TLS Secrets or the Gateway API CRDs. Local certificates, generated files and reports stay.

---

## 10. Troubleshooting

| Symptom | Check or action |
|---------|-----------------|
| Add-on or release not found | Select `supervisor:<namespace>`. Check the cluster name and the exact release name with `vcf addon available list`. |
| Add-on stays not ready | On the Supervisor, describe the ClusterAddon, AddonInstall and AddonConfig, and read the events. Check package and VKr compatibility. |
| Gateway API type unknown | Select the workload context. Check the Gateway API CRDs (section 5.6). |
| Gateway stays `Unknown` with healthy pods | `gatewayRef` name or namespace does not match the Gateway. Compare the package values with the Gateway. |
| A second Gateway gets no IP | Expected: static provisioning serves only the `gatewayRef` Gateway. Attach more HTTPRoutes to `contour-gateway` instead. |
| Envoy IP differs from the request | Check `Service/envoy` events, the external IP range of your Supervisor networking (section 4.3) and free addresses. Update DNS to the assigned IP. |
| Script `31` times out waiting for the IP | `ENVOY_LB_IP` is empty or not assigned. Set it to a free address in your range, or use script `11`. |
| Listener shows Pending | Wait for the new Gateway generation to reconcile, then rerun the check. |
| HTTPS listener `ResolvedRefs=False` | The TLS Secret is missing from `tanzu-system-ingress`, or the certificate and key do not match. |
| Route `NoMatchingListenerHostname` | Compare listener host names with route host names and the selected `sectionName` or port. Seen on wildcard redirect routes (section 8.2). |
| HTTP does not redirect | Check the redirect HTTPRoute is accepted. Port 80 alone does not redirect. |
| HTTPS returns 404 | Check HTTPRoute acceptance and host name and path matching. |
| Envoy returns 503 | Check Service ports, EndpointSlices, pod readiness and the MongoDB connection. |
| `--resolve` works, the real URL fails | Check DNS records, caches and the assigned Envoy IP. |
| TLS validation fails | Use the `*-contour` FQDN, a certificate whose SAN covers it, and the lab CA. |
| MongoDB PVC Pending | Check the StorageClass, PVC events, capacity and namespace quota. |
| VCF CLI install continues after an error | Scripts `10` and `11` do not stop on errors. Check the conditions in section 8.1. |

```bash
# Inspect Contour and Envoy in the workload cluster
kubectl config use-context dev-cluster-01:dev-cluster-01
kubectl get gatewayclass contour -o yaml
kubectl get gateway contour-gateway -n tanzu-system-ingress -o yaml
kubectl get svc envoy -n tanzu-system-ingress -o yaml
kubectl logs deployment/contour -n tanzu-system-ingress --tail=100
kubectl logs deployment/envoy -n tanzu-system-ingress -c envoy --tail=100
kubectl get events -n tanzu-system-ingress --sort-by=.lastTimestamp
```

Use `supervisor:dev-namespace` for add-on resources, and the workload context for everything else.

---

## 11. Screenshots and As-Built Reports

Screenshots from 2026-11-18 show Assembly WebApp version **2.0** and Mongo Express with its database list, both served over HTTPS through the shared Gateway. The browser shows **Not Secure** because it does not trust the lab CA.

| Application | DEV — `dev-cluster-01` |
|-------------|------------------------|
| **Assembly WebApp** | [![DEV Assembly WebApp](./dev-cluster-01/deploy-assembly-webapp/output-2026-11-18/dev-assembly-contour.platformlab.vcf.jpg)](./dev-cluster-01/deploy-assembly-webapp/output-2026-11-18/dev-assembly-contour.platformlab.vcf.jpg) |
| **Mongo Express** | [![DEV Mongo Express](./dev-cluster-01/deploy-mongo-express/output-2026-11-18/dev-mongo-express-contour.platformlab.vcf.jpg)](./dev-cluster-01/deploy-mongo-express/output-2026-11-18/dev-mongo-express-contour.platformlab.vcf.jpg) |

| Report | What it found |
|--------|---------------|
| **DEV Assembly WebApp — wildcard TLS**<br>[`2026-12-02`](./dev-cluster-01/deploy-assembly-webapp/output-2026-12-02/dev-assembly-contour-report-wildcard-tls.txt) · [`2026-11-18`](./dev-cluster-01/deploy-assembly-webapp/output-2026-11-18/dev-assembly-contour-report-wildcard-tls.txt) | Gateway `Programmed True` at `192.168.208.14` (2026-12-02) and `10.55.16.102` (2026-11-18). Two listeners, certificate `CN=*.platformlab.vcf`. 3/3 pods. HTTPS route accepted; redirect route rejected (`NoMatchingListenerHostname`). |
| **DEV Assembly WebApp — individual TLS**<br>[`2026-12-02`](./dev-cluster-01/deploy-assembly-webapp/output-2026-12-02/dev-assembly-contour-report-individual-tls.txt) · [`2026-11-18`](./dev-cluster-01/deploy-assembly-webapp/output-2026-11-18/dev-assembly-contour-report-individual-tls.txt) | Four listeners; `assembly-tls` and `mongo-express-tls` with exact-name SANs. HTTPS and redirect routes accepted. |
| **DEV Mongo Express — wildcard TLS**<br>[`2026-12-02`](./dev-cluster-01/deploy-mongo-express/output-2026-12-02/dev-mongodb-contour-report-wildcard-tls.txt) · [`2026-11-18`](./dev-cluster-01/deploy-mongo-express/output-2026-11-18/dev-mongodb-contour-report-wildcard-tls.txt) | Two listeners. HTTPS route accepted; redirect route rejected (`NoMatchingListenerHostname`). |
| **DEV Mongo Express — individual TLS**<br>[`2026-12-02`](./dev-cluster-01/deploy-mongo-express/output-2026-12-02/dev-mongodb-contour-report-individual-tls.txt) · [`2026-11-18`](./dev-cluster-01/deploy-mongo-express/output-2026-11-18/dev-mongodb-contour-report-individual-tls.txt) | Four listeners. Mongo Express 2/2 (`mongo-express:1.0.2`), MongoDB 1/1 (`mongo:8.0`). HTTPS and redirect routes accepted. |

Each application's `output-2026-11-18/` folder also holds a copy of both screenshots. The 2026-11-18 reports have an empty `Captured:` field; the folder name gives the date. The QA listener results are in section 7.3.

---

## 12. References

- [VKS Add-ons Release Notes (VCF 9.1)][ref-release]
- [Install the cert-manager Add-on Using the VCF CLI][ref-cert-cli]
- [Install the cert-manager Add-on Using kubectl][ref-cert-kubectl]
- [cert-manager Package Reference][ref-cert-package]
- [Install the Contour Add-on Using the VCF CLI][ref-contour-cli]
- [Contour Package Reference][ref-contour-package]
- [VCF CLI Context Command Reference][ref-vcf-context]
- [Contour 1.33: Gateway API Support][ref-contour-133]
- [Kubernetes Gateway API][ref-gateway-api]
- [Gateway API: Cross-Namespace Routing][ref-cross-namespace]

[ref-release]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-1/release-notes/vks-addons-release-notes.html
[ref-cert-cli]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-0/managing-vsphere-kuberenetes-service-clusters-and-workloads/installing-standard-packages-on-tkg-service-clusters/installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x/install-cert-manager/install-cert-manager-addon.html
[ref-cert-kubectl]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-0/managing-vsphere-kuberenetes-service-clusters-and-workloads/installing-standard-packages-on-tkg-service-clusters/installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x/install-cert-manager/install-cert-manager-addon-using-kubectl.html
[ref-cert-package]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-0/managing-vsphere-kuberenetes-service-clusters-and-workloads/installing-standard-packages-on-tkg-service-clusters/standard-package-reference/cert-manager-package-reference.html
[ref-contour-cli]: <https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-0/managing-vsphere-kuberenetes-service-clusters-and-workloads/installing-standard-packages-on-tkg-service-clusters/installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x/install-contour-with-envoy(1)/install-contour-with-envoy-addon.html>
[ref-contour-package]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/installing-addons-on-vks-clusters/installing-standard-packages-on-tkg-service-clusters-standard-package-reference-contour-package-reference.html
[ref-vcf-context]: <https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-consumption/latest/consumer-interfaces-in-vcf/installing-and-using-vcf-cli-v9/command-reference2/system-commands(1)/context2.html>
[ref-contour-133]: https://projectcontour.io/docs/1.33/config/gateway-api/
[ref-gateway-api]: https://gateway-api.sigs.k8s.io/
[ref-cross-namespace]: https://gateway-api.sigs.k8s.io/guides/user-guides/multiple-ns/
