#!/bin/bash
#-------------+------------------------------------------------------------------------+
# Script Name | 20-delete-grafana-gateway.sh                                           |
# Updated     | 2026-11-19                                                             |
# Version     | 1.1                                                                    |
# VCF Version | 9.1.1                                                                  |
# Description | Delete the Grafana Gateway, TLS Secret and HTTPRoutes.                 |
#-------------+------------------------------------------------------------------------+

#-------------+------------------------------------------------------------------------+
# Requirement | Details                                                                |
#-------------+------------------------------------------------------------------------+
# Runtime     | Bash on macOS or Linux.                                                |
# Tools       | VCF CLI and kubectl in PATH.                                           |
# Access      | Authenticated workload context and cluster API access.                 |
# Permissions | Delete HTTPRoutes, Gateway and TLS Secret.                             |
# Impact      | Removes the dedicated Grafana ingress and load balancer.               |
# Namespace   | istio-gateway is shared with the Istio installer.                      |
# Completion  | Waits for resource deletion, including Gateway dependents.             |
#-------------+------------------------------------------------------------------------+

# Stop when a command fails.
set -e

CLUSTER_NAME=dev-cluster-01
GATEWAY_NAMESPACE=istio-gateway
GATEWAY_NAME=grafana-gateway
TLS_SECRET=grafana-tls
GRAFANA_NAMESPACE=grafana
READY_TIMEOUT=10m

# Refresh workload cluster authentication and retain error messages.
vcf context refresh ${CLUSTER_NAME} >/dev/null 2>&1

# Select the workload Kubernetes context.
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

echo "Delete the Grafana HTTPS route and HTTP redirect."
# Delete both routes and wait for cleanup.
kubectl delete httproute grafana-https grafana-http-redirect \
    -n ${GRAFANA_NAMESPACE} --ignore-not-found \
    --wait=true --timeout=${READY_TIMEOUT}

echo "Delete the dedicated Grafana Gateway and its generated resources."
# Use foreground deletion to wait for the Gateway's dependent resources.
kubectl delete gateways.gateway.networking.k8s.io ${GATEWAY_NAME} \
    -n ${GATEWAY_NAMESPACE} --ignore-not-found --cascade=foreground \
    --wait=true --timeout=${READY_TIMEOUT}

echo "Delete the Grafana TLS Secret."
# Delete the dedicated TLS Secret and wait for cleanup.
kubectl delete secret ${TLS_SECRET} -n ${GATEWAY_NAMESPACE} \
    --ignore-not-found --wait=true --timeout=${READY_TIMEOUT}

echo "Display remaining Gateways and HTTPRoutes."
# Display the Gateways in the shared ingress namespace.
kubectl get gateways.gateway.networking.k8s.io -n ${GATEWAY_NAMESPACE}

# Display the remaining routes in the Grafana namespace.
kubectl get httproute -n ${GRAFANA_NAMESPACE}
