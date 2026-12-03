#!/bin/bash
#-------------+----------------------------------------------------------------------+
# Script Name | 21-delete-headlamp-addon-vcf-cli.sh                                  |
# Updated     | 2026-11-19                                                           |
# Version     | 1.3                                                                  |
# VCF Version | 9.1.1.0-545627-2026-09                                               |
# Description | Delete the Headlamp add-on and retained AddonConfig.                 |
#-------------+----------------------------------------------------------------------+

#-------------+----------------------------------------------------------------------+
# Requirement | Details                                                              |
#-------------+----------------------------------------------------------------------+
# Runtime     | Bash on macOS or Linux.                                              |
# Tools       | VCF CLI 9.1.1 and kubectl in PATH.                                   |
# Access      | Authenticated Supervisor context and API access.                     |
# Inputs      | Set Supervisor context, namespace and workload cluster.              |
# Permissions | Delete Headlamp and AddonConfig; read and watch status.              |
# Impact      | Removes Headlamp; Gateway cleanup is handled by script 22.           |
# Behavior    | Changes active context; stops when a command fails.                  |
# Completion  | Waits for Headlamp ClusterAddon and AddonConfig deletion.            |
#-------------+----------------------------------------------------------------------+
# set -e -o pipefail

CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01
READY_TIMEOUT=10m

echo "Refresh Supervisor authentication."
vcf context refresh ${CONTEXT_NAME} >/dev/null 2>&1

echo "Select the target Supervisor namespace."
vcf context use ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}

echo "Delete the Headlamp add-on from the target VKS cluster."
vcf addon install delete headlamp \
    --cluster-name ${CLUSTER_NAME} \
    --namespace ${CLUSTER_NAMESPACE} \
    --yes

echo "Wait for the Headlamp ClusterAddon to be deleted; stop if the wait times out."
kubectl wait clusteraddon/${CLUSTER_NAME}-headlamp \
    -n ${CLUSTER_NAMESPACE} --for=delete --timeout=${READY_TIMEOUT}

echo "Delete any retained Headlamp AddonConfig and wait for cleanup."
kubectl delete addonconfig ${CLUSTER_NAME}-headlamp \
    -n ${CLUSTER_NAMESPACE} --ignore-not-found \
    --wait=true --timeout=${READY_TIMEOUT}

echo "Display remaining add-ons after the Headlamp deletion wait."
vcf addon install list \
    --cluster-name ${CLUSTER_NAME} \
    --namespace ${CLUSTER_NAMESPACE}
