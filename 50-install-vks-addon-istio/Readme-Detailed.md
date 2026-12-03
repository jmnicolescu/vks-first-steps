<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-12-02"
description: Detailed guide to the VKS Istio add-on as a Gateway API controller in VCF 9.1.1 — managed Gateway provisioning, traffic flow, IP and DNS design, shared versus dedicated Gateways, TLS placement, switching, validation and observed results.
keywords: VCF 9.1.1, VKS, Istio, istiod, Envoy, Gateway API, managed Gateway, GatewayClass, HTTPRoute, TLS, SNI, wildcard certificate, shared Gateway, dedicated Gateway
lang: en
-->

# Istio Gateway API: Provisioning and Gateway Design

This guide explains how the **VKS Istio add-on** in VMware Cloud Foundation (VCF) 9.1.1 serves applications through **Kubernetes Gateway API**. It covers **managed Gateway provisioning**, the request path, the Envoy IPs and DNS, and the choice between **one shared Gateway** and **one dedicated Gateway per application**.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Istio gives the VKS clusters from [Create VKS Clusters](../44-create-vks-cluster/Readme.md) a managed HTTP and HTTPS entry point, as an alternative to [Contour](../49-install-vks-addon-contour/Readme.md).

For the step-by-step installation, script usage and captured command output, see the **[short guide](./Readme.md)**.

| Readme |
|--------|
| [Short guide](./Readme.md) · [Detailed guide](./Readme-Detailed.md) |

## Project Overview

**Deployment objective:** Install the Istio add-on on `dev-cluster-01` and `qa-cluster-02`, and on each create a shared HTTP/HTTPS Gateway that Istio backs with its own Envoy proxy and NSX VPC LoadBalancer IP. Then publish two applications over HTTPS, with HTTP redirected to HTTPS, through the shared Gateway or through one dedicated Gateway each. Each VKS cluster gets a supported, Gateway API–based ingress point that can grow from one shared entry point to one per application.

**Project scope:** Three ways to reach the same configuration (VCF CLI commands run by hand, Bash scripts that use the VCF CLI, or Bash scripts that apply `AddonInstall` and `AddonConfig` with kubectl), backed by step-by-step procedures, package values, Gateway and HTTPRoute manifests, certificate utilities, validation checks, as-built reports and screenshots.

| What | Where |
|------|-------|
| **Manual steps** – step-by-step VCF CLI installation with captured output | [Short guide](./Readme.md) + [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) |
| **Add-on scripts** – create the contexts, then install and remove Istio (and, optionally, cert-manager) with the VCF CLI or kubectl | [`dev-cluster-01/`](./dev-cluster-01/) · [`qa-cluster-02/`](./qa-cluster-02/) |
| **Application scripts** – deploy and remove the applications on the shared Gateway or on a dedicated Gateway | DEV: [`deploy-assembly-webapp/`](./dev-cluster-01/deploy-assembly-webapp/) · [`deploy-mongo-express/`](./dev-cluster-01/deploy-mongo-express/)<br>QA: [`deploy-assembly-webapp/`](./qa-cluster-02/deploy-assembly-webapp/) · [`deploy-mongo-express/`](./qa-cluster-02/deploy-mongo-express/) |
| **Certificate utilities** – create the lab CA, the wildcard certificate and the application certificates | [`utilities/`](./utilities/) |
| **Reporting scripts** – as-built reports of each application namespace, its Gateways, listeners, certificates and routes | [`91-document-application-namespace.sh`](./dev-cluster-01/deploy-assembly-webapp/91-document-application-namespace.sh) (Assembly) · [`91-document-application-namespace.sh`](./dev-cluster-01/deploy-mongo-express/91-document-application-namespace.sh) (Mongo Express); same names in `qa-cluster-02/` |
| **Observed results** – Gateway, listener, certificate, route and Envoy output from the saved reports | [Observed Results](#12-observed-results) |

This detailed guide explains the design and the Gateway options. The [short guide](./Readme.md) covers installation, deployment, removal and troubleshooting.

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Design Decisions](#2-design-decisions)
3. [Architecture and Traffic Flow](#3-architecture-and-traffic-flow)
4. [Managed Gateway Provisioning](#4-managed-gateway-provisioning)
5. [Gateway IP and DNS Design](#5-gateway-ip-and-dns-design)
6. [Option A: Shared Gateway](#6-option-a-shared-gateway)
7. [Option B: Dedicated Gateways](#7-option-b-dedicated-gateways)
8. [Shared and Dedicated Gateways Compared](#8-shared-and-dedicated-gateways-compared)
9. [Hardened Variants](#9-hardened-variants)
10. [Switch Between Options](#10-switch-between-options)
11. [Validate the Configuration](#11-validate-the-configuration)
12. [Observed Results](#12-observed-results)
13. [Security and Operations](#13-security-and-operations)
14. [Recommendation](#14-recommendation)
15. [References](#15-references)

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

| Target | VKS cluster | Shared Gateway host names | Application namespaces |
|--------|-------------|---------------------------|------------------------|
| DEV | `dev-cluster-01` | `dev-assembly-istio.platformlab.vcf`, `dev-mongo-express-istio.platformlab.vcf` | `dev-assembly-istio`, `dev-mongodb-istio` |
| QA | `qa-cluster-02` | `qa-assembly-istio.platformlab.vcf`, `qa-mongo-express-istio.platformlab.vcf` | `qa-assembly-istio`, `qa-mongodb-istio` |

DEV is the worked example. QA uses the same design, scripts and Gateway names from [`qa-cluster-02/`](./qa-cluster-02/), with its own namespaces, host names and IPs.

---

## 2. Design Decisions

| Decision | Choice in this lab | Why |
|----------|--------------------|-----|
| Ingress API | Kubernetes Gateway API (`Gateway`, `HTTPRoute`) | Portable, role-oriented API; the same model as the Contour project. |
| Istio role | Gateway API controller only | No sidecars and no Ambient Mesh; the applications stay outside the mesh. |
| Built-in Istio gateways | Off (`gateways.ingress/egress.enabled: false`) | Each Gateway API `Gateway` gets its own managed Envoy. |
| GatewayClass | `istio` (created by the add-on) | Managed provisioning; `istio-remote` does not create proxies. |
| Gateway namespace | `istio-gateway` for every Gateway | One place for Gateways, Envoy proxies and TLS Secrets. |
| Route admission | `allowedRoutes.namespaces.from: All` | Application routes in their own namespaces attach across namespaces. Tighten it in shared clusters (section 9). |
| TLS termination | At Envoy; HTTP to the backends | Simple certificate handling. Not end-to-end TLS. |
| HTTP | 301 redirect to HTTPS | One redirect HTTPRoute per application. |
| Gateway IP | Provider-assigned (2026-12-02) or requested (2026-11-18) | See section 5. |
| Certificates | Lab CA; wildcard on the shared Gateway, one host certificate per dedicated Gateway | Imported as TLS Secrets; no cert-manager renewal. |

---

## 3. Architecture and Traffic Flow

### 3.1. Configuration Flow

The add-on is managed on the Supervisor. Inside the workload cluster, `istiod` watches Gateway API objects and creates an Envoy Deployment and a LoadBalancer Service for each Gateway. NSX VPC assigns the external IP.

```mermaid
flowchart TB
    subgraph SUPERVISOR["Supervisor · dev-namespace"]
        VALUES["Istio package values<br/>istio-gateway-api-data-values.yaml"]
        ADDON["AddonInstall + AddonConfig<br/>ClusterAddon dev-cluster-01-istio"]
        VALUES --> ADDON
    end
    subgraph WORKLOAD["VKS workload cluster · dev-cluster-01"]
        ISTIOD["istiod (2 replicas)<br/>istio-system"]
        GWC["GatewayClass istio"]
        CONFIG["Gateway · TLS Secret · HTTPRoutes"]
        PROXY["Envoy Deployment<br/>+ LoadBalancer Service<br/>named GATEWAY-istio"]
        ISTIOD --> GWC
        CONFIG -.->|"watched by"| ISTIOD
        ISTIOD -.->|"creates and configures"| PROXY
    end
    NSX["NSX VPC load balancer<br/>external IP block"]
    ADDON -->|"deploys"| ISTIOD
    NSX -.->|"assigns external IP"| PROXY
    classDef supervisor fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef tls fill:#fff2d5,stroke:#a47519,color:#513600;
    class VALUES,ADDON,NSX supervisor;
    class ISTIOD,GWC,PROXY workload;
    class CONFIG tls;
```

Solid arrows show installation; dashed arrows show reconciliation. None of these is client traffic.

### 3.2. Request Flow

A client resolves the host name to a Gateway IP. Envoy terminates TLS with the listener's certificate, matches the host name and path against the HTTPRoutes, and forwards plain HTTP to the application's ClusterIP Service.

```mermaid
sequenceDiagram
    autonumber
    participant Client
    participant DNS
    participant LB as NSX LoadBalancer IP
    participant Envoy as Envoy (Gateway)
    participant Svc as assembly-service:8080
    participant Pod as Assembly pod
    Client->>DNS: dev-assembly-istio.platformlab.vcf?
    DNS-->>Client: Gateway IP
    Client->>LB: TLS ClientHello, SNI = host name
    LB->>Envoy: TCP 443
    Envoy-->>Client: Certificate of the matching HTTPS listener
    Client->>Envoy: GET / (Host header)
    Envoy->>Envoy: Match HTTPRoute by host and path
    Envoy->>Svc: HTTP
    Svc->>Pod: HTTP 8080
    Pod-->>Client: Response through Envoy
    Note over Client,Envoy: Port 80 requests get a 301 redirect to https://
```

### 3.3. Resource Responsibilities

| Resource | Lives in | Role |
|----------|----------|------|
| `AddonInstall`, `AddonConfig`, `ClusterAddon` | Supervisor, `dev-namespace` | Install and configure the Istio package on the cluster. |
| `istiod`, Istio CNI, `istio-support` | `istio-system` | Control plane; Gateway API controller. |
| GatewayClass `istio` | Cluster-scoped | Selects the `istio.io/gateway-controller` implementation. |
| `Gateway` | `istio-gateway` | Listeners (ports, protocols, host names), TLS certificate references, optional IP request. |
| TLS Secret | `istio-gateway`, next to the Gateway | Certificate chain and private key for HTTPS. |
| Envoy Deployment + LoadBalancer Service | `istio-gateway`, named `<gateway>-istio` | Created by `istiod`; serves the traffic. |
| `HTTPRoute` | Application namespace | Binds a host name and path to a listener (`sectionName`) and a backend Service. |
| Application Service | Application namespace | Stable ClusterIP backend. |
| DNS A or CNAME record | DNS server | Resolves the host name to a Gateway IP. |

An HTTPRoute can attach to a Gateway in another namespace when the listener's `allowedRoutes` allows it. A route that points at a Service in its own namespace needs no `ReferenceGrant`.

### 3.4. Where Each Setting Lives

| Setting | Where it is set | Applied with |
|---------|-----------------|--------------|
| Istio release | `ISTIO_RELEASE` in scripts 11 and 31 | `vcf addon install` or `AddonInstall` |
| Istio package values | [`istio-gateway-api-data-values.yaml`](./dev-cluster-01/deployment-files/istio-gateway-api-data-values.yaml) | `--values-config-file` or [`istio-addon-config.yaml`](./dev-cluster-01/deployment-files/istio-addon-config.yaml) |
| Shared Gateway | [`istio-gateway-resource.yaml`](./dev-cluster-01/deployment-files/istio-gateway-resource.yaml) | `kubectl apply` in scripts 11 and 31 |
| Dedicated Gateway | `10-istio-gateway-gateway-tls.yaml` in each application's `deployment-files/` | `kubectl apply` in scripts `02-*` |
| Requested IP | `ENVOY_LB_IP` | Adds `spec.addresses` to the Gateway |
| Application routes | `13-dev-assembly-istio-httproute.yaml`, `16-dev-mongodb-istio-httproute.yaml` | `kubectl apply` in scripts `02-*` and `03-*` |

---

## 4. Managed Gateway Provisioning

### 4.1. How Istio Creates a Gateway

Istio uses **managed (automated) deployment**: every `Gateway` with `gatewayClassName: istio` gets its own Envoy proxy. You do not install or scale a separate ingress gateway.

```mermaid
flowchart LR
    GW["Gateway<br/>istio-assembly-gateway"] --> ISTIOD["istiod"]
    ISTIOD --> DEP["Deployment<br/>istio-assembly-gateway-istio"]
    ISTIOD --> SVC["Service type LoadBalancer<br/>istio-assembly-gateway-istio<br/>ports 80, 443, 15021"]
    SVC --> IP["NSX external IP<br/>written to Gateway status.addresses"]
    classDef workload fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef supervisor fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    class GW,ISTIOD,DEP,SVC workload;
    class IP supervisor;
```

| Created object | Name | Notes |
|----------------|------|-------|
| Deployment | `<gateway>-istio` | One Envoy replica by default (`1/1` in the lab). |
| Service | `<gateway>-istio`, type `LoadBalancer` | One port per listener, plus health port `15021`. |
| Gateway status | `status.addresses`, conditions | `Programmed=True` once Envoy is ready and the IP is assigned. |

Deleting the Gateway deletes its Envoy Deployment and Service, and releases the IP.

### 4.2. Istio Compared with the Contour Add-on

| Aspect | Istio add-on (this project) | Contour add-on ([project 49](../49-install-vks-addon-contour/Readme-Detailed.md)) |
|--------|-----------------------------|------------------------------------------------------------------------------------|
| Provisioning | Managed: one Envoy per Gateway | Static: one shared Envoy installed with the add-on |
| Another Gateway | Adds an Envoy proxy and an IP | Adds no Envoy and no IP; `gatewayRef` binds Envoy to one Gateway |
| Dedicated Gateway per application | Yes | No |
| GatewayClass | Created by the add-on (`istio`) | Created by you (`contour`) |
| LoadBalancer IP | One per Gateway, from `spec.addresses` or the provider | One for the Envoy Service, from the package values |

---

## 5. Gateway IP and DNS Design

### 5.1. Gateway LoadBalancer IPs

Each Gateway gets its own IP from the NSX VPC external IP block.

| `ENVOY_LB_IP` | Gateway spec | Result |
|---------------|--------------|--------|
| Empty | No `spec.addresses` | NSX picks a free IP. Read it from `status.addresses`. |
| Set | `spec.addresses: [{type: IPAddress, value: …}]` | NSX tries to use that IP. It must be free and inside the block. |

Planned requests (commented out in the scripts, used when `ENVOY_LB_IP` is set):

| Cluster | Shared | Assembly (dedicated) | Mongo Express (dedicated) |
|---------|--------|----------------------|---------------------------|
| DEV | `10.55.16.104` | `10.55.16.105` | `10.55.16.106` |
| QA | `10.55.16.107` | `10.55.16.108` | `10.55.16.109` |

DEV lab results:

| Run | Supervisor networking | Shared | Assembly (dedicated) | Mongo Express (dedicated) |
|-----|-----------------------|--------|----------------------|---------------------------|
| 2026-11-18 | Centralized NSX VPC, requested IPs | `10.55.16.104` | `10.55.16.105` | `10.55.16.106` |
| 2026-12-02 | Distributed NSX VPC, provider-assigned | `192.168.208.14` | `192.168.208.15` | `192.168.208.15` (after the Assembly Gateway was gone) |

> **Note:** A requested IP is a request, not a reservation. Never request the same IP for two Gateways.

### 5.2. DNS Records

| Option | Records |
|--------|---------|
| Shared Gateway | One A record for the Gateway, a CNAME per application host name. |
| Dedicated Gateways | One A record per application host name, each to its own Gateway IP. |

```dns
; Shared Gateway (requested IPs)
dev-istio-gateway        IN A      10.55.16.104
dev-assembly-istio       IN CNAME  dev-istio-gateway.platformlab.vcf.
dev-mongo-express-istio  IN CNAME  dev-istio-gateway.platformlab.vcf.

qa-istio-gateway         IN A      10.55.16.107
qa-assembly-istio        IN CNAME  qa-istio-gateway.platformlab.vcf.
qa-mongo-express-istio   IN CNAME  qa-istio-gateway.platformlab.vcf.

; Dedicated Gateways (requested IPs)
dev-assembly-istio       IN A      10.55.16.105
dev-mongo-express-istio  IN A      10.55.16.106
qa-assembly-istio        IN A      10.55.16.108
qa-mongo-express-istio   IN A      10.55.16.109
```

Use one set or the other per host name: a name cannot have both a CNAME and an A record.

---

## 6. Option A: Shared Gateway

### 6.1. Topology

One Gateway, `istio-gateway`, serves both applications through one Envoy and one IP. A wildcard HTTPS listener covers every `*.platformlab.vcf` host name; each application's HTTPRoute picks its own backend.

```mermaid
flowchart TB
    CLIENT["Client<br/>dev-assembly-istio / dev-mongo-express-istio"] --> VIP["Shared Gateway IP<br/>2026-12-02: 192.168.208.14<br/>2026-11-18: 10.55.16.104"]
    VIP --> ENVOY["Envoy · istio-gateway-istio<br/>listeners http :80 · https :443"]
    TLS["Wildcard listener *.platformlab.vcf<br/>Secret platformlab-wildcard-tls"] -.->|"certificate"| ENVOY
    ENVOY -->|"assembly-httproute"| ASVC["assembly-service:8080<br/>3 pods"]
    ENVOY -->|"mongo-express-httproute"| MSVC["mongo-express-service:8081<br/>2 pods"]
    MSVC --> DB["mongodb-service:27017<br/>1 pod · 5Gi PVC"]
    classDef client fill:#f5f7fa,stroke:#687788,color:#243447;
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef tls fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef app fill:#eaf7ee,stroke:#318453,color:#153d24;
    class CLIENT client;
    class VIP,ENVOY platform;
    class TLS tls;
    class ASVC,MSVC,DB app;
```

### 6.2. Gateway Manifest

Written by the installers as [`istio-gateway-resource.yaml`](./dev-cluster-01/deployment-files/istio-gateway-resource.yaml):

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: istio-gateway
  namespace: istio-gateway
spec:
  gatewayClassName: istio
  listeners:
    # HTTP listener: carries the redirect routes
    - name: http
      protocol: HTTP
      port: 80
      allowedRoutes:
        namespaces:
          from: All
    # HTTPS listener with the wildcard certificate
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
```

| Listener | Port | Host name | TLS Secret | Routes |
|----------|------|-----------|------------|--------|
| `http` | 80 | Any | None | Both redirect routes |
| `https` | 443 | `*.platformlab.vcf` | `platformlab-wildcard-tls` | Both HTTPS routes |

### 6.3. Application HTTPRoutes

Each application owns two routes in its own namespace: an HTTPS route to its Service, and an HTTP route that redirects to HTTPS. Written by the scripts as [`13-dev-assembly-istio-httproute.yaml`](./dev-cluster-01/deploy-assembly-webapp/deployment-files/13-dev-assembly-istio-httproute.yaml):

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: assembly-httproute
  namespace: dev-assembly-istio
spec:
  parentRefs:
    - name: istio-gateway
      namespace: istio-gateway
      sectionName: https
  hostnames:
    - dev-assembly-istio.platformlab.vcf
  rules:
    - matches:
        - path:
            type: PathPrefix
            value: /
      backendRefs:
        - name: assembly-service
          port: 8080
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: assembly-http-redirect
  namespace: dev-assembly-istio
spec:
  parentRefs:
    - name: istio-gateway
      namespace: istio-gateway
      sectionName: http
  hostnames:
    - dev-assembly-istio.platformlab.vcf
  rules:
    - matches:
        - path:
            type: PathPrefix
            value: /
      filters:
        - type: RequestRedirect
          requestRedirect:
            scheme: https
            statusCode: 301
```

Mongo Express uses the same pattern in [`16-dev-mongodb-istio-httproute.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/16-dev-mongodb-istio-httproute.yaml):

| Route | Namespace | Host name | Listener | Backend or action |
|-------|-----------|-----------|----------|-------------------|
| `mongo-express-httproute` | `dev-mongodb-istio` | `dev-mongo-express-istio.platformlab.vcf` | `https` | `mongo-express-service:8081` |
| `mongo-express-http-redirect` | `dev-mongodb-istio` | `dev-mongo-express-istio.platformlab.vcf` | `http` | 301 to `https` |

### 6.4. Advantages and Disadvantages

| Advantages | Disadvantages |
|------------|---------------|
| One Envoy and one LoadBalancer IP for all applications. | All applications share one proxy: capacity, restarts and faults affect everyone. |
| New applications need only DNS and HTTPRoutes; the wildcard already covers them. | A wildcard key in one Secret covers every host name; a leak exposes all of them. |
| Simple DNS: one A record and CNAMEs. | `from: All` lets any namespace attach a route; tighten it in shared clusters. |

---

## 7. Option B: Dedicated Gateways

### 7.1. Topology

Each application gets its own Gateway, Envoy proxy, IP and host certificate. All Gateways stay in `istio-gateway` and share one `istiod`.

```mermaid
flowchart TB
    CLIENT["Client"]
    CLIENT --> AVIP["Assembly Gateway IP<br/>2026-12-02: 192.168.208.15<br/>2026-11-18: 10.55.16.105"]
    CLIENT --> MVIP["Mongo Express Gateway IP<br/>2026-12-02: 192.168.208.15<br/>2026-11-18: 10.55.16.106"]
    AVIP --> AGW["Envoy · istio-assembly-gateway-istio"]
    MVIP --> MGW["Envoy · istio-mongo-express-gateway-istio"]
    ATLS["Listener dev-assembly-istio.platformlab.vcf<br/>Secret assembly-tls"] -.-> AGW
    MTLS["Listener dev-mongo-express-istio.platformlab.vcf<br/>Secret mongo-express-tls"] -.-> MGW
    AGW --> ASVC["assembly-service:8080"]
    MGW --> MSVC["mongo-express-service:8081"]
    MSVC --> DB["mongodb-service:27017"]
    SHARED["istio-gateway (shared)<br/>kept by the installer, 0 routes"]
    classDef client fill:#f5f7fa,stroke:#687788,color:#243447;
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef tls fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef app fill:#eaf7ee,stroke:#318453,color:#153d24;
    class CLIENT client;
    class AVIP,MVIP,AGW,MGW,SHARED platform;
    class ATLS,MTLS tls;
    class ASVC,MSVC,DB app;
```

### 7.2. Gateway Manifest

Written by `02-deploy-mongo-express-dedicated-gateway.sh` as [`10-istio-gateway-gateway-tls.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/10-istio-gateway-gateway-tls.yaml). The Assembly [version](./dev-cluster-01/deploy-assembly-webapp/deployment-files/10-istio-gateway-gateway-tls.yaml) differs only in its name, host name and Secret.

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: istio-mongo-express-gateway
  namespace: istio-gateway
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
      hostname: dev-mongo-express-istio.platformlab.vcf
      protocol: HTTPS
      port: 443
      tls:
        mode: Terminate
        certificateRefs:
          - kind: Secret
            name: mongo-express-tls
      allowedRoutes:
        namespaces:
          from: All
```

| Gateway | HTTPS host name | TLS Secret |
|---------|-----------------|------------|
| `istio-assembly-gateway` | `dev-assembly-istio.platformlab.vcf` | `assembly-tls` |
| `istio-mongo-express-gateway` | `dev-mongo-express-istio.platformlab.vcf` | `mongo-express-tls` |

### 7.3. Application HTTPRoutes

The routes are the same as in section 6.3. Only `parentRefs.name` changes to the dedicated Gateway:

```yaml
  parentRefs:
    - name: istio-assembly-gateway   # or istio-mongo-express-gateway
      namespace: istio-gateway
      sectionName: https             # http for the redirect route
```

### 7.4. Advantages and Disadvantages

| Advantages | Disadvantages |
|------------|---------------|
| Separate proxy, IP and capacity per application; one application's faults stay local. | One Envoy Deployment and one IP per application, plus the shared Gateway the installer keeps. |
| One host certificate per Gateway; no shared wildcard key. | More DNS records and more objects to run. |
| Each Gateway can be changed, scaled or deleted alone. | `istiod` and the cluster are still shared; this is not full isolation. |

---

## 8. Shared and Dedicated Gateways Compared

| Factor | Option A — shared | Option B — dedicated |
|--------|-------------------|----------------------|
| Istio installations / GatewayClass | One / `istio` | One / `istio` |
| Gateways | 1 | 1 per application (+ the shared one the installer keeps) |
| Envoy Deployments and LoadBalancer IPs | 1 | 1 per Gateway |
| HTTPS listener | Wildcard `*.platformlab.vcf` | One exact host name per Gateway |
| TLS Secrets | `platformlab-wildcard-tls` | `assembly-tls`, `mongo-express-tls` |
| DNS | Both names → one IP | Each name → its own IP |
| New application | DNS + HTTPRoutes | Certificate, Gateway, DNS + HTTPRoutes |
| Blast radius | Shared proxy | Per-application proxy; shared control plane |
| Lab scripts | `03-deploy-*-shared-gateway.sh` | `02-deploy-*-dedicated-gateway.sh` |

```mermaid
flowchart TB
    Q1{"Must applications have<br/>separate IPs, proxies or<br/>lifecycles?"}
    Q1 -->|"Yes"| B["Option B<br/>Dedicated Gateways"]
    Q1 -->|"No"| Q2{"Is one wildcard key for<br/>all host names acceptable?"}
    Q2 -->|"Yes"| A["Option A<br/>Shared Gateway, wildcard TLS"]
    Q2 -->|"No"| A2["Shared Gateway with<br/>individual certificates (9.1)"]
    classDef decision fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef choice fill:#eaf7ee,stroke:#318453,color:#153d24;
    class Q1,Q2 decision;
    class A,A2,B choice;
```

A separate certificate per application does **not** require a dedicated Gateway: a shared Gateway can hold several HTTPS listeners, one per host name (section 9.1).

---

## 9. Hardened Variants

The lab scripts favour simplicity (`from: All`, one Gateway namespace). For shared or multi-team clusters, use these variants. They keep the lab names; they are not deployed by the scripts.

### 9.1. Shared Gateway with Individual Certificates

One Gateway, one IP, one exact-host HTTPS listener per application. Envoy picks the certificate from the TLS SNI host name. Only labelled namespaces may attach routes.

```mermaid
flowchart TB
    CLIENT["Client → shared IP :443<br/>SNI = application host name"] --> ENVOY["Envoy · istio-gateway"]
    ENVOY --> SNI{"SNI host name"}
    SNI -->|"dev-assembly-istio"| ATLS["Listener https-assembly<br/>Secret assembly-tls"]
    SNI -->|"dev-mongo-express-istio"| MTLS["Listener https-mongo<br/>Secret mongo-express-tls"]
    ATLS --> ASVC["assembly-service:8080"]
    MTLS --> MSVC["mongo-express-service:8081"]
    classDef client fill:#f5f7fa,stroke:#687788,color:#243447;
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef tls fill:#fff2d5,stroke:#a47519,color:#513600;
    classDef app fill:#eaf7ee,stroke:#318453,color:#153d24;
    class CLIENT client;
    class ENVOY,SNI platform;
    class ATLS,MTLS tls;
    class ASVC,MSVC app;
```

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: istio-gateway
  namespace: istio-gateway
spec:
  gatewayClassName: istio
  listeners:
    - name: http
      protocol: HTTP
      port: 80
      allowedRoutes:
        namespaces:
          from: Selector
          selector:
            matchLabels:
              shared-gateway-access: "true"
    - name: https-assembly
      hostname: dev-assembly-istio.platformlab.vcf
      protocol: HTTPS
      port: 443
      tls:
        mode: Terminate
        certificateRefs:
          - kind: Secret
            name: assembly-tls
      allowedRoutes:
        namespaces:
          from: Selector
          selector:
            matchLabels:
              shared-gateway-access: "true"
    - name: https-mongo
      hostname: dev-mongo-express-istio.platformlab.vcf
      protocol: HTTPS
      port: 443
      tls:
        mode: Terminate
        certificateRefs:
          - kind: Secret
            name: mongo-express-tls
      allowedRoutes:
        namespaces:
          from: Selector
          selector:
            matchLabels:
              shared-gateway-access: "true"
```

To use it:

1. Create `assembly-tls` and `mongo-express-tls` in `istio-gateway`.
2. Label the application namespaces: `kubectl label namespace dev-assembly-istio dev-mongodb-istio shared-gateway-access=true`.
3. Apply the Gateway from **one** reviewed manifest. Do not let application scripts patch `spec.listeners`; a patch can replace the whole list.
4. Change each HTTPS route's `sectionName` to `https-assembly` or `https-mongo`. The redirect routes stay on `http`.

### 9.2. Dedicated Gateways in the Application Namespace

Each application owns its Gateway and Secret in its own namespace, and accepts routes only from that namespace.

| Resource | Assembly | Mongo Express |
|----------|----------|---------------|
| Namespace | `dev-assembly-istio` | `dev-mongodb-istio` |
| Gateway | `istio-assembly-gateway` | `istio-mongo-express-gateway` |
| TLS Secret (same namespace) | `assembly-tls` | `mongo-express-tls` |
| `allowedRoutes` | `from: Same` | `from: Same` |
| Route `parentRefs.namespace` | `dev-assembly-istio` | `dev-mongodb-istio` |

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: istio-assembly-gateway
  namespace: dev-assembly-istio
spec:
  gatewayClassName: istio
  listeners:
    - name: http
      protocol: HTTP
      port: 80
      allowedRoutes:
        namespaces:
          from: Same
    - name: https
      hostname: dev-assembly-istio.platformlab.vcf
      protocol: HTTPS
      port: 443
      tls:
        mode: Terminate
        certificateRefs:
          - kind: Secret
            name: assembly-tls
      allowedRoutes:
        namespaces:
          from: Same
```

This gives application teams self-service Gateways without access to `istio-gateway`. Deleting the application namespace then also deletes its Gateway and IP.

---

## 10. Switch Between Options

Rerunning the other application script moves the HTTPRoutes to the new parent Gateway. The workloads and the MongoDB PVC stay. Test the new path before you change DNS.

```mermaid
sequenceDiagram
    autonumber
    participant Op as Operator
    participant API as Kubernetes API
    participant Istio as istiod
    participant Envoy as New Envoy
    participant DNS
    Op->>API: Run 02-* (dedicated) or 03-* (shared)
    API-->>Op: Gateway and routes accepted
    Istio->>Envoy: Create proxy, configure listeners
    Istio->>API: Gateway Programmed, IP in status
    Op->>Envoy: curl --resolve host:443:new IP
    Envoy-->>Op: 2xx with the expected certificate
    Op->>DNS: Point the host name at the new IP
    Note over Op,DNS: Wait for the TTL, then test by name
    Op->>API: Delete the unused dedicated Gateway
    Note over Op,API: Keep the MongoDB namespace and PVC
```

| Step | Shared → dedicated | Dedicated → shared |
|------|--------------------|--------------------|
| 1. Run | `02-deploy-*-dedicated-gateway.sh` | `03-deploy-*-shared-gateway.sh` |
| 2. Test | `curl --resolve` to the dedicated IP | `curl --resolve` to the shared IP |
| 3. DNS | CNAME → A record for the dedicated IP | A record → CNAME to the shared Gateway |
| 4. Clean up | Keep the shared Gateway (other applications may use it) | `kubectl delete gateway istio-<app>-gateway -n istio-gateway` |

**Rollback:** rerun the previous script and restore the DNS record. The old Gateway is still there until you delete it.

---

## 11. Validate the Configuration

### 11.1. GatewayClass, Gateways and Envoy

```bash
# GatewayClass and every Gateway with its address
kubectl get gatewayclass
kubectl get gateways.gateway.networking.k8s.io -A

# Listener status: attached routes and conditions
kubectl get gateways.gateway.networking.k8s.io istio-gateway -n istio-gateway -o json \
  | jq '.status.listeners[] | {name, attachedRoutes, conditions: [.conditions[] | {type, status}]}'

# Envoy proxies and LoadBalancer Services created by Istio
kubectl get deployments,pods,services -A -l gateway.networking.k8s.io/gateway-name -o wide
```

**Check:** GatewayClass `istio` is `Accepted`. Each Gateway is `Programmed` with an address. Each listener is `Accepted`, `Programmed` and `ResolvedRefs`, and not `Conflicted`.

### 11.2. TLS Secrets and HTTPRoutes

```bash
# TLS Secrets next to the Gateways
kubectl get secrets -n istio-gateway --field-selector type=kubernetes.io/tls

# Route parents and conditions
kubectl get httproutes.gateway.networking.k8s.io -A -o json \
  | jq -r '.items[] | .metadata.namespace + "/" + .metadata.name + " -> " +
      (.status.parents[] | .parentRef.name + "/" + (.parentRef.sectionName // "") + " " +
      ([.conditions[] | .type + "=" + .status] | join(",")))'
```

**Check:** Every route shows `Accepted=True,ResolvedRefs=True` on the intended Gateway and listener.

### 11.3. HTTPS, SNI and Redirects

```bash
# Gateway IP of the option under test
LB_IP=$(kubectl get gateways.gateway.networking.k8s.io istio-gateway -n istio-gateway \
  -o jsonpath='{.status.addresses[0].value}')

# Certificate served for each host name
for host in dev-assembly-istio.platformlab.vcf dev-mongo-express-istio.platformlab.vcf; do
  openssl s_client -connect ${LB_IP}:443 -servername ${host} </dev/null 2>/dev/null \
    | openssl x509 -noout -subject -ext subjectAltName
done

# HTTPS with the lab CA, and the HTTP redirect
curl --cacert utilities/certificates/ca_platformlab_vcf.crt \
  --resolve "dev-assembly-istio.platformlab.vcf:443:${LB_IP}" \
  -o /dev/null -w '%{http_code}\n' https://dev-assembly-istio.platformlab.vcf/
curl --resolve "dev-assembly-istio.platformlab.vcf:80:${LB_IP}" \
  -o /dev/null -w '%{http_code} %{redirect_url}\n' http://dev-assembly-istio.platformlab.vcf/
```

| Check | Expected |
|-------|----------|
| Certificate, shared Gateway | `CN=*.platformlab.vcf`, SAN `DNS:*.platformlab.vcf` |
| Certificate, dedicated Gateway | `CN=<host>`, SAN `DNS:<host>` |
| Issuer | `CN=CA.platformlab.vcf` |
| HTTPS | 2xx (Mongo Express: test `/status`; `/` needs basic authentication) |
| HTTP | `301` to `https://<host>/` |
| Wrong host name | No route: Envoy returns `404` |

Do not use `curl -k`; it hides certificate problems.

---

## 12. Observed Results

The results come from the saved reports in each application's `output-2026-12-02/` and `output-2026-11-18/` folders. Each report lists **all** Gateways in the cluster, not just the application's own. Report links are in the [short guide](./Readme.md#11-screenshots-and-as-built-reports). All results are from DEV; no QA reports have been saved yet.

### 12.1. Gateways and Envoy

2026-12-02 run (provider-assigned IPs). Each line is a different report, taken at the time shown:

| Captured | Report | Gateways in the cluster |
|----------|--------|-------------------------|
| 20:58 | Assembly, dedicated | `istio-gateway` `192.168.208.14`; `istio-assembly-gateway` `192.168.208.15` |
| 21:01 | Assembly, shared | `istio-gateway` `192.168.208.14` |
| 21:09 | Mongo Express, dedicated | `istio-gateway` `192.168.208.14`; `istio-mongo-express-gateway` `192.168.208.15` |
| 21:10 | Mongo Express, shared | `istio-gateway` `192.168.208.14` |

```text
NAMESPACE      GATEWAY                 CLASS  REQUESTED_ADDRESS  ASSIGNED_ADDRESS  ACCEPTED  PROGRAMMED
istio-gateway  istio-assembly-gateway  istio  Automatic          192.168.208.15    True      True
istio-gateway  istio-gateway           istio  Automatic          192.168.208.14    True      True
```

```text
NAMESPACE       NAME                                   TYPE           CLUSTER-IP    EXTERNAL-IP      PORT(S)
istio-gateway   service/istio-assembly-gateway-istio   LoadBalancer   10.96.8.234   192.168.208.15   15021:30289/TCP,80:31244/TCP,443:30789/TCP
istio-gateway   service/istio-gateway-istio            LoadBalancer   10.100.5.92   192.168.208.14   15021:31558/TCP,80:30372/TCP,443:30740/TCP
```

2026-11-18 run (requested IPs). The dedicated reports show three Gateways at once:

```text
NAMESPACE      GATEWAY                      CLASS  REQUESTED_ADDRESS  ASSIGNED_ADDRESS  ACCEPTED  PROGRAMMED
istio-gateway  istio-assembly-gateway       istio  10.55.16.105       10.55.16.105      True      True
istio-gateway  istio-gateway                istio  10.55.16.104       10.55.16.104      True      True
istio-gateway  istio-mongo-express-gateway  istio  10.55.16.106       10.55.16.106      True      True
```

Control plane on 2026-12-02: `istiod` `2/2`, one `istio-gateway-istio` Envoy pod `1/1`, images from `vks-standard-packages/3.7.0-20260618`.

### 12.2. Certificates Served

| Secret | Subject | SAN | Issuer | Valid until |
|--------|---------|-----|--------|-------------|
| `platformlab-wildcard-tls` | `CN=*.platformlab.vcf` | `DNS:*.platformlab.vcf` | `CN=CA.platformlab.vcf` | Nov 14 2036 |
| `assembly-tls` | `CN=dev-assembly-istio.platformlab.vcf` | `DNS:dev-assembly-istio.platformlab.vcf` | `CN=CA.platformlab.vcf` | Nov 14 2036 |
| `mongo-express-tls` | `CN=dev-mongo-express-istio.platformlab.vcf` | `DNS:dev-mongo-express-istio.platformlab.vcf` | `CN=CA.platformlab.vcf` | Nov 14 2036 |

### 12.3. Listener and HTTPRoute Status

Shared Gateway, both applications attached (2026-12-02, 21:10):

```text
NAMESPACE      GATEWAY        LISTENER  PROTOCOL  PORT  HOSTNAME           CERTIFICATE_SECRET                      ATTACHED_ROUTES  ACCEPTED  PROGRAMMED  RESOLVED_REFS
istio-gateway  istio-gateway  http      HTTP      80    All                -                                       2                True      True        True
istio-gateway  istio-gateway  https     HTTPS     443   *.platformlab.vcf  istio-gateway/platformlab-wildcard-tls  2                True      True        True
```

Mongo Express on its dedicated Gateway, Assembly on the shared one (2026-12-02, 21:09):

```text
NAMESPACE      GATEWAY                      LISTENER  PROTOCOL  PORT  HOSTNAME                                 CERTIFICATE_SECRET                      ATTACHED_ROUTES  ACCEPTED  PROGRAMMED  RESOLVED_REFS
istio-gateway  istio-gateway                http      HTTP      80    All                                      -                                       1                True      True        True
istio-gateway  istio-gateway                https     HTTPS     443   *.platformlab.vcf                        istio-gateway/platformlab-wildcard-tls  1                True      True        True
istio-gateway  istio-mongo-express-gateway  http      HTTP      80    All                                      -                                       1                True      True        True
istio-gateway  istio-mongo-express-gateway  https     HTTPS     443   dev-mongo-express-istio.platformlab.vcf  istio-gateway/mongo-express-tls         1                True      True        True
```

```text
NAMESPACE           HTTPROUTE                    HOSTNAMES                                PARENT_GATEWAY                             LISTENER  ACCEPTED  RESOLVED_REFS
dev-assembly-istio  assembly-http-redirect       dev-assembly-istio.platformlab.vcf       istio-gateway/istio-gateway                http      True      True
dev-assembly-istio  assembly-httproute           dev-assembly-istio.platformlab.vcf       istio-gateway/istio-gateway                https     True      True
dev-mongodb-istio   mongo-express-http-redirect  dev-mongo-express-istio.platformlab.vcf  istio-gateway/istio-mongo-express-gateway  http      True      True
dev-mongodb-istio   mongo-express-httproute      dev-mongo-express-istio.platformlab.vcf  istio-gateway/istio-mongo-express-gateway  https     True      True
```

Both options can run side by side: each application attaches to the Gateway its script chose. The redirect routes attach to the `http` listener, which has no host name, and are accepted in every report.

### 12.4. Application Workloads

| Workload | Ready | Image | Service |
|----------|-------|-------|---------|
| `assembly-deployment` | 3/3 | `jmnicolescu/assembly-webapp:latest` | `assembly-service` ClusterIP, 8080 |
| `mongo-express-deployment` | 2/2 | `mongo-express:1.0.2` | `mongo-express-service` ClusterIP, 8081 |
| `mongodb-deployment` | 1/1 | `mongo:8.0` | `mongodb-service` ClusterIP, 27017 |

All three were ready in every report, in both options and both runs.

### 12.5. Summary

| Result | Shared | Dedicated |
|--------|--------|-----------|
| Gateway `Programmed` with an IP | Yes | Yes |
| All listeners `Accepted`, `Programmed`, `ResolvedRefs` | Yes | Yes |
| HTTPS and redirect routes accepted | Yes | Yes |
| Envoy proxies in `istio-gateway` | 1 | 1 per dedicated Gateway + the shared one |
| Certificate served | Wildcard | Exact host name |

---

## 13. Security and Operations

| Area | Lab setting | For production |
|------|-------------|----------------|
| Route admission | `from: All` | `from: Selector` on shared Gateways, `from: Same` on application Gateways (section 9). |
| Gateway and Secret changes | Scripts apply them | Platform team only; application teams own HTTPRoutes. |
| Wildcard key | One Secret covers every host name | Individual certificates, or keep the wildcard Secret tightly guarded. |
| Certificate lifecycle | Imported lab certificates, valid to 2036 | Short-lived certificates renewed by cert-manager or an external issuer; check listener `ResolvedRefs` after each rotation. |
| Pod Security | `privileged` on `istio-gateway` and application namespaces | `baseline` or `restricted` where the workloads allow it. |
| MongoDB credentials | Sample values in a Kubernetes Secret | A secrets manager; never in Git. |
| Images | `assembly-webapp:latest` | Pin by digest. |
| Backend traffic | HTTP from Envoy to the Services | NetworkPolicies; mesh mTLS if end-to-end encryption is required. |
| Envoy capacity | 1 replica per Gateway | Scale or autoscale per Gateway; dedicated Gateways scale alone. |
| Observability | Envoy access logs to stdout, Prometheus merge on | Collect logs and metrics; add tracing with a back end. |

Common changes:

| Change | Shared | Dedicated |
|--------|--------|-----------|
| Add an application | DNS + HTTPRoutes (wildcard covers the name) | Certificate, Gateway, DNS + HTTPRoutes |
| Renew a certificate | Replace `platformlab-wildcard-tls` | Replace the application's Secret |
| Remove an application | Delete its routes and namespace | Also delete its Gateway, IP and DNS record |

---

## 14. Recommendation

Start with **Option A, the shared Gateway**. It uses one Envoy and one IP, and a new application needs only DNS and HTTPRoutes. Use the individual-certificate variant (section 9.1) when one wildcard key for every host name is not acceptable.

Move an application to **Option B, a dedicated Gateway**, when it needs its own IP, its own proxy capacity, or its own change and fault domain. Istio makes this cheap: one more Gateway object, and `istiod` does the rest. Do not choose Option B only to get a separate certificate; a shared Gateway can already hold one listener per host name.

---

## 15. References

- [VKS Add-ons Release Notes (VCF 9.1)][ref-release]
- [Installing and Using Istio on VKS][ref-vks-istio]
- [Using Istio on VKS][ref-vks-using]
- [Istio 1.30: Kubernetes Gateway API][ref-istio-gateway-api]
- [Istio: Installing Gateways][ref-istio-gateways]
- [Kubernetes Gateway API][ref-gateway-api]
- [Gateway API: TLS Configuration][ref-gateway-tls]
- [Gateway API: Cross-Namespace Routing][ref-cross-namespace]
- [Gateway API: Hostnames][ref-hostnames]
- [Gateway API: GEP-1762 In-Cluster Gateway Deployments][ref-gep-1762]

[ref-release]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-1/release-notes/vks-addons-release-notes.html
[ref-vks-istio]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-0/managing-vsphere-kuberenetes-service-clusters-and-workloads/installing-standard-packages-on-tkg-service-clusters/installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x/installaing-and-using-istio.html
[ref-vks-using]: https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-service-administration-and-development/9-0/managing-vsphere-kuberenetes-service-clusters-and-workloads/installing-standard-packages-on-tkg-service-clusters/installing-standard-packages-on-tkg-cluster-using-tkr-for-vsphere-8-x/installaing-and-using-istio/using-istio.html
[ref-istio-gateway-api]: https://istio.io/v1.30/docs/tasks/traffic-management/ingress/gateway-api/
[ref-istio-gateways]: https://istio.io/latest/docs/setup/additional-setup/gateway/
[ref-gateway-api]: https://gateway-api.sigs.k8s.io/
[ref-gateway-tls]: https://gateway-api.sigs.k8s.io/guides/user-guides/tls/
[ref-cross-namespace]: https://gateway-api.sigs.k8s.io/guides/user-guides/multiple-ns/
[ref-hostnames]: https://gateway-api.sigs.k8s.io/docs/concepts/hostnames/
[ref-gep-1762]: https://gateway-api.sigs.k8s.io/geps/gep-1762/
