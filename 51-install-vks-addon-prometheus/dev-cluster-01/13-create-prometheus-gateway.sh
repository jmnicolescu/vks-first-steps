#!/bin/bash
#-------------+------------------------------------------------------------------------+
# Script Name | 13-create-prometheus-gateway.sh                                        |
# Updated     | 2026-12-02                                                             |
# Version     | 1.9                                                                    |
# VCF Version | 9.1.1                                                                  |
# Description | Create the Prometheus Gateway, TLS Secret and HTTPRoutes.              |
#-------------+------------------------------------------------------------------------+

#-------------+------------------------------------------------------------------------+
# Requirement | Details                                                                |
#-------------+------------------------------------------------------------------------+
# Runtime     | Bash on macOS or Linux.                                                |
# Tools       | VCF CLI and kubectl in PATH.                                           |
# Credentials | Existing VCF context with refreshable credentials.                     |
# Access      | Workload cluster API connectivity.                                     |
# Permissions | Manage namespaces, TLS Secrets, Gateways and HTTPRoutes.               |
# Inputs      | Set the cluster, Gateway, TLS Secret, hostname and requested IP.       |
# Files       | Matching certificates/<FQDN>.key and <FQDN>.cer.plusCA.                |
# Output      | Write access to deployment-files beside the script.                    |
# Effect      | Creates or updates TLS, Gateway and HTTP/HTTPS routes.                 |
# Backend     | Existing Prometheus Service and Istio GatewayClass.                    |
# Network     | LoadBalancer provisioning with support for the requested IP.           |
#-------------+------------------------------------------------------------------------+

set -eo pipefail

# Editable lab inputs: set these names and the FQDN for the target environment.
CLUSTER_NAME=dev-cluster-01

APP_FQDN=dev-prometheus.platformlab.vcf
TLS_SECRET=prometheus-tls

GATEWAY_NAME=prometheus-gateway
GATEWAY_NAMESPACE=istio-gateway
PROMETHEUS_NAMESPACE=tanzu-system-monitoring
PROMETHEUS_SERVICE=prometheus-server
PROMETHEUS_PORT=80
LOAD_BALANCER_TIMEOUT=10m

# Static LoadBalancer IP request — subject to VKS LoadBalancer provider support
# The Gateway API specification identifies spec.addresses as an Extended Support feature rather than mandatory Core Support

# Supervisor with Centralized NSX VPC Networking
# ENVOY_LB_IP=10.55.16.112
# Supervisor with Distributed NSX VPC Networking
ENVOY_LB_IP=192.168.208.112
# Supervisor Enablement with VDS Networking
# ENVOY_LB_IP=192.168.197.112

echo "Resolve the script directory, including paths containing spaces."
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEPLOYMENT_FILES=${SCRIPT_DIR}/deployment-files
mkdir -p "${DEPLOYMENT_FILES}"

CERTIFICATES_DIR=${SCRIPT_DIR}/certificates
SERVER_PRIVATE_KEY_PATH=${CERTIFICATES_DIR}/${APP_FQDN}.key
SERVER_CERTIFICATE_CHAIN_PATH=${CERTIFICATES_DIR}/${APP_FQDN}.cer.plusCA

echo "Refresh workload cluster authentication and retain error messages."
vcf context refresh ${CLUSTER_NAME} >/dev/null 2>&1

echo "Select the workload Kubernetes context."
# vcf context use ${CLUSTER_NAME}:${CLUSTER_NAMESPACE}
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

echo "Create or update the Gateway namespace before staging its TLS Secret."
kubectl create namespace ${GATEWAY_NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -

echo "Create or update the TLS Secret without saving the private key in output files."
kubectl create secret tls ${TLS_SECRET} \
    --cert="${SERVER_CERTIFICATE_CHAIN_PATH}" --key="${SERVER_PRIVATE_KEY_PATH}" \
    --namespace=${GATEWAY_NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -

echo "Display the TLS Secret metadata."
kubectl get secret ${TLS_SECRET} --namespace=${GATEWAY_NAMESPACE}

echo "Write the dedicated Gateway HTTPS listener configuration."
cat << EOF > "${DEPLOYMENT_FILES}/13-create-${GATEWAY_NAME}.yaml"
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: ${GATEWAY_NAME}
  namespace: ${GATEWAY_NAMESPACE}
spec:
  gatewayClassName: istio
  addresses:
    - type: IPAddress
      value: "${ENVOY_LB_IP}"
  listeners:
    - name: http
      hostname: ${APP_FQDN}
      protocol: HTTP
      port: 80
      allowedRoutes:
        namespaces:
          from: Selector
          selector:
            matchLabels:
              kubernetes.io/metadata.name: ${PROMETHEUS_NAMESPACE}
    - name: https
      hostname: ${APP_FQDN}
      protocol: HTTPS
      port: 443
      tls:
        mode: Terminate
        certificateRefs:
          - kind: Secret
            name: ${TLS_SECRET}
      allowedRoutes:
        namespaces:
          from: Selector
          selector:
            matchLabels:
              kubernetes.io/metadata.name: ${PROMETHEUS_NAMESPACE}
EOF

echo "Create ${GATEWAY_NAME} dedicated Gateway."
kubectl apply -f "${DEPLOYMENT_FILES}/13-create-${GATEWAY_NAME}.yaml"

echo "Wait for Istio to program the dedicated Gateway."
kubectl wait gateways.gateway.networking.k8s.io/${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
    --for=condition=Programmed --timeout=${LOAD_BALANCER_TIMEOUT}

echo "Wait for the dedicated Gateway to receive an address."
kubectl wait gateways.gateway.networking.k8s.io/${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
    --for=jsonpath='{.status.addresses[0].value}' --timeout=${LOAD_BALANCER_TIMEOUT}

# Write the HTTPS backend route and HTTP redirect for Prometheus.
cat <<EOF > "${DEPLOYMENT_FILES}/13-prometheus-httproutes.yaml"
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: prometheus-https
  namespace: ${PROMETHEUS_NAMESPACE}
spec:
  parentRefs:
    - name: ${GATEWAY_NAME}
      namespace: ${GATEWAY_NAMESPACE}
      sectionName: https
  hostnames:
    - ${APP_FQDN}
  rules:
    - backendRefs:
        - name: ${PROMETHEUS_SERVICE}
          port: ${PROMETHEUS_PORT}
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: prometheus-http-redirect
  namespace: ${PROMETHEUS_NAMESPACE}
spec:
  parentRefs:
    - name: ${GATEWAY_NAME}
      namespace: ${GATEWAY_NAMESPACE}
      sectionName: http
  hostnames:
    - ${APP_FQDN}
  rules:
    - filters:
        - type: RequestRedirect
          requestRedirect:
            scheme: https
            port: 443
            statusCode: 301
EOF

# Apply both Prometheus routes.
kubectl apply -f "${DEPLOYMENT_FILES}/13-prometheus-httproutes.yaml"

# Wait for both routes to attach to the dedicated Gateway.
kubectl wait httproute/prometheus-https httproute/prometheus-http-redirect -n ${PROMETHEUS_NAMESPACE} \
    --for=jsonpath='{.status.parents[0].conditions[?(@.type=="Accepted")].status}'=True \
    --timeout=${LOAD_BALANCER_TIMEOUT}

# Wait for both routes to resolve their references.
kubectl wait httproute/prometheus-https httproute/prometheus-http-redirect -n ${PROMETHEUS_NAMESPACE} \
    --for=jsonpath='{.status.parents[0].conditions[?(@.type=="ResolvedRefs")].status}'=True \
    --timeout=${LOAD_BALANCER_TIMEOUT}

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Gateway IP address and DNS configuration"
echo "# ------------------------------------------------------------------------------------------------------------"

echo "Retrieve the Gateway IP address."
LB_IP=$(kubectl get gateways.gateway.networking.k8s.io ${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
    -o jsonpath='{.status.addresses[0].value}')

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "Gateway IP Address : ${LB_IP}"
echo "DNS A Record       : ${APP_FQDN} -> ${LB_IP}"
echo "# ------------------------------------------------------------------------------------------------------------"

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Manual HTTPS test through the Gateway IP"
echo "# ------------------------------------------------------------------------------------------------------------"
echo "Bypass DNS while preserving TLS SNI; -k skips certificate validation."
echo "curl -fkv --max-time 15 --resolve ${APP_FQDN}:443:${LB_IP} https://${APP_FQDN}/ "

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Prometheus HTTPS endpoint: https://${APP_FQDN}/"
echo "# Prometheus Targets https://dev-prometheus.platformlab.vcf/targets"
echo "# ------------------------------------------------------------------------------------------------------------"
echo