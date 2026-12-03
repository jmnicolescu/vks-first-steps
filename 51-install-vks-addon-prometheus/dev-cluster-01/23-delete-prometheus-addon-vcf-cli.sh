#!/bin/bash
#-------------+------------------------------------------------------------------------+
# Script Name | 23-delete-prometheus-addon-vcf-cli.sh                                  |
# Updated     | 2026-11-19                                                             |
# Version     | 1.1                                                                    |
# VCF Version | 9.1.1.0-545627-2026-09                                                 |
# Description | Delete the Prometheus add-on from DEV.                                 |
#-------------+------------------------------------------------------------------------+

#-------------+------------------------------------------------------------------------+
# Requirement | Details                                                                |
#-------------+------------------------------------------------------------------------+
# Runtime     | Bash on macOS or Linux.                                                |
# Tools       | VCF CLI 9.1.1 and kubectl in PATH.                                     |
# Access      | Authenticated Supervisor context and API access.                       |
# Inputs      | Set the Supervisor context, namespace and target cluster.              |
# Permissions | Delete Prometheus and its AddonConfig, watch ClusterAddons.            |
# Impact      | Removes Prometheus and may remove its stored metrics.                  |
# Behavior    | Changes active context and stops on command failure.                   |
# Completion  | Waits for ClusterAddon and AddonConfig deletion.                       |
#-------------+------------------------------------------------------------------------+

# Stop when a command fails.
set -e

CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01
READY_TIMEOUT=10m

echo "Refresh Supervisor authentication."
vcf context refresh ${CONTEXT_NAME} >/dev/null 2>&1

echo "Select the target Supervisor namespace."
kubectl config use-context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}

echo "Delete the Prometheus add-on from the target VKS cluster."
vcf addon install delete prometheus \
    --cluster-name ${CLUSTER_NAME} \
    --namespace ${CLUSTER_NAMESPACE} \
    --yes

echo "Wait for the Prometheus ClusterAddon to be deleted."
kubectl wait clusteraddon/${CLUSTER_NAME}-prometheus \
    -n ${CLUSTER_NAMESPACE} --for=delete --timeout=${READY_TIMEOUT}

echo "Delete any retained Prometheus AddonConfig and wait for cleanup."
# Delete the retained configuration and wait for its finalizers to finish.
kubectl delete addonconfig ${CLUSTER_NAME}-prometheus \
    -n ${CLUSTER_NAMESPACE} --ignore-not-found \
    --wait=true --timeout=${READY_TIMEOUT}

echo "Display remaining add-ons after the Prometheus deletion wait."
vcf addon install list \
    --cluster-name ${CLUSTER_NAME} \
    --namespace ${CLUSTER_NAMESPACE}
