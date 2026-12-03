#!/bin/bash
#----------------+------------------------------------------------------------------+
# Script Name    | 22-delete-headlamp-gateway.sh                                    |
# Updated        | 2026-11-19                                                       |
# Version        | 1.1                                                              |
# VCF Version    | 9.1.1                                                            |
# Description    | Delete the dedicated Headlamp Gateway, TLS Secret and namespace. |
#----------------+------------------------------------------------------------------+

#----------------+------------------------------------------------------------------+
# Requirement    | Details                                                          |
#----------------+------------------------------------------------------------------+
# Runtime        | Bash on macOS or Linux.                                          |
# Tools          | VCF CLI and kubectl in PATH.                                     |
# Authentication | Existing workload VCF context with refreshable credentials.      |
# Access         | Workload cluster API connectivity.                               |
# Permissions    | Delete Gateway, TLS Secret and namespace; watch status.          |
# Configuration  | Set cluster, Gateway, namespace and TLS Secret names.            |
# Prerequisite   | Run script 21 to remove the Headlamp add-on first.               |
# Effect         | Removes the Headlamp namespace and its remaining resources.      |
# Completion     | Waits for Gateway, TLS Secret and namespace deletion.            |
#----------------+------------------------------------------------------------------+
set -e -o pipefail

CLUSTER_NAME=dev-cluster-01
GATEWAY_NAME=headlamp-istio-gateway
GATEWAY_NAMESPACE=headlamp
TLS_SECRET=headlamp-gateway-tls
READY_TIMEOUT=10m

echo "Refresh workload cluster authentication and retain error messages."
vcf context refresh ${CLUSTER_NAME} >/dev/null 2>&1

echo "Select the workload cluster context."
# vcf context use ${CLUSTER_NAME}:${CLUSTER_NAMESPACE}
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

echo "Delete the dedicated Headlamp Gateway and wait for cleanup."
kubectl delete gateways.gateway.networking.k8s.io ${GATEWAY_NAME} \
    -n ${GATEWAY_NAMESPACE} --ignore-not-found \
    --wait=true --timeout=${READY_TIMEOUT}

echo "Delete the Headlamp TLS Secret and wait for cleanup."
kubectl delete secret ${TLS_SECRET} -n ${GATEWAY_NAMESPACE} --ignore-not-found \
    --wait=true --timeout=${READY_TIMEOUT}

echo "Delete the Headlamp namespace, including its TLS Secret, and wait for cleanup."
kubectl delete namespace ${GATEWAY_NAMESPACE} --ignore-not-found \
    --wait=true --timeout=${READY_TIMEOUT}
