#!/usr/bin/env bash
#-------------+-------------------------------------------------------------------------------+
# Script Name | 04-check-vks-cluster-upgrade-status.sh                                        |
# Updated     | 2026-12-01                                                                    |
# Version     | 1.3                                                                           |
# VCF Version | 9.1.1                                                                         |
# Description | Display VKr rollout progress and report final cluster health.                 |
#-------------+-------------------------------------------------------------------------------+

#-------------+-------------------------------------------------------------------------------+
# Requirement | Details                                                                       |
#-------------+-------------------------------------------------------------------------------+
# Runtime     | Bash on macOS or Linux with vcf, kubectl and jq 1.6+, and column.             |
# Access      | Supervisor context with read access to the workload cluster and its machines. |
#-------------+-------------------------------------------------------------------------------+
set -eo pipefail

CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01
TARGET_VERSION=v1.36.4+vmware.2-vkr.3
PROGRESS_INTERVAL=30
ADDON_RECHECKS=2

MACHINE_SELECTOR=cluster.x-k8s.io/cluster-name=${CLUSTER_NAME}
NODE_VERSION=${TARGET_VERSION%-vkr.*}

echo "Refreshing authentication for ${CONTEXT_NAME}"
vcf context refresh ${CONTEXT_NAME} >/dev/null 2>&1

while true; do
    echo "Cluster upgrade status for ${CLUSTER_NAME} at $(date '+%H:%M:%S')"
    CLUSTER=$(kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} get cluster ${CLUSTER_NAME} -o json)
    echo "Node status and running Kubernetes version"
    MACHINES=$(kubectl --context ${CONTEXT_NAME} -n ${CLUSTER_NAMESPACE} get machines -l ${MACHINE_SELECTOR} -o json)
    jq -r '
        def role: if (.metadata.labels | has("cluster.x-k8s.io/control-plane")) then "control-plane" else "worker" end;
        def node_status:
            if .metadata.deletionTimestamp then "Deleting"
            elif .status.nodeRef.name == null then (.status.phase // "Provisioning")
            else ([.status.conditions[]? | select(.type == "NodeReady") | .status][0] |
                if . == "True" then "Ready" elif . == "False" then "NotReady" else "Unknown" end)
            end;
        ["NODE", "ROLE", "STATUS", "RUNNING VERSION"],
        (.items | sort_by(role, .metadata.name)[] |
            [(.status.nodeRef.name // .metadata.name), role, node_status, (.status.nodeInfo.kubeletVersion // "-")])
        | @tsv
    ' <<< "${MACHINES}" | column -t -s $'\t'

    VERSION=$(jq -r '.spec.topology.version' <<< "${CLUSTER}")
    if [[ ${VERSION} != ${TARGET_VERSION} && ${VERSION} != ${NODE_VERSION} ]]; then
        echo "Target upgrade has not been requested. Current topology version is ${VERSION}."
        exit 0
    fi

    EXPECTED=$(jq '.status.controlPlane.desiredReplicas + .status.workers.desiredReplicas' <<< "${CLUSTER}")
    UPDATED=$(jq --arg version ${NODE_VERSION} '[.items[] | select(.status.nodeInfo.kubeletVersion == $version and
        .metadata.deletionTimestamp == null and .status.nodeRef.name != null)] | length' <<< "${MACHINES}")
    TOTAL=$(jq '.items | length' <<< "${MACHINES}")
    echo "${UPDATED} of ${EXPECTED} desired nodes on ${NODE_VERSION} (${TOTAL} machines present)"

    if [[ ${EXPECTED} -gt 0 && ${UPDATED} == ${EXPECTED} && ${TOTAL} == ${EXPECTED} ]] &&
        jq -e '.status.observedGeneration == .metadata.generation and
            any(.status.conditions[]; .type == "RollingOut" and .status == "False")' <<< "${CLUSTER}" >/dev/null; then
        if jq -e 'any(.status.conditions[]; .type == "AddonsReconciled" and .status == "True")' <<< "${CLUSTER}" >/dev/null ||
            [[ ${ADDON_RECHECKS} -eq 0 ]]; then
            break
        fi
        echo "Node rollout complete. Waiting for add-ons (${ADDON_RECHECKS} rechecks remaining)."
        jq -r '.status.conditions[] | select(.type == "AddonsReconciled") |
            "AddonsReconciled: \(.status)  \(.reason // "")  \(.message // "")"' <<< "${CLUSTER}"
        ADDON_RECHECKS=$((ADDON_RECHECKS - 1))
    fi

    echo "Checking again in ${PROGRESS_INTERVAL} seconds."
    sleep ${PROGRESS_INTERVAL}
done

echo "Node rollout complete. Cluster health for ${CLUSTER_NAME}"
jq -r '.status | "Phase: \(.phase)",
    (.conditions[] | select(.type == "Available" or .type == "TopologyReconciled" or
        .type == "AddonsReconciled" or .type == "SystemChecksSucceeded") |
        "\(.type): \(.status)  \(.reason // "")" + (if .status != "True" and (.message // "") != "" then " — " + .message else "" end)),
    (("controlPlane", "workers") as $group | .[$group] | "\($group): \(.availableReplicas)/\(.desiredReplicas) replicas available, \(.upToDateReplicas) up to date")
' <<< "${CLUSTER}"

echo "Checking cluster conditions, control plane and workers"
if jq -e '.status | . as $s | .phase == "Provisioned" and
    all("Available", "TopologyReconciled", "AddonsReconciled", "SystemChecksSucceeded";
        . as $type | any($s.conditions[]; .type == $type and .status == "True")) and
    all(.controlPlane, .workers; .desiredReplicas > 0 and .replicas == .desiredReplicas and
        .availableReplicas == .desiredReplicas and .upToDateReplicas == .desiredReplicas)
' <<< "${CLUSTER}" >/dev/null &&
    jq -e 'all(.items[]; .status.phase == "Running" and
        any(.status.conditions[]; .type == "NodeReady" and .status == "True"))' <<< "${MACHINES}" >/dev/null; then
    echo "Cluster health: Healthy. All ${EXPECTED} nodes are ready on ${NODE_VERSION}."
else
    echo "Cluster health: Degraded. Review the cluster conditions and node status above."
    exit 1
fi
