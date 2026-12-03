<!--
authors: "Julius M. Nicolescu, Qwen3-Coder-30B-A3B-Instruct-4bit, Qwen3.8-27B-8bit"
date: "2026-12-02"
description: Detailed guide to the VKS Contour static Gateway design in VCF 9.1.1 — provisioning model, traffic flow, DNS, wildcard versus individual TLS, certificate switching, validation and observed results.
keywords: VCF 9.1.1, VKS, Contour, Envoy, Gateway API, static provisioning, dynamic provisioning, GatewayClass, HTTPRoute, TLS, SNI, wildcard certificate
lang: en
-->

# Contour Gateway API: Provisioning and TLS Design

This guide explains how the **VKS Contour add-on** in VMware Cloud Foundation (VCF) 9.1.1 serves applications through **one shared Gateway API Gateway** per cluster. It covers **static provisioning**, the request path, the Envoy IP and DNS, and the choice between a **wildcard** certificate and **individual** application certificates.

Part of the [VKS First Steps](https://github.com/jmnicolescu/vks-first-steps) series, a hands-on collection for deploying and operating vSphere Kubernetes Service (VKS) on VMware Cloud Foundation. Contour gives the VKS clusters from [Create VKS Clusters](../44-create-vks-cluster/Readme.md) a shared HTTP and HTTPS entry point.

For the step-by-step installation, script usage and captured command output, see the **[short guide](./Readme.md)**.

| Readme |
|--------|
| [Short guide](./Readme.md) · [Detailed guide](./Readme-Detailed.md) |

## Project Overview

**Deployment objective:** Install cert-manager and Contour on `dev-cluster-01` and `qa-cluster-02`, and create one shared `contour-gateway` per cluster behind a single NSX VPC LoadBalancer IP. Then publish two applications through that Gateway over HTTPS, with HTTP redirected to HTTPS. Each VKS cluster gets one supported, shared ingress point for all its applications.

**Project scope:** Three ways to reach the same configuration (VCF CLI commands run by hand, Bash scripts that use the VCF CLI, or Bash scripts that apply `AddonInstall` and `AddonConfig` with kubectl), backed by step-by-step procedures, package values, Gateway and HTTPRoute manifests, certificate utilities, validation checks, as-built reports and screenshots.

| What | Where |
|------|-------|
| **Manual steps** – step-by-step VCF CLI installation with captured output | [Short guide](./Readme.md) + [`dev-cluster-01/deployment-files/`](./dev-cluster-01/deployment-files/) |
| **Add-on scripts** – create the contexts, then install and remove cert-manager and Contour with the VCF CLI or kubectl | [`dev-cluster-01/`](./dev-cluster-01/) · [`qa-cluster-02/`](./qa-cluster-02/) |
| **Application scripts** – deploy and remove the applications, and switch the Gateway between wildcard and individual TLS | [`deploy-assembly-webapp/`](./dev-cluster-01/deploy-assembly-webapp/) · [`deploy-mongo-express/`](./dev-cluster-01/deploy-mongo-express/) |
| **Certificate utilities** – create the lab CA, the wildcard certificate and the application certificates | [`utilities/`](./utilities/) |
| **Reporting scripts** – as-built reports of each application namespace and the shared Gateway | [`91-document-application-namespace.sh`](./dev-cluster-01/deploy-assembly-webapp/91-document-application-namespace.sh) (Assembly) · [`91-document-application-namespace.sh`](./dev-cluster-01/deploy-mongo-express/91-document-application-namespace.sh) (Mongo Express) |
| **Observed results** – listener, certificate, route and Envoy output from the saved reports | [Observed Results](#12-observed-results) |

This detailed guide explains the design and the TLS options. The [short guide](./Readme.md) covers installation, deployment, removal and troubleshooting.

---

## Contents

1. [Reference Environment](#1-reference-environment)
2. [Design Decisions](#2-design-decisions)
3. [Architecture and Traffic Flow](#3-architecture-and-traffic-flow)
4. [Static and Dynamic Gateway Provisioning](#4-static-and-dynamic-gateway-provisioning)
5. [Envoy IP and DNS Design](#5-envoy-ip-and-dns-design)
6. [Create the Shared Gateway](#6-create-the-shared-gateway)
7. [Option A: Wildcard TLS Certificate](#7-option-a-wildcard-tls-certificate)
8. [Option B: Individual TLS Certificates](#8-option-b-individual-tls-certificates)
9. [Wildcard and Individual TLS Compared](#9-wildcard-and-individual-tls-compared)
10. [Switch the TLS Mode](#10-switch-the-tls-mode)
11. [Validate the Configuration](#11-validate-the-configuration)
12. [Observed Results](#12-observed-results)
13. [Security and Operations](#13-security-and-operations)
14. [Recommendation](#14-recommendation)
15. [References](#15-references)

---

## 1. Reference Environment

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

| Setting | DEV | QA |
|---------|-----|----|
| VKS cluster / Supervisor namespace | `dev-cluster-01` / `dev-namespace` | `qa-cluster-02` / `qa-namespace` |
| Envoy LoadBalancer IP, 2026-11-18 (Centralized NSX VPC, requested) | `10.55.16.102` | `10.55.16.103` |
| Envoy LoadBalancer IP, 2026-12-02 (Distributed NSX VPC, provider-assigned) | `192.168.208.14` | Not captured |
| Gateway | `tanzu-system-ingress/contour-gateway` | `tanzu-system-ingress/contour-gateway` |
| Application namespaces | `dev-assembly-contour`, `dev-mongodb-contour` | `qa-assembly-contour`, `qa-mongodb-contour` |
| Ingress | Envoy behind NSX VPC load balancing | Same |

DEV and QA are separate clusters. They use the same resource names, but each has its own Gateway, Secrets and IP.

---

## 2. Design Decisions

The design answers three separate questions:

| Question | What controls it | Choice in this project |
|----------|------------------|------------------------|
| Which proxies serve the Gateway? | Contour package provisioning and `gatewayRef` | One static Contour and Envoy installation per cluster |
| Which certificate does HTTPS present? | The HTTPS listener's host name and TLS Secret | One wildcard listener, or one listener per application |
| Which application gets the request? | HTTPRoute host name, path, parent and backend | Application-owned routes for Assembly WebApp and Mongo Express |

Changing the certificate model changes only the Gateway listeners. It does not add Envoy replicas, a LoadBalancer or an IP.

The Contour package supports listener **ports 80 and 443** ([Contour package reference][ref-contour-package]). That limits ports, not listeners: individual mode runs four listeners on those two ports.

---

## 3. Architecture and Traffic Flow

### 3.1. Configuration Flow

The **control plane** (Contour) reads Kubernetes objects and configures Envoy. The **data plane** (Envoy) handles the requests. GatewayClass, Gateway and HTTPRoute are API objects, not hops on the request path.

```mermaid
flowchart TB
    INPUT["Installer script + package values"] --> ADDON["Supervisor<br/>AddonInstall + AddonConfig"]
    ADDON --> PACKAGE["VKS add-on reconciliation<br/>Deploy Contour and Envoy"]
    PACKAGE --> CONTOUR["Contour controller · 2 replicas"]
    PACKAGE --> ENVOY["Envoy Deployment · 2 replicas<br/>Accept client requests"]
    CONFIG["GatewayClass + Gateway<br/>TLS Secrets + application HTTPRoutes"] -.->|"Read and reconcile"| CONTOUR
    CONTOUR -.->|"Publish proxy configuration"| ENVOY
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef app fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef tls fill:#fff2d5,stroke:#a47519,color:#513600;
    class INPUT,ADDON,PACKAGE,CONTOUR platform;
    class CONFIG tls;
    class ENVOY app;
```

The Supervisor installs and maintains the package. Contour configures Envoy inside the workload cluster. Client requests go straight to Envoy through the LoadBalancer; they never pass through the Supervisor or Contour.

### 3.2. Request Flow

```mermaid
flowchart TB
    CLIENT["Client<br/>Assembly or Mongo Express host name"] --> VIP["Shared NSX VPC LoadBalancer IP<br/>One Envoy IP per cluster"]
    VIP --> ENVOY["Service/envoy → Envoy replicas<br/>HTTP :80 · HTTPS :443"]
    ENVOY -->|"Assembly route"| ASVC["assembly-service :8080"]
    ENVOY -->|"Mongo Express route"| MSVC["mongo-express-service :8081"]
    ASVC --> ASSEMBLY["Assembly · 3 replicas"]
    MSVC --> MONGOUI["Mongo Express · 2 replicas"]
    MONGOUI --> DATABASE["mongodb-service :27017<br/>MongoDB · 1 replica + 5Gi PVC"]
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef app fill:#eaf7ee,stroke:#318453,color:#153d24;
    class VIP,ENVOY platform;
    class ASVC,MSVC,ASSEMBLY,MONGOUI,DATABASE app;
```

Envoy terminates TLS and forwards plain HTTP to the Services. The Gateway's status address is the Envoy LoadBalancer IP.

### 3.3. Resource Responsibilities

| Resource | Responsibility | Location |
|----------|----------------|----------|
| AddonInstall | Release, target cluster and config template | Supervisor namespace |
| AddonConfig | Package values: `gatewayRef`, replicas, Envoy Service | Supervisor namespace |
| GatewayClass `contour` | Selects `projectcontour.io/gateway-controller` | Workload cluster (cluster-scoped) |
| Gateway `contour-gateway` | Listeners, TLS references and route admission | `tanzu-system-ingress` |
| TLS Secrets | Certificate chain and private key | `tanzu-system-ingress`, next to the Gateway |
| HTTPRoutes | Host name and path match; forward or redirect | Application namespace |
| Envoy Deployment and Service | Proxies and the shared external IP | `tanzu-system-ingress` |
| Application Deployments and Services | Backend pods and ports | Application namespace |

### 3.4. Where Each Setting Lives

| Concept | File | What to look at |
|---------|------|-----------------|
| Add-on installation | [`10-install-cert-manager-addon-vcf-cli.sh`](./dev-cluster-01/10-install-cert-manager-addon-vcf-cli.sh) · [`11-install-contour-addon-vcf-cli.sh`](./dev-cluster-01/11-install-contour-addon-vcf-cli.sh) · [`30-install-cert-manager-addon-kubectl.sh`](./dev-cluster-01/30-install-cert-manager-addon-kubectl.sh) · [`31-install-contour-addon-kubectl.sh`](./dev-cluster-01/31-install-contour-addon-kubectl.sh) | `CERT_MANAGER_RELEASE`, `CONTOUR_RELEASE`, `ENVOY_LB_IP`, target cluster |
| Supervisor resources | [`contour-addoninstall.yaml`](./dev-cluster-01/deployment-files/contour-addoninstall.yaml) · [`contour-addonconfig.yaml`](./dev-cluster-01/deployment-files/contour-addonconfig.yaml) | Release reference, cluster selector, `spec.values` |
| Static association and sizing | [`contour-data-values.yaml`](./dev-cluster-01/deployment-files/contour-data-values.yaml) | `gatewayRef`, replicas, `loadBalancerIP` |
| Initial Gateway | [`contour-gateway-resource.yaml`](./dev-cluster-01/deployment-files/contour-gateway-resource.yaml) | Controller name, wildcard listener, allowed routes |
| Assembly routes | [`13-dev-assembly-contour-httproute.yaml`](./dev-cluster-01/deploy-assembly-webapp/deployment-files/13-dev-assembly-contour-httproute.yaml) | `sectionName`, port 8080, redirect filter |
| Mongo Express routes | [`16-dev-mongodb-contour-httproute.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/16-dev-mongodb-contour-httproute.yaml) | Parent ports 443/80, port 8081, redirect filter |
| Wildcard switch | [`10-switch-to-wildcard-certificate.sh`](./dev-cluster-01/deploy-assembly-webapp/10-switch-to-wildcard-certificate.sh) | Wildcard host name, Secret, certificate name |
| Individual switch | [`11-switch-to-individual-certificates.sh`](./dev-cluster-01/deploy-assembly-webapp/11-switch-to-individual-certificates.sh) | Both FQDNs, both Secrets, four listeners |
| Last Gateway written by a switch | [`contour-gateway-resource.yaml`](./dev-cluster-01/deploy-assembly-webapp/deployment-files/contour-gateway-resource.yaml) (Assembly) · [`contour-gateway-resource.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/contour-gateway-resource.yaml) (Mongo Express) | Four listeners: the individual-mode Gateway |

---

## 4. Static and Dynamic Gateway Provisioning

### 4.1. Static Provisioning (VKS Contour Add-on)

With static provisioning, Contour and Envoy are deployed **before** any route exists. `gatewayRef` links them to one named Gateway. Creating another Gateway does **not** create another Envoy Deployment, LoadBalancer Service or IP.

Excerpt from [`contour-data-values.yaml`](./dev-cluster-01/deployment-files/contour-data-values.yaml):

```yaml
contour:
  configFileContents:
    gateway:
      gatewayRef:
        name: contour-gateway
        namespace: tanzu-system-ingress
  replicas: 2
envoy:
  service:
    type: LoadBalancer
    # Request this address from the LoadBalancer provider; allocation must be verified.
    loadBalancerIP: ""
    loadBalancerTLSTermination: false
  workload:
    type: Deployment
    replicas: 2
```

`replicas: 2` means two pods in one Deployment, not two Gateways. `loadBalancerIP` is empty by default, so the NSX VPC provider picks the address (section 5.1).

The package's `certificates.*` values secure Contour-to-Envoy traffic only. Application certificates are imported into Gateway TLS Secrets. cert-manager has Gateway API support on but `issuers: []`, so nothing renews the application certificates automatically.

### 4.2. Dynamic Provisioning (Upstream Contour)

In upstream Contour, a Gateway provisioner can create a separate Contour and Envoy for each Gateway, each with its own Service and IP. The project does not deploy that provisioner, and the VKS add-on does not offer it. See [Contour 1.33: Gateway API Support][ref-contour-133].

```mermaid
flowchart TB
    subgraph STATIC["Static · this project"]
        direction TB
        S["Package deploys Contour + Envoy"] --> R["gatewayRef selects contour-gateway"]
        R --> SHARED["Many HTTPRoutes<br/>One shared data plane and IP"]
    end
    subgraph DYNAMIC["Dynamic · upstream only"]
        direction TB
        P["Gateway provisioner"] --> G["Gateway A and Gateway B"]
        G --> INSTANCES["Contour + Envoy per Gateway<br/>Separate Services where supported"]
    end
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef tls fill:#fff2d5,stroke:#a47519,color:#513600;
    class S,R,SHARED platform;
    class P,G,INSTANCES tls;
```

### 4.3. Comparison

| Consideration | Static (VKS add-on) | Dynamic (upstream) |
|---------------|---------------------|--------------------|
| Envoy infrastructure | Deployed up front, shared | Created per Gateway |
| New Gateway creates Envoy / IP | No / No | Yes / Yes, if the load balancer supports it |
| Usual pattern | One Gateway, many HTTPRoutes | Many Gateways, separate data planes |
| Resources and operations | Lower | Higher |
| Isolation and scaling | Shared Envoy; isolation by host and route | Per-Gateway data plane and scaling |
| VKS add-on support | **Yes — used here** | **No** |

| Model | Advantages | Disadvantages |
|-------|------------|---------------|
| **Static** | Fewer proxies, simpler day-2 operations, central TLS and routing, fits the managed add-on | Shared failure and scaling domain; no per-Gateway Envoy or IP |
| **Dynamic** | Per-Gateway isolation, separate IPs and scaling | More proxies, IPs and operational work; not available in the VKS add-on |

**Decision:** Use static provisioning with **one shared Gateway per cluster** and separate HTTPRoutes per application. Do not create another Gateway just to get another host name or certificate.

---

## 5. Envoy IP and DNS Design

### 5.1. Envoy LoadBalancer IP

Each cluster has one Envoy IP. It comes from the external IP range of the Supervisor's networking model. The install scripts leave `ENVOY_LB_IP` empty and carry a commented request for each model:

| Supervisor networking | External LoadBalancer range | DEV request | QA request | Lab result |
|-----------------------|-----------------------------|-------------|------------|------------|
| [Distributed NSX VPC](../10-enable-supervisor-with-distributed-nsx-vpc/Readme.md) | `192.168.208.0/24` | `192.168.208.102` | `192.168.208.103` | 2026-12-02, no request: DEV got `192.168.208.14` |
| [Centralized NSX VPC](../20-enable-supervisor-with-centralized-nsx-vpc/Readme.md) | `10.55.16.0/24` | `10.55.16.102` | `10.55.16.103` | 2026-11-18, requested: DEV `10.55.16.102`, QA `10.55.16.103` |
| [VDS networking](../30-enable-supervisor-with-vds-networking/Readme.md) | `192.168.197.30`–`192.168.197.199` | `192.168.197.102` | `192.168.197.103` | Not tested |

| Choice | Advantage | Cost |
|--------|-----------|------|
| **Provider-assigned** (`ENVOY_LB_IP=""`) | Works on any Supervisor without planning | DNS must follow the assigned IP after every reinstall |
| **Requested** (`ENVOY_LB_IP=<ip>`) | Stable DNS records | The IP must be free and inside the range; script `31` waits for that exact IP |

### 5.2. DNS Records

All application names in a cluster point to its Envoy IP.

| Name | DEV | QA |
|------|-----|----|
| Gateway (A record → Envoy IP) | `dev-contour-gateway.platformlab.vcf` | `qa-contour-gateway.platformlab.vcf` |
| Assembly WebApp (CNAME) | `dev-assembly-contour.platformlab.vcf` | `qa-assembly-contour.platformlab.vcf` |
| Mongo Express (CNAME) | `dev-mongo-express-contour.platformlab.vcf` | `qa-mongo-express-contour.platformlab.vcf` |

Records used in the 2026-11-18 run:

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

With a provider-assigned IP, change only the A record; the CNAMEs stay. A CNAME changes only DNS. The browser still sends the original name in TLS SNI and the HTTP `Host` header, so DNS, certificate SANs, listeners and routes must all use the same `*-contour` names.

---

## 6. Create the Shared Gateway

The installer writes [`contour-gateway-resource.yaml`](./dev-cluster-01/deployment-files/contour-gateway-resource.yaml) with **two resources**: the cluster-scoped `GatewayClass/contour` and the namespaced `Gateway/contour-gateway`. The Gateway name must match `gatewayRef`.

```yaml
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
  name: contour-gateway
  namespace: tanzu-system-ingress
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
```

| Point | Why it matters |
|-------|----------------|
| `GatewayClass` is cluster-scoped | Create it once. Check an existing one before you change it. |
| `controllerName` | Must be `projectcontour.io/gateway-controller`, the controller the add-on installs. |
| `allowedRoutes.namespaces.from: All` | Lets routes in any namespace attach. Use a selector in production. |
| `kubectl apply` vs `kubectl replace` | The installer **applies** both resources. The switch scripts **replace** the Gateway only. |

The commands to create the Secret and apply this manifest are in [short guide section 5.7](./Readme.md#57-create-the-shared-gateway).

---

## 7. Option A: Wildcard TLS Certificate

One wildcard certificate, one TLS Secret and one HTTPS listener serve both applications.

### 7.1. Script Settings

From [`10-switch-to-wildcard-certificate.sh`](./dev-cluster-01/deploy-assembly-webapp/10-switch-to-wildcard-certificate.sh):

```bash
CLUSTER_NAME=dev-cluster-01
GATEWAY_NAME=contour-gateway
GATEWAY_CLASS_NAME=contour
GATEWAY_NAMESPACE=tanzu-system-ingress

WILDCARD_HOSTNAME='*.platformlab.vcf'
CERTIFICATE_NAME=wildcard.platformlab.vcf
TLS_SECRET_NAME=platformlab-wildcard-tls
```

The script reads `wildcard.platformlab.vcf.cer.plusCA` and its private key from its own `certificates/` folder.

### 7.2. TLS Secret and Listener

```bash
# Create or update the wildcard TLS Secret
kubectl create secret tls "${TLS_SECRET_NAME}" \
  --cert="${SERVER_CERTIFICATE_CHAIN_PATH}" \
  --key="${SERVER_PRIVATE_KEY_PATH}" \
  --namespace="${GATEWAY_NAMESPACE}" \
  --dry-run=client -o yaml | kubectl apply -f -
```

```yaml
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
```

`*.platformlab.vcf` covers exactly one label, such as `dev-assembly-contour.platformlab.vcf`. It does not cover `platformlab.vcf` or `app.dev.platformlab.vcf`.

### 7.3. Application HTTPRoutes

Each application has two routes: one forwards HTTPS to the backend, one redirects HTTP to HTTPS. Routes never hold certificates; the Gateway does.

**Assembly WebApp** — [`13-dev-assembly-contour-httproute.yaml`](./dev-cluster-01/deploy-assembly-webapp/deployment-files/13-dev-assembly-contour-httproute.yaml):

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: assembly-httproute
  namespace: dev-assembly-contour
spec:
  parentRefs:
    - name: contour-gateway
      namespace: tanzu-system-ingress
      sectionName: https
  hostnames:
    - dev-assembly-contour.platformlab.vcf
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
  namespace: dev-assembly-contour
spec:
  parentRefs:
    - name: contour-gateway
      namespace: tanzu-system-ingress
      sectionName: http
  hostnames:
    - dev-assembly-contour.platformlab.vcf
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

**Mongo Express** — [`16-dev-mongodb-contour-httproute.yaml`](./dev-cluster-01/deploy-mongo-express/deployment-files/16-dev-mongodb-contour-httproute.yaml):

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: mongo-express-httproute
  namespace: dev-mongodb-contour
spec:
  parentRefs:
    - name: contour-gateway
      namespace: tanzu-system-ingress
      port: 443
  hostnames:
    - dev-mongo-express-contour.platformlab.vcf
  rules:
    - matches:
        - path:
            type: PathPrefix
            value: /
      backendRefs:
        - name: mongo-express-service
          port: 8081
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: mongo-express-http-redirect
  namespace: dev-mongodb-contour
spec:
  parentRefs:
    - name: contour-gateway
      namespace: tanzu-system-ingress
      port: 80
  hostnames:
    - dev-mongo-express-contour.platformlab.vcf
  rules:
    - matches:
        - path:
            type: PathPrefix
            value: /
      filters:
        - type: RequestRedirect
          requestRedirect:
            scheme: https
            port: 443
            statusCode: 301
```

| Field | Meaning |
|-------|---------|
| `parentRefs.name` / `namespace` | The shared Gateway, across the namespace boundary. |
| Assembly `sectionName` | Picks the listener by name (`https` or `http`). |
| Mongo Express `port` | Picks listeners by port; the host name then selects the matching listener. |
| `hostnames` | The application FQDN; must intersect the listener host name. |
| `backendRefs.port` | The internal Service port (8080 or 8081), not 443. |
| `RequestRedirect` | Returns 301 to HTTPS; this route does not forward traffic. |

### 7.4. Advantages and Disadvantages

| Advantages | Disadvantages |
|------------|---------------|
| One certificate and one Secret | A leaked key affects every covered host name |
| Easy onboarding of new applications | One renewal date for all applications |
| Fewer listeners | Central ownership may not suit every team |
| Works with any number of HTTPRoutes | Broad scope may break stricter trust boundaries |

---

## 8. Option B: Individual TLS Certificates

Each application gets its own certificate and HTTPS listener. The Gateway, Envoy proxies and IP stay the same. Envoy uses **SNI** (the host name the client sends in the TLS handshake) to pick the certificate. Then the HTTPRoute picks the backend.

```mermaid
flowchart TB
    CLIENT["Client connects to shared IP :443<br/>Sends host name in SNI"] --> ENVOY["Same Envoy replicas"]
    ENVOY --> SNI{"Which host name?"}
    SNI -->|"Assembly"| A["Listener https<br/>Secret assembly-tls"]
    SNI -->|"Mongo Express"| M["Listener https-mongo-express<br/>Secret mongo-express-tls"]
    A --> AR["Assembly HTTPRoute<br/>assembly-service :8080"]
    M --> MR["Mongo Express HTTPRoute<br/>mongo-express-service :8081"]
    classDef platform fill:#e8f1ff,stroke:#2864ad,color:#102d50;
    classDef app fill:#eaf7ee,stroke:#318453,color:#153d24;
    classDef tls fill:#fff2d5,stroke:#a47519,color:#513600;
    class ENVOY platform;
    class A,M tls;
    class AR,MR app;
```

### 8.1. Script Settings

From [`11-switch-to-individual-certificates.sh`](./dev-cluster-01/deploy-assembly-webapp/11-switch-to-individual-certificates.sh):

```bash
CLUSTER_NAME=dev-cluster-01
GATEWAY_NAME=contour-gateway
GATEWAY_CLASS_NAME=contour
GATEWAY_NAMESPACE=tanzu-system-ingress

ASSEMBLY_FQDN=dev-assembly-contour.platformlab.vcf
ASSEMBLY_TLS_SECRET=assembly-tls

MONGO_FQDN=dev-mongo-express-contour.platformlab.vcf
MONGO_TLS_SECRET=mongo-express-tls
```

Put **both** application certificates in the script's own `certificates/` folder. Running the switch from the Assembly folder also changes TLS for Mongo Express.

### 8.2. TLS Secrets

```bash
# Create or update one TLS Secret per application
kubectl create secret tls "${ASSEMBLY_TLS_SECRET}" \
  --cert="${CERTIFICATES_DIR}/${ASSEMBLY_FQDN}.cer.plusCA" \
  --key="${CERTIFICATES_DIR}/${ASSEMBLY_FQDN}.key" \
  --namespace="${GATEWAY_NAMESPACE}" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret tls "${MONGO_TLS_SECRET}" \
  --cert="${CERTIFICATES_DIR}/${MONGO_FQDN}.cer.plusCA" \
  --key="${CERTIFICATES_DIR}/${MONGO_FQDN}.key" \
  --namespace="${GATEWAY_NAMESPACE}" \
  --dry-run=client -o yaml | kubectl apply -f -
```

### 8.3. Gateway Listeners

Four listeners on two ports: two HTTP on 80, two HTTPS on 443.

```yaml
listeners:
  - name: http
    hostname: dev-assembly-contour.platformlab.vcf
    protocol: HTTP
    port: 80
    allowedRoutes:
      namespaces:
        from: All
  - name: http-mongo-express
    hostname: dev-mongo-express-contour.platformlab.vcf
    protocol: HTTP
    port: 80
    allowedRoutes:
      namespaces:
        from: All
  - name: https
    hostname: dev-assembly-contour.platformlab.vcf
    protocol: HTTPS
    port: 443
    tls:
      mode: Terminate
      certificateRefs:
        - group: ""
          kind: Secret
          name: assembly-tls
    allowedRoutes:
      namespaces:
        from: All
  - name: https-mongo-express
    hostname: dev-mongo-express-contour.platformlab.vcf
    protocol: HTTPS
    port: 443
    tls:
      mode: Terminate
      certificateRefs:
        - group: ""
          kind: Secret
          name: mongo-express-tls
    allowedRoutes:
      namespaces:
        from: All
```

The routes need no change between modes. Assembly keeps `sectionName: https` and `http`, which exist in both modes. Mongo Express selects by port, and its host name picks the `*-mongo-express` listeners in individual mode.

### 8.4. Advantages and Disadvantages

| Advantages | Disadvantages |
|------------|---------------|
| Independent certificate and key rotation | More Secrets and listeners to manage |
| A leaked key affects one application only | More certificate issuance and renewal work |
| Separate certificate ownership per team | Each new application needs Gateway changes |
| SNI picks the right certificate on one IP | Host name and `sectionName` mistakes are easier to make |

---

## 9. Wildcard and Individual TLS Compared

| Category | Wildcard TLS | Individual certificates |
|----------|--------------|-------------------------|
| Provisioning | Static | Static |
| Gateways / Envoy Deployments / replicas | 1 / 1 / 2 | 1 / 1 / 2 |
| External IPs per cluster | 1 | 1 |
| Listeners (ports) | 2 (80, 443) | 4 (80, 443) |
| TLS Secrets in use | `platformlab-wildcard-tls` | `assembly-tls`, `mongo-express-tls` |
| Certificate scope | `*.platformlab.vcf` | One FQDN each |
| Onboarding effort | Low | Medium |
| Renewal | Central | Per application |
| Key compromise impact | Every name under the wildcard | One application |
| Best fit | Platform-owned DEV and QA ingress | Applications that need separate certificate control |

**Key point:** The TLS model does not change the provisioning model. Individual certificates add no Gateways, proxies or IPs.

Secrets from the previous mode stay in the cluster after a switch. Only the Secrets that the active listeners reference are used.

---

## 10. Switch the TLS Mode

Both switch scripts stop on errors, refresh the workload context, import the TLS Secrets, write a complete Gateway manifest and run `kubectl replace`. They change neither the package values nor the HTTPRoutes. They print a status snapshot straight away; they do not wait for reconciliation or test traffic.

```mermaid
sequenceDiagram
    autonumber
    participant Operator
    participant Script as Switch script 10 or 11
    participant API as Workload Kubernetes API
    participant Contour
    participant Envoy
    Operator->>Script: Run the script
    Script->>API: Import TLS Secrets
    Script->>API: Replace the Gateway
    API-->>Script: Update accepted
    Script-->>Operator: Listener snapshot<br/>(stale = Pending)
    Note over API,Envoy: Reconciliation is asynchronous
    Contour->>API: Observe the change
    Contour->>Envoy: Update listeners and certificates
    Contour->>API: Report new conditions
    Operator->>API: Verify listeners and routes
    Operator->>Envoy: Test TLS and HTTP redirects
```

### 10.1. Procedure

```bash
# From dev-cluster-01: save the current Gateway and routes first
kubectl config use-context dev-cluster-01:dev-cluster-01
kubectl get gateway contour-gateway -n tanzu-system-ingress -o yaml > gateway-before-tls-switch.yaml
kubectl get httproute -n dev-assembly-contour -o yaml > assembly-routes-before-tls-switch.yaml
kubectl get httproute -n dev-mongodb-contour -o yaml > mongo-routes-before-tls-switch.yaml

# Switch to individual certificates
bash ./deploy-assembly-webapp/11-switch-to-individual-certificates.sh

# Or switch back to the wildcard certificate
bash ./deploy-assembly-webapp/10-switch-to-wildcard-certificate.sh
```

Each script writes the new Gateway to its own `deployment-files/contour-gateway-resource.yaml` before `kubectl replace`.

| After switching to | Verify |
|--------------------|--------|
| Wildcard | `platformlab-wildcard-tls`, two listeners, both HTTPS routes **and both redirect routes** accepted (section 12.3) |
| Individual | `assembly-tls`, `mongo-express-tls`, four listeners, all routes accepted, each SNI name returns its own certificate |

For QA, run the same scripts with the QA values. They change only the QA cluster's Gateway. The copies in [`deploy-mongo-express/`](./dev-cluster-01/deploy-mongo-express/) do the same cluster-wide change; run one copy.

### 10.2. Rollback

Rerun the previous mode's script with its certificates in place, then revalidate. A leftover wildcard Secret alone does not bring the wildcard listener back.

> **Note:** The installer and both switch scripts all write a Gateway manifest for the **same** live Gateway. The last one applied wins. Rerunning the installer restores wildcard mode. Agree on one owner for the Gateway.

---

## 11. Validate the Configuration

Run from `dev-cluster-01/` in the workload context. For QA, use `qa-cluster-02/`, `qa-cluster-02:qa-cluster-02` and the QA names.

### 11.1. GatewayClass, Gateway and Envoy

```bash
# Gateway objects and conditions
kubectl config use-context dev-cluster-01:dev-cluster-01
kubectl get gatewayclass contour -o yaml
kubectl get gateway contour-gateway -n tanzu-system-ingress -o yaml

# Envoy Service and the Gateway address
kubectl get svc -n tanzu-system-ingress -o wide
kubectl get gateway contour-gateway -n tanzu-system-ingress \
  -o jsonpath='{.status.addresses[*].value}{"\n"}'
```

Compare each condition's `observedGeneration` with the object's `metadata.generation`. An older `True` does not prove the newest configuration is ready.

| Observation | Meaning |
|-------------|---------|
| API command succeeds | Kubernetes stored the change. |
| Listener `Accepted=True` | Contour accepts the listener. |
| Listener `ResolvedRefs=True` | The TLS Secret and other references resolve. |
| Gateway / listener `Programmed=True` | Contour has programmed Envoy. |
| HTTPRoute `Accepted=True` / `ResolvedRefs=True` | The route attached and its backend resolves. |
| Trusted request succeeds | Host name, certificate, route and backend all work together. |

### 11.2. TLS Secrets and HTTPRoutes

```bash
# Secrets next to the Gateway
kubectl get secret platformlab-wildcard-tls assembly-tls mongo-express-tls \
  -n tanzu-system-ingress --ignore-not-found

# Route status and backends
kubectl get httproute -A
kubectl get httproute assembly-httproute assembly-http-redirect -n dev-assembly-contour -o yaml
kubectl get httproute mongo-express-httproute mongo-express-http-redirect -n dev-mongodb-contour -o yaml
kubectl get endpointslices -n dev-assembly-contour
kubectl get endpointslices -n dev-mongodb-contour
kubectl get pvc -n dev-mongodb-contour
```

### 11.3. HTTPS and SNI

```bash
# Assigned Envoy IP
LB_IP=$(kubectl get svc envoy -n tanzu-system-ingress -o jsonpath='{.status.loadBalancer.ingress[0].ip}')

# HTTPS with the lab CA; HTTP should return 301
curl --cacert ../utilities/certificates/ca_platformlab_vcf.crt \
  --resolve dev-assembly-contour.platformlab.vcf:443:${LB_IP} \
  https://dev-assembly-contour.platformlab.vcf/
curl -I --resolve dev-assembly-contour.platformlab.vcf:80:${LB_IP} \
  http://dev-assembly-contour.platformlab.vcf/

# Certificate returned for each SNI name
openssl s_client -connect ${LB_IP}:443 -servername dev-assembly-contour.platformlab.vcf </dev/null \
  2>/dev/null | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
openssl s_client -connect ${LB_IP}:443 -servername dev-mongo-express-contour.platformlab.vcf </dev/null \
  2>/dev/null | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
```

Wildcard mode returns the wildcard certificate for both names; individual mode returns each application's own certificate. The full test set is in [short guide section 8.3](./Readme.md#83-https-and-sni-tests).

---

## 12. Observed Results

The output below comes from the reports written by `91-document-application-namespace.sh` in `dev-cluster-01`, on 2026-11-18 (Centralized NSX VPC) and 2026-12-02 (Distributed NSX VPC). The listener summaries from the switch scripts, for DEV and QA in both modes, are in [short guide section 7.3](./Readme.md#73-tls-switch-output).

### 12.1. Gateway and Envoy

2026-12-02, provider-assigned IP:

```text
NAMESPACE              NAME              CLASS     ADDRESS          PROGRAMMED   AGE
tanzu-system-ingress   contour-gateway   contour   192.168.208.14   True         4m24s

NAME              TYPE           CLUSTER-IP      EXTERNAL-IP      PORT(S)                      AGE
service/contour   ClusterIP      10.103.126.83   <none>           8001/TCP                     4m52s
service/envoy     LoadBalancer   10.109.16.85    192.168.208.14   80:32109/TCP,443:30650/TCP   4m52s
```

2026-11-18, requested IP `10.55.16.102`:

```text
NAMESPACE              NAME              CLASS     ADDRESS        PROGRAMMED   AGE
tanzu-system-ingress   contour-gateway   contour   10.55.16.102   True         3m53s

NAME              TYPE           CLUSTER-IP       EXTERNAL-IP    PORT(S)                      AGE
service/contour   ClusterIP      10.102.162.191   <none>         8001/TCP                     6m21s
service/envoy     LoadBalancer   10.98.219.47     10.55.16.102   80:31836/TCP,443:31273/TCP   6m16s
```

In both runs the Gateway address is the Envoy LoadBalancer IP, and Contour and Envoy each ran `2/2`.

### 12.2. Certificates Served

Wildcard mode, Secret `platformlab-wildcard-tls`:

```text
subject=C=GB, ST=Greater London, L=London, O=PLATFORMLAB, OU=Digital Technology, CN=*.platformlab.vcf
issuer=C=GB, ST=Greater London, L=London, O=PLATFORMLAB, OU=PRIVATE CA, CN=CA.platformlab.vcf
notBefore=Nov 17 01:42:13 2026 GMT
notAfter=Nov 14 01:42:13 2036 GMT
X509v3 Subject Alternative Name:
    DNS:*.platformlab.vcf
```

Individual mode, Secrets `assembly-tls` and `mongo-express-tls`:

```text
subject=C=GB, ST=Greater London, L=London, O=PLATFORMLAB, OU=Digital Technology, CN=dev-assembly-contour.platformlab.vcf
issuer=C=GB, ST=Greater London, L=London, O=PLATFORMLAB, OU=PRIVATE CA, CN=CA.platformlab.vcf
notBefore=Nov 17 10:17:55 2026 GMT
notAfter=Nov 14 10:17:55 2036 GMT
X509v3 Subject Alternative Name:
    DNS:dev-assembly-contour.platformlab.vcf

subject=C=GB, ST=Greater London, L=London, O=PLATFORMLAB, OU=Digital Technology, CN=dev-mongo-express-contour.platformlab.vcf
issuer=C=GB, ST=Greater London, L=London, O=PLATFORMLAB, OU=PRIVATE CA, CN=CA.platformlab.vcf
notBefore=Nov 17 10:18:02 2026 GMT
notAfter=Nov 14 10:18:02 2036 GMT
X509v3 Subject Alternative Name:
    DNS:dev-mongo-express-contour.platformlab.vcf
```

### 12.3. HTTPRoute Status

In wildcard mode, the Assembly redirect route was **rejected** in both runs. From the 2026-12-02 report:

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

| Report | HTTPS route | Redirect route |
|--------|-------------|----------------|
| **Assembly — wildcard**<br>[`2026-12-02`](./dev-cluster-01/deploy-assembly-webapp/output-2026-12-02/dev-assembly-contour-report-wildcard-tls.txt) · [`2026-11-18`](./dev-cluster-01/deploy-assembly-webapp/output-2026-11-18/dev-assembly-contour-report-wildcard-tls.txt) | Accepted | **Rejected** (`NoMatchingListenerHostname`) |
| **Assembly — individual**<br>[`2026-12-02`](./dev-cluster-01/deploy-assembly-webapp/output-2026-12-02/dev-assembly-contour-report-individual-tls.txt) · [`2026-11-18`](./dev-cluster-01/deploy-assembly-webapp/output-2026-11-18/dev-assembly-contour-report-individual-tls.txt) | Accepted | Accepted |
| **Mongo Express — wildcard**<br>[`2026-12-02`](./dev-cluster-01/deploy-mongo-express/output-2026-12-02/dev-mongodb-contour-report-wildcard-tls.txt) · [`2026-11-18`](./dev-cluster-01/deploy-mongo-express/output-2026-11-18/dev-mongodb-contour-report-wildcard-tls.txt) | Accepted | **Rejected** (`NoMatchingListenerHostname`) |
| **Mongo Express — individual**<br>[`2026-12-02`](./dev-cluster-01/deploy-mongo-express/output-2026-12-02/dev-mongodb-contour-report-individual-tls.txt) · [`2026-11-18`](./dev-cluster-01/deploy-mongo-express/output-2026-11-18/dev-mongodb-contour-report-individual-tls.txt) | Accepted | Accepted |

> **Note:** The wildcard listener summary shows all listeners `True`, yet the redirect route was rejected. Listener health does not prove route health. The reports do not show the cause or a fix; check the redirect route every time you switch to wildcard mode.

### 12.4. Application Workloads

From the 2026-12-02 reports:

```text
NAME                                  READY   UP-TO-DATE   AVAILABLE   AGE   CONTAINERS        IMAGES
deployment.apps/assembly-deployment   3/3     3            3           52s   assembly-webapp   jmnicolescu/assembly-webapp:latest

NAME                                       READY   UP-TO-DATE   AVAILABLE   AGE   CONTAINERS      IMAGES
deployment.apps/mongo-express-deployment   2/2     2            2           35s   mongo-express   mongo-express:1.0.2
deployment.apps/mongodb-deployment         1/1     1            1           67s   mongodb         mongo:8.0

NAME                          ADDRESSTYPE   PORTS   ENDPOINTS                         AGE
assembly-service-24npr        IPv4          8080    10.95.5.10,10.95.4.7,10.95.3.10   53s
mongo-express-service-qgvdq   IPv4          8081    10.95.5.12,10.95.4.8              35s
mongodb-service-mj5ts         IPv4          27017   10.95.5.11                        67s
```

The 2026-11-18 reports show the same replica counts and images.

### 12.5. Summary

| Item | Wildcard (script 10) | Individual (script 11) |
|------|----------------------|------------------------|
| Gateway | `tanzu-system-ingress/contour-gateway` | Same |
| Listeners (ports) | 2 (80, 443) | 4 (80, 443) |
| HTTPS host names | `*.platformlab.vcf` | Exact Assembly and Mongo Express FQDNs |
| TLS Secrets | `platformlab-wildcard-tls` | `assembly-tls`, `mongo-express-tls` |
| Listener conditions (DEV and QA) | All `True` | All `True` |
| Redirect routes (2026-11-18 and 2026-12-02) | **Rejected** | Accepted |
| Extra external IP | No | No |

The results confirm static Contour supports **more than two listeners on two ports**. The reports contain no end-to-end request test; the screenshots in [short guide section 11](./Readme.md#11-screenshots-and-as-built-reports) show both applications served over HTTPS.

---

## 13. Security and Operations

| Topic | Guidance |
|-------|----------|
| Route attachment | `from: All` suits a lab. Use a namespace selector in production. |
| TLS Secret location | Secrets live in `tanzu-system-ingress`. Cross-namespace certificate references need explicit permission. |
| Certificate chain | `.cer.plusCA` must hold the leaf, then the intermediates, in order. |
| Wildcard coverage | One DNS label only. |
| Private keys | Restrict file and Secret access; enable Secret encryption and auditing. Keep keys out of version control. |
| Shared failure domain | Individual certificates do not isolate Envoy or the load balancer. Both applications share two Envoy replicas. |
| HTTP to HTTPS | Port 80 alone does not redirect. The redirect HTTPRoute must be accepted; verify the 301. |
| Controller limits | Check listener conflicts and supported features against the installed VKS package, not upstream Contour. |
| Gateway ownership | The installer and both switch scripts write the same Gateway. Keep one owner and version the changes. |
| Renewal | The scripts import certificates from disk. cert-manager has no Issuer here, so nothing renews them automatically. |
| Envoy IP | A provider-assigned IP can change on reinstall. Request a fixed IP (section 5.1) for stable DNS. |

---

## 14. Recommendation

For **DEV and QA**, keep the VKS Contour add-on in **static provisioning** mode, with **one shared Gateway and one NSX VPC LoadBalancer IP per cluster**. Publish each application through its **own HTTPRoutes**.

- Use **wildcard TLS** as the simple default for platform-owned lab services. Check the redirect routes after every switch to wildcard mode (section 12.3).
- Use **individual TLS** when an application needs its own certificate owner, renewal or key isolation.
- Request a fixed Envoy IP from your Supervisor's external range when DNS must stay stable (section 5.1).
- Do **not** add a second Gateway just for another host name or certificate.
- If you need a truly separate IP or Envoy data plane, evaluate a separately supported ingress design. Do not assume the VKS add-on supports dynamic provisioning.

Keep the `*-contour.platformlab.vcf` names and the current route parent selections.

---

## 15. References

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
