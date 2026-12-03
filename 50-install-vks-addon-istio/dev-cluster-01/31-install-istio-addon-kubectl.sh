#!/bin/bash
#-------------+-----------------------------------------------------------------------------+
# Script Name | 31-install-istio-addon-kubectl.sh                                           |
# Updated     | 2026-12-02                                                                  |
# Version     | 1.5                                                                         |
# VCF Version | 9.1.1.0-545627-2026-09                                                      |
# Description | Install Istio and a shared HTTP/HTTPS Gateway using kubectl.                |
#-------------+-----------------------------------------------------------------------------+

#-------------+-----------------------------------------------------------------------------+
# Requirement | Details                                                                     |
#-------------+-----------------------------------------------------------------------------+
# Runtime     | Bash on macOS/Linux.                                                        |
# Tools       | VCF CLI 9.1.1, kubectl and standard shell utilities.                        |
# Access      | Authenticated Supervisor and workload kubeconfig contexts.                  |
# Tools       | sed to embed Istio values in the AddonConfig manifest.                      |
# Inputs      | Set cluster, release, Gateway, requested IP and certificate paths.          |
# Permissions | Manage AddonConfig, AddonInstall, namespaces, TLS Secrets and Gateways.     |
# Files       | Wildcard key and certificate chain in certificates; write deployment-files. |
# Behavior    | Waits for AddonConfig, ClusterAddon and Gateway readiness.                  |
#-------------+-----------------------------------------------------------------------------+
set -eo pipefail

# Note on Static LoadBalancer IP request
# 10. Supervisor with Distributed NSX VPC Networking
#     VPC uses the NSX connectivity profile distributed-tgw-connectivity-profile, whose only external IP block is mgmt-vpc-external (192.168.208.0/24).
#     The configured external LoadBalancer range is 192.168.208.0/24.
# 20. Supervisor with Centralized NSX VPC Networking
#     VPC uses the NSX connectivity profile centralized-tgw-connectivity-profile, whose only external IP block is mgmt-vpc-external (10.55.16.0/20).
#     The configured external LoadBalancer range is 10.55.16.0/24
# 30. Supervisor Enablement with VDS Networking
#     Foundation Load Balancer virtual IP addresses 192.168.197.30 - 192.168.197.199

CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01

ADDON_NAMESPACE=vmware-system-vks-public
ISTIO_RELEASE=istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1

READY_TIMEOUT=10m
ENVOY_LB_IP=""

# Static LoadBalancer IP request — subject to VKS LoadBalancer provider support
# The package maps this request to Service spec.loadBalancerIP; verify the assigned address.

# Supervisor with Centralized NSX VPC Networking
# ENVOY_LB_IP=10.55.16.104

# Supervisor with Distributed NSX VPC Networking
# ENVOY_LB_IP=192.168.208.104

# Supervisor Enablement with VDS Networking
# ENVOY_LB_IP=192.168.197.104

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)
DEPLOYMENT_FILES=${SCRIPT_DIR}/deployment-files
CERTIFICATES_DIR=${SCRIPT_DIR}/certificates
mkdir -p "${DEPLOYMENT_FILES}"

APP_FQDN=wildcard.platformlab.vcf
SERVER_PRIVATE_KEY_PATH=${CERTIFICATES_DIR}/${APP_FQDN}.key
SERVER_CERTIFICATE_CHAIN_PATH=${CERTIFICATES_DIR}/${APP_FQDN}.cer.plusCA

GATEWAY_NAME=istio-gateway
GATEWAY_NAMESPACE=istio-gateway

# ------------------------------------------------------------------------------------------------------------
# Install Istio Addon using kubectl
#
# NAMESPACE           vmware-system-vks-public
# ADDONNAME           istio
# VERSION             1.30.0+vmware.1-vks.1
# ADDON-RELEASE-NAME  istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1
# PACKAGE             istio.kubernetes.vmware.com.1.30.0-vmware.1-vks.1  
# ------------------------------------------------------------------------------------------------------------

echo "Refresh Supervisor authentication."
vcf context refresh ${CONTEXT_NAME} >/dev/null
 
echo "Select the target Supervisor namespace."
kubectl config use-context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}

echo "Check the pinned Istio release before installation."
kubectl get addonrelease ${ISTIO_RELEASE} -n ${ADDON_NAMESPACE}

# Read the expected configuration definition from the pinned release.
ISTIO_CONFIG_DEFINITION=$(kubectl get addonrelease ${ISTIO_RELEASE} -n ${ADDON_NAMESPACE} \
    -o jsonpath='{.spec.addonConfigDefinitionRef.namespace}{"/"}{.spec.addonConfigDefinitionRef.name}')
if [[ ${ISTIO_CONFIG_DEFINITION} != ?*/?* ]]; then
    echo "No configuration definition found for Istio release ${ISTIO_RELEASE}." >&2
    exit 1
fi

# Basic Istio deployment settings
#-----------------------------------+---------------+------------------------------------------------+
# Setting                           | Recommended   | Purpose                                        |
#-----------------------------------+---------------+------------------------------------------------+
# ambientMode.enabled               | false         | Use traditional sidecar mesh.                  |
# enableGatewayAPIInference         | false         | AI inference extension not required.           |
# enableStrictMTLS                  | false         | Disable strict mTLS initially.                 |
# gateways.ingress.enabled          | false         | Disable traditional Istio ingress gateway.     |
# gateways.egress.enabled           | false         | Disable dedicated egress gateway.              |
# istioCNI.enabled                  | true          | Enable CNI-based traffic interception.         |
# meshConfig.accessLogFile          | /dev/stdout   | Enable Envoy access logging.                   |
# meshConfig.enablePrometheusMerge  | true          | Merge application and Envoy metrics.           |
# meshConfig.enableTracing          | false         | Enable later with a tracing backend.           |
# pilot.replicas                    | 2             | Deploy two Istio control-plane replicas.       |
#-----------------------------------+---------------+------------------------------------------------+

cat << 'EOF' > "${DEPLOYMENT_FILES}/${GATEWAY_NAMESPACE}-api-data-values.yaml"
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
EOF

echo "Write the Istio AddonConfig manifest."
cat << EOF > "${DEPLOYMENT_FILES}/istio-addon-config.yaml"
apiVersion: addons.kubernetes.vmware.com/v1alpha1
kind: AddonConfig
metadata:
  name: ${CLUSTER_NAME}-istio
  namespace: ${CLUSTER_NAMESPACE}
spec:
  # The AddonInstall controller sets clusterName and addonConfigDefinitionRef.
  values:
EOF

echo "Include the saved Istio values in the AddonConfig."
sed 's/^/    /' "${DEPLOYMENT_FILES}/${GATEWAY_NAMESPACE}-api-data-values.yaml" >> "${DEPLOYMENT_FILES}/istio-addon-config.yaml"

echo "Apply the Istio configuration."
kubectl apply -f "${DEPLOYMENT_FILES}/istio-addon-config.yaml"

echo "Write the Istio AddonInstall manifest for the target cluster."
cat << EOF > "${DEPLOYMENT_FILES}/istio-addon-install.yaml"
apiVersion: addons.kubernetes.vmware.com/v1alpha1
kind: AddonInstall
metadata:
  name: istio-${CLUSTER_NAME}
  namespace: ${CLUSTER_NAMESPACE}
spec:
  addonRef:
    name: istio
  addonConfigNameTemplate: ${CLUSTER_NAME}-istio
  clusters:
    - selector:
        matchLabels:
          cluster.x-k8s.io/cluster-name: ${CLUSTER_NAME}
  crossNamespaceSelection: Blocked
  releaseFilter:
    ref:
      name: ${ISTIO_RELEASE}
      namespace: ${ADDON_NAMESPACE}
  stopMatchingBehavior: Delete
EOF

echo "Create or update the Istio installation using the AddonInstall manifest."
kubectl apply -f "${DEPLOYMENT_FILES}/istio-addon-install.yaml"

echo "Wait for the istio ClusterAddon to be created on the Supervisor."
kubectl wait clusteraddon/${CLUSTER_NAME}-istio \
    -n ${CLUSTER_NAMESPACE} --for=create --timeout=${READY_TIMEOUT}

echo "Wait for istio readiness; stop if the wait times out."
kubectl wait clusteraddon/${CLUSTER_NAME}-istio \
    -n ${CLUSTER_NAMESPACE} --for=condition=Ready --timeout=${READY_TIMEOUT}

echo "Wait for the Istio AddonConfig to be ready."
kubectl wait addonconfig/${CLUSTER_NAME}-istio \
    -n ${CLUSTER_NAMESPACE} --for=condition=Ready --timeout=${READY_TIMEOUT}

# Verify the controller linked the config to the intended cluster and release definition.
APPLIED_CONFIG=$(kubectl get addonconfig ${CLUSTER_NAME}-istio -n ${CLUSTER_NAMESPACE} \
    -o jsonpath='{.spec.clusterName}{" "}{.spec.addonConfigDefinitionRef.namespace}{"/"}{.spec.addonConfigDefinitionRef.name}')
if [ "${APPLIED_CONFIG}" != "${CLUSTER_NAME} ${ISTIO_CONFIG_DEFINITION}" ]; then
    echo "Istio AddonConfig binding mismatch. Expected ${CLUSTER_NAME} ${ISTIO_CONFIG_DEFINITION}, observed ${APPLIED_CONFIG}." >&2
    exit 1
fi

echo "Display the add-on status after the readiness check."
kubectl get clusteraddons -n ${CLUSTER_NAMESPACE} -l cluster.x-k8s.io/cluster-name=${CLUSTER_NAME}

# ------------------------------------------------------------------------------------------------------------
# Create the istio-gateway namespace.
# Create the Istio Gateway API resource.
# ------------------------------------------------------------------------------------------------------------

echo "Refresh workload cluster authentication and retain error messages."
vcf context refresh ${CLUSTER_NAME} >/dev/null

echo "Select the workload cluster context."
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

echo "Checking whether Kubernetes recognizes the Gateway resource type."

echo "Verify the Gateway CRD is installed."
kubectl get crd gateways.gateway.networking.k8s.io

echo "Verify the GatewayClass CRD is installed."
kubectl get crd gatewayclasses.gateway.networking.k8s.io

echo "Verify the HTTPRoute CRD is installed."
kubectl get crd httproutes.gateway.networking.k8s.io

echo "Create namespace if it does not exist."
kubectl create namespace ${GATEWAY_NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -

# Create the application namespace with privileged Pod Security, auditing and warnings enforcement.
cat << EOF > "${DEPLOYMENT_FILES}/${GATEWAY_NAMESPACE}-namespace.yaml"
apiVersion: v1
kind: Namespace
metadata:
  name: ${GATEWAY_NAMESPACE}
  labels:
    pod-security.kubernetes.io/enforce: privileged
    pod-security.kubernetes.io/audit: privileged
    pod-security.kubernetes.io/warn: privileged
EOF
kubectl apply -f "${DEPLOYMENT_FILES}/${GATEWAY_NAMESPACE}-namespace.yaml"

echo "Create the wildcard TLS Secret."
kubectl create secret tls platformlab-wildcard-tls \
    --cert="${SERVER_CERTIFICATE_CHAIN_PATH}" --key="${SERVER_PRIVATE_KEY_PATH}" \
    --namespace=${GATEWAY_NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -

# This allows Assembly, Mongo Express, and future applications to share one Gateway, one Envoy LoadBalancer IP, 
# and one HTTPS listener, while each application manages its own HTTPRoute.

echo "Create a shared Istio Gateway API resource with HTTP and HTTPS."
cat << EOF > "${DEPLOYMENT_FILES}/${GATEWAY_NAMESPACE}-resource.yaml"
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: ${GATEWAY_NAME}
  namespace: ${GATEWAY_NAMESPACE}
spec:
  gatewayClassName: istio
EOF
if [ -n "${ENVOY_LB_IP}" ]; then
    cat << EOF >> "${DEPLOYMENT_FILES}/${GATEWAY_NAMESPACE}-resource.yaml"
  addresses:
    - type: IPAddress
      value: "${ENVOY_LB_IP}"
EOF
fi
cat << EOF >> "${DEPLOYMENT_FILES}/${GATEWAY_NAMESPACE}-resource.yaml"
  listeners:
    # HTTP listener
    - name: http
      protocol: HTTP
      port: 80
      allowedRoutes:
        namespaces:
          from: All
    # HTTPS listener with wildcard TLS certificate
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

echo "Apply the Istio Gateway API resource."
kubectl apply -f "${DEPLOYMENT_FILES}/${GATEWAY_NAMESPACE}-resource.yaml"

echo "Wait for the Gateway to be programmed before displaying its resources."
kubectl wait gateways.gateway.networking.k8s.io/${GATEWAY_NAME} \
    -n ${GATEWAY_NAMESPACE} --for=condition=Programmed --timeout=${READY_TIMEOUT}

echo "Verify the Istio Gateway API resource, status, and assigned address."
kubectl get gateways.gateway.networking.k8s.io -n ${GATEWAY_NAMESPACE}

echo "Verify the Envoy gateway Deployment, replicas, and availability."
kubectl get deployments -n ${GATEWAY_NAMESPACE}

echo "Verify the Envoy gateway pods and their running status."
kubectl get pods -n ${GATEWAY_NAMESPACE}

echo "Verify the gateway Service, LoadBalancer type, ports, and external IP."
kubectl get svc -n ${GATEWAY_NAMESPACE}

echo "Retrieve the Istio Gateway LoadBalancer IP address."
ENVOY_LB_IP=$(kubectl get svc ${GATEWAY_NAME}-istio -n ${GATEWAY_NAMESPACE} -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
echo "Istio Gateway LoadBalancer IP: ${ENVOY_LB_IP}"
