#!/usr/bin/env bash
#-------------+-----------------------------------------------------------------------------------+
# Script Name | 03-upgrade-vks-cluster-vkr.sh                                                     |
# Updated     | 2026-12-01                                                                        |
# Version     | 1.7                                                                               |
# VCF Version | 9.1.1                                                                             |
# Description | Check eligibility and start the workload cluster VKr upgrade.                     |
#-------------+-----------------------------------------------------------------------------------+

#-------------+-----------------------------------------------------------------------------------+
# Requirement | Details                                                                           |
#-------------+-----------------------------------------------------------------------------------+
# Runtime     | Bash on macOS or Linux with vcf, kubectl and jq 1.6+.                             |
# Access      | Supervisor context with cluster and VKr read access and cluster patch permission. |
#-------------+-----------------------------------------------------------------------------------+
set -eo pipefail

# ------------------------------------------------------------------------------------------------------
# Step 1 — Upgrade the workload cluster VKr from 1.35.6 to 1.36.4
# ------------------------------------------------------------------------------------------------------

#-------------------+-------------------------------------------------------------------------------------+
# Pre-upgrade check | Required result                                                                     |
#-------------------+-------------------------------------------------------------------------------------+
# Current version   | The cluster topology version matches SOURCE_VERSION.                                |
# Cluster state     | The cluster is active, with no pause or deletion in progress.                       |
# Reconciliation    | status.observedGeneration equals metadata.generation.                               |
# Cluster health    | Phase is Provisioned and Available=True.                                            |
# Control plane     | At least one replica is desired. All desired replicas are available and up to date. |
# Workers           | At least one replica is desired. All desired replicas are available and up to date. |
# Upgrade offered   | UpdatesAvailable=True and its message lists the exact TARGET_VERSION.               |
# Target VKr        | The release matches TARGET_VERSION and reports Ready=True and Compatible=True.      |
# Patch safeguard   | At patch time, resourceVersion must still match the revision checked above.         |
#-------------------+-------------------------------------------------------------------------------------+

CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01
SOURCE_VERSION=v1.35.6+vmware.2
TARGET_VERSION=v1.36.4+vmware.2-vkr.3

echo "Refreshing authentication for ${CONTEXT_NAME}"
vcf context refresh ${CONTEXT_NAME} >/dev/null 2>&1

echo "Selecting the ${CONTEXT_NAME} context"
kubectl config use-context ${CONTEXT_NAME}

echo "Current version and replica counts for ${CLUSTER_NAME}"
kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} get cluster ${CLUSTER_NAME}

echo "Reading the cluster for the upgrade checks"
CLUSTER=$(kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} get cluster ${CLUSTER_NAME} -o json)

echo "Checking that the current version is ${SOURCE_VERSION}"
jq -e --arg source ${SOURCE_VERSION} '.spec.topology.version == $source' <<< "${CLUSTER}"

echo "Checking that the cluster is active and reconciliation is current"
jq -e '(.spec.paused != true) and (.metadata.deletionTimestamp == null)
    and (.status.observedGeneration == .metadata.generation)' <<< "${CLUSTER}"

echo "Checking that the cluster is Provisioned and Available"
jq -e '.status.phase == "Provisioned" and
    any(.status.conditions[]; .type == "Available" and .status == "True")' <<< "${CLUSTER}"

for GROUP in controlPlane workers; do
    echo "Checking that all desired ${GROUP} replicas are available and up to date"
    jq -e --arg group ${GROUP} '.status[$group] |
        .desiredReplicas > 0 and .availableReplicas == .desiredReplicas
        and .upToDateReplicas == .desiredReplicas' <<< "${CLUSTER}"
done

echo "Reading the versions offered by UpdatesAvailable=True"
UPDATES=$(jq -er '.status.conditions[] | select(.type == "UpdatesAvailable" and .status == "True") |
    .message' <<< "${CLUSTER}")

echo "Checking for ${TARGET_VERSION} in ${UPDATES}"
jq -en --arg updates "${UPDATES}" --arg target ${TARGET_VERSION} \
    '[$updates | scan("[A-Za-z0-9.+_-]+")] | index($target) != null'

echo "Reading the target VKr ${TARGET_VERSION}"
RELEASE=$(kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} \
    get kubernetesrelease ${TARGET_VERSION/+/---} -o json)

echo "Checking that the VKr version matches ${TARGET_VERSION}"
jq -e --arg target ${TARGET_VERSION} '.spec.version == $target' <<< "${RELEASE}"

for CONDITION in Ready Compatible; do
    echo "Checking that the target VKr reports ${CONDITION}=True"
    jq -e --arg condition ${CONDITION} \
        'any(.status.conditions[]; .type == $condition and .status == "True")' <<< "${RELEASE}"
done

echo "Preparing the upgrade patch for the cluster revision that passed the checks"
PATCH=$(jq --arg target ${TARGET_VERSION} '[
    {op:"test", path:"/metadata/resourceVersion", value:.metadata.resourceVersion},
    {op:"replace", path:"/spec/topology/version", value:$target}
]' <<< "${CLUSTER}")

echo "Upgrade patch for ${CLUSTER_NAME}"
jq . <<< "${PATCH}"

echo "Starting the rolling upgrade to ${TARGET_VERSION}"
kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} \
    patch cluster ${CLUSTER_NAME} --type=json -p "${PATCH}"
