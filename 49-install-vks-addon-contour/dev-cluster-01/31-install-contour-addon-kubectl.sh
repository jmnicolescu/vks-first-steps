#!/bin/bash
#-------------+-------------------------------------------------------------------+
# Script Name | 31-install-contour-addon-kubectl.sh                               |
# Updated     | 2026-11-19                                                        |
# Version     | 1.1                                                               |
# VCF Version | 9.1.1.0-545627-2026-09                                            |
# Description | Install contour with static Gateway API routing.                  |
#-------------+-------------------------------------------------------------------+

#-------------+-------------------------------------------------------------------+
# Requirement | Details                                                           |
#-------------+-------------------------------------------------------------------+
# Tools       | Bash, kubectl, jq and standard shell utilities.                   |
# Access      | Authenticated Supervisor and workload contexts; no login refresh. |
# Inputs      | Set context, cluster, Supervisor namespace and add-on releases.   |
# Permissions | Install add-ons; manage TLS Secrets, Gateway and GatewayClass.    |
# Network     | API access, package image pulls and LoadBalancer provisioning.    |
# Files       | Write access to deployment-files beside the script.               |
# Behavior    | Changes context; command failures do not stop execution.          |
#-------------+-------------------------------------------------------------------+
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

CONTOUR_RELEASE=contour.kubernetes.vmware.com.1.33.4-vmware.1-vks.1

READY_TIMEOUT=10m
ENVOY_LB_IP=""

# Static LoadBalancer IP request — subject to VKS LoadBalancer provider support
# The package maps this request to Service spec.loadBalancerIP; verify the assigned address.

# Supervisor with Centralized NSX VPC Networking
# ENVOY_LB_IP=10.55.16.102

# Supervisor with Distributed NSX VPC Networking
# ENVOY_LB_IP=192.168.208.102

# Supervisor Enablement with VDS Networking
# ENVOY_LB_IP=192.168.197.102

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEPLOYMENT_FILES=${SCRIPT_DIR}/deployment-files
CERTIFICATES_DIR=${SCRIPT_DIR}/certificates
mkdir -p "${DEPLOYMENT_FILES}"

APP_FQDN=wildcard.platformlab.vcf
SERVER_PRIVATE_KEY_PATH=${CERTIFICATES_DIR}/${APP_FQDN}.key
SERVER_CERTIFICATE_CHAIN_PATH=${CERTIFICATES_DIR}/${APP_FQDN}.cer.plusCA

GATEWAY_NAME=contour-gateway
GATEWAY_NAMESPACE=tanzu-system-ingress

# ------------------------------------------------------------------------------------------------------------
# Install Contour Addon using kubectl
# 
# NAMESPACE             vmware-system-vks-public
# ADDONNAME             contour
# VERSION               1.33.4+vmware.1-vks.1
# ADDON-RELEASE-NAME    contour.kubernetes.vmware.com.1.33.4-vmware.1-vks.1
# PACKAGE               contour.kubernetes.vmware.com/1.33.4+vmware.1-vks.1                                              
# ------------------------------------------------------------------------------------------------------------
 
echo "Select the target Supervisor namespace."
kubectl config use-context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}

echo "Check the pinned Contour release before installation."
kubectl get addonrelease ${CONTOUR_RELEASE} -n vmware-system-vks-public

echo "Export the values from the exact contour release to be installed."
ADDON_CONFIG_DEFINITION=$(kubectl get addonrelease ${CONTOUR_RELEASE} \
    -n vmware-system-vks-public -o jsonpath='{.spec.addonConfigDefinitionRef.name}')

kubectl get addonconfigdefinition ${ADDON_CONFIG_DEFINITION} \
    -n vmware-system-vks-public -o json | \
    jq '.spec.schema.openAPIV3Schema | def defaults: if has("default") then .default elif .properties then .properties | map_values(defaults) else null end; defaults' \
    > "${DEPLOYMENT_FILES}/contour-default-data-values.yaml"

# -----------------------------------------+--------------+-----------------------------------------------------------------------+
# Recommended Contour settings                                                                                                    |
# -----------------------------------------+--------------+-----------------------------------------------------------------------+
# Setting                                  | Recommended  | Purpose                                                               |
# -----------------------------------------+--------------+-----------------------------------------------------------------------+
# certificates.caDuration                  | 8760h        | Internal CA certificate valid for one year.                           |
# certificates.caRenewBefore               | 720h         | Renew the CA 30 days before expiry.                                   |
# certificates.leafDuration                | 720h         | Internal component certificates valid for 30 days.                    |
# certificates.leafRenewBefore             | 360h         | Renew leaf certificates 15 days before expiry.                        |
# contour.disableGRPCRoutes                | true         | Disable GRPCRoute processing; use HTTPRoute for the POC.              |
# contour.listenIPFamily                   | IPv4         | Use IPv4 networking for the controller.                               |
# contour.logLevel                         | info         | Enable standard operational logging.                                  |
# contour.replicas                         | 2            | Run two Contour controller replicas.                                  |
# contour.useProxyProtocol                 | false        | Disable PROXY protocol unless required by the load balancer.          |
# enableSupervisorServiceRbac              | false        | Retain the workload-cluster add-on default.                           |
# envoy.hostNetwork                        | false        | Use standard Kubernetes Pod networking.                               |
# envoy.hostPorts.enable                   | false        | Avoid binding HTTP/HTTPS directly to node ports.                      |
# envoy.listenIPFamily                     | IPv4         | Use IPv4 networking for Envoy.                                        |
# envoy.logLevel                           | info         | Enable standard Envoy logging.                                        |
# envoy.service.type                       | LoadBalancer | Expose Envoy through the VKS load-balancing provider.                 |
# envoy.service.externalTrafficPolicy      | Cluster      | Allow external traffic to reach Envoy endpoints across nodes.         |
# envoy.service.loadBalancerIP             | 10.55.16.102 | Request the configured static VIP from the provider.                  |
# envoy.service.loadBalancerTLSTermination | false        | Terminate application HTTPS in Envoy.                                 |
# envoy.workload.type                      | Deployment   | Run Envoy as a scalable Deployment instead of a DaemonSet.            |
# envoy.workload.replicas                  | 2            | Run two Envoy proxies for availability.                               |
# envoy.terminationGracePeriodSeconds      | 300          | Allow graceful Envoy shutdown.                                        |
# infrastructure_provider                  | vsphere      | Use the vSphere infrastructure profile.                               |
# namespace                                | tanzu-system-ingress | Install Contour and Envoy in a dedicated namespace.           |
# priorityClassName                        | ""           | Use default Kubernetes scheduling priority.                           |
# -----------------------------------------+--------------+-----------------------------------------------------------------------+

cat << EOF > "${DEPLOYMENT_FILES}/contour-data-values.yaml"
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
    # Request this address from the LoadBalancer provider; allocation must be verified.
    loadBalancerIP: "${ENVOY_LB_IP}"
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
EOF

echo "Check whether contour is already installed for this cluster."
EXISTING_ADDON=$(kubectl --context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE} get addoninstall contour-${CLUSTER_NAME} \
    -n ${CLUSTER_NAMESPACE} --ignore-not-found -o name)

# Create a new installation or update its existing configuration on reruns.
ADDON_ACTION=create
if [ -n "${EXISTING_ADDON}" ]; then
    ADDON_ACTION=update
    ADDON_CONFIG_DEFINITION=$(kubectl get addonconfig ${CLUSTER_NAME}-contour \
        -n ${CLUSTER_NAMESPACE} -o jsonpath='{.spec.addonConfigDefinitionRef.name}')
fi

echo "${ADDON_ACTION} contour using the saved values file."
cat << EOF > "${DEPLOYMENT_FILES}/contour-addonconfig.yaml"
apiVersion: addons.kubernetes.vmware.com/v1alpha1
kind: AddonConfig
metadata:
  name: ${CLUSTER_NAME}-contour
  namespace: ${CLUSTER_NAMESPACE}
spec:
  addonConfigDefinitionRef:
    name: ${ADDON_CONFIG_DEFINITION}
    namespace: vmware-system-vks-public
  clusterName: ${CLUSTER_NAME}
  values:
EOF
sed 's/^/    /' "${DEPLOYMENT_FILES}/contour-data-values.yaml" \
    >> "${DEPLOYMENT_FILES}/contour-addonconfig.yaml"

kubectl apply -f "${DEPLOYMENT_FILES}/contour-addonconfig.yaml"

if [ -z "${EXISTING_ADDON}" ]; then
    cat << EOF > "${DEPLOYMENT_FILES}/contour-addoninstall.yaml"
apiVersion: addons.kubernetes.vmware.com/v1alpha1
kind: AddonInstall
metadata:
  name: contour-${CLUSTER_NAME}
  namespace: ${CLUSTER_NAMESPACE}
spec:
  addonRef:
    name: contour
  addonConfigNameTemplate: ${CLUSTER_NAME}-contour
  releaseFilter:
    ref:
      name: ${CONTOUR_RELEASE}
      namespace: vmware-system-vks-public
  clusters:
    - selector:
        matchLabels:
          cluster.x-k8s.io/cluster-name: ${CLUSTER_NAME}
  crossNamespaceSelection: Blocked
  stopMatchingBehavior: Delete
EOF

    kubectl create -f "${DEPLOYMENT_FILES}/contour-addoninstall.yaml"
fi

echo "Wait for the contour ClusterAddon to be created on the Supervisor."
kubectl wait clusteraddon/${CLUSTER_NAME}-contour \
    -n ${CLUSTER_NAMESPACE} --for=create --timeout=${READY_TIMEOUT}

echo "Wait for contour readiness; stop if the wait times out."
kubectl wait clusteraddon/${CLUSTER_NAME}-contour \
    -n ${CLUSTER_NAMESPACE} --for=condition=Ready --timeout=${READY_TIMEOUT}

echo "Display the add-on status after the readiness check."
kubectl get clusteraddons -n ${CLUSTER_NAMESPACE} \
    -l cluster.x-k8s.io/cluster-name=${CLUSTER_NAME}

# ------------------------------------------------------------------------------------------------------------
# Create Contour Gateway API resource.
# ------------------------------------------------------------------------------------------------------------

echo "Select the workload cluster context."
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

echo "Checking whether Kubernetes recognizes the Gateway resource type."

echo "Verify the Gateway CRD is installed."
kubectl get crd gateways.gateway.networking.k8s.io

echo "Verify the GatewayClass CRD is installed."
kubectl get crd gatewayclasses.gateway.networking.k8s.io

echo "Verify the HTTPRoute CRD is installed."
kubectl get crd httproutes.gateway.networking.k8s.io

echo "Wait for the named Envoy service to exist."
kubectl wait service/envoy -n ${GATEWAY_NAMESPACE} --for=create --timeout=${READY_TIMEOUT}

echo "Wait for the Envoy LoadBalancer IP (${ENVOY_LB_IP:-provider-assigned})."
kubectl wait service/envoy -n ${GATEWAY_NAMESPACE} \
    --for="jsonpath={.status.loadBalancer.ingress[0].ip}${ENVOY_LB_IP:+=${ENVOY_LB_IP}}" --timeout=${READY_TIMEOUT}

echo "Create the wildcard TLS Secret."
kubectl create secret tls platformlab-wildcard-tls \
    --cert="${SERVER_CERTIFICATE_CHAIN_PATH}" --key="${SERVER_PRIVATE_KEY_PATH}" \
    --namespace=${GATEWAY_NAMESPACE} --dry-run=client -o yaml | kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} apply -f -

# This allows Assembly, Mongo Express, and future applications to share one Gateway, one Envoy LoadBalancer IP, 
# and one HTTPS listener, while each application manages its own HTTPRoute.

echo "Create GatewayClass and Gateway API resource with HTTP and HTTPS."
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
          - group: ""
            kind: Secret
            name: platformlab-wildcard-tls
      allowedRoutes:
        namespaces:
          from: All
EOF

echo "Apply the Contour Gateway API resource."
kubectl apply -f "${DEPLOYMENT_FILES}/${GATEWAY_NAME}-resource.yaml"

kubectl get gatewayclass

echo "Wait for the Gateway to be programmed before displaying its resources."
kubectl wait gateways.gateway.networking.k8s.io/${GATEWAY_NAME} \
    -n ${GATEWAY_NAMESPACE} --for=condition=Programmed --timeout=${READY_TIMEOUT}

echo "Verify the Contour Gateway API resource, status, and assigned address."
kubectl get gateway -n ${GATEWAY_NAMESPACE}

echo "Verify the Envoy gateway Deployment, replicas, and availability."
kubectl get deployments -n ${GATEWAY_NAMESPACE}

echo "Verify the Envoy gateway pods and their running status."
kubectl get pods -n ${GATEWAY_NAMESPACE}

echo "Verify the gateway Service, LoadBalancer type, ports, and external IP."
kubectl get svc -n ${GATEWAY_NAMESPACE}

echo "Display Envoy LoadBalancer IP addresses and hostnames."
kubectl get svc envoy -n ${GATEWAY_NAMESPACE} \
    -o custom-columns='NAME:.metadata.name,EXTERNAL-IP:.status.loadBalancer.ingress[*].ip,HOSTNAME:.status.loadBalancer.ingress[*].hostname'

echo "Displays only the Gateway listener status, including conditions (Accepted, Programmed, ResolvedRefs) and the number of attached routes."
kubectl get gateway ${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} -o json | jq '.status.listeners'    

echo "Retrieve the Envoy Gateway LoadBalancer IP address."
ASSIGNED_ENVOY_LB_IP=$(kubectl get svc envoy -n ${GATEWAY_NAMESPACE} -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
echo "Requested Envoy IP: ${ENVOY_LB_IP}; assigned IP: ${ASSIGNED_ENVOY_LB_IP}"
