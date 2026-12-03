#!/bin/bash
#----------------+-----------------------------------------------------------+
# Script Name    | 12-create-headlamp-gateway.sh                             |
# Updated        | 2026-11-19                                                |
# Version        | 1.5                                                       |
# VCF Version    | 9.1.1                                                     |
# Description    | Create the dedicated Headlamp Gateway and its TLS Secret. |
#----------------+-----------------------------------------------------------+

#----------------+-----------------------------------------------------------+
# Requirement    | Details                                                   |
#----------------+-----------------------------------------------------------+
# Runtime        | Bash on macOS or Linux.                                   |
# Tools          | VCF CLI and kubectl in PATH.                              |
# Authentication | Existing VCF context with refreshable credentials.        |
# Access         | Workload cluster API connectivity.                        |
# Permissions    | Manage namespaces, TLS Secrets and Gateway resources.     |
# Configuration  | Set cluster, namespace, TLS Secret and Headlamp FQDN.     |
# Files          | Matching certificates/<FQDN>.key and <FQDN>.cer.plusCA.   |
# Output         | Write access to deployment-files beside the script.       |
# Effect         | Creates or updates the namespace, TLS Secret and Gateway. |
#----------------+-----------------------------------------------------------+
set -e -o pipefail

# Editable lab inputs: set these names and the FQDN for the target environment.
CLUSTER_NAME=dev-cluster-01

APP_FQDN=dev-headlamp.platformlab.vcf
TLS_SECRET=headlamp-gateway-tls

GATEWAY_NAME=headlamp-istio-gateway
GATEWAY_NAMESPACE=headlamp
LOAD_BALANCER_TIMEOUT=10m

# Static LoadBalancer IP request — subject to VKS LoadBalancer provider support
# The Gateway API specification identifies spec.addresses as an Extended Support feature rather than mandatory Core Support

# Supervisor with Centralized NSX VPC Networking
# ENVOY_LB_IP=10.55.16.110
# Supervisor with Distributed NSX VPC Networking
ENVOY_LB_IP=192.168.208.110
# Supervisor Enablement with VDS Networking
# ENVOY_LB_IP=192.168.197.110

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
cat << EOF > "${DEPLOYMENT_FILES}/10-create-${GATEWAY_NAME}.yaml"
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
              kubernetes.io/metadata.name: headlamp
EOF

echo "Create ${GATEWAY_NAME} dedicated Gateway."
kubectl apply -f "${DEPLOYMENT_FILES}/10-create-${GATEWAY_NAME}.yaml"

echo "Wait for Istio to program the dedicated Gateway."
kubectl wait gateways.gateway.networking.k8s.io/${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
    --for=condition=Programmed --timeout=${LOAD_BALANCER_TIMEOUT}

echo "Wait for the dedicated Gateway to receive an address."
kubectl wait gateways.gateway.networking.k8s.io/${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
    --for=jsonpath='{.status.addresses[0].value}' --timeout=${LOAD_BALANCER_TIMEOUT}

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Gateway IP address and DNS configuration"
echo "# ------------------------------------------------------------------------------------------------------------"

echo "Retrieve the Gateway IP address."
LB_IP=$(kubectl get gateways.gateway.networking.k8s.io ${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
    -o jsonpath='{.status.addresses[0].value}')

echo "Display the required DNS configuration."
echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "Gateway IP Address : ${LB_IP}"
echo "DNS A Record       : ${APP_FQDN} -> ${LB_IP}"
echo "# ------------------------------------------------------------------------------------------------------------"