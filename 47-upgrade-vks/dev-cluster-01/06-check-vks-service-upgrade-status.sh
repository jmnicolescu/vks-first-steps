#!/usr/bin/env bash
#-------------+--------------------------------------------------------------------------+
# Script Name | 06-check-vks-service-upgrade-status.sh                                   |
# Updated     | 2026-12-01                                                               |
# Version     | 1.1                                                                      |
# VCF Version | 9.1.1                                                                    |
# Description | Check the installed VKS version and the health of its service components.|
#-------------+--------------------------------------------------------------------------+

#-------------+--------------------------------------------------------------------------+
# Requirement | Details                                                                  |
#-------------+--------------------------------------------------------------------------+
# Runtime     | Bash with vcf, kubectl, jq 1.6+ and column.                              |
# Access      | Supervisor context with read access to namespaces, package installs,     |
#             | deployments, daemon sets and pods.                                       |
#-------------+--------------------------------------------------------------------------+
set -eo pipefail

CONTEXT_NAME=supervisor
TARGET_VERSION=3.8.0+v1.37
PACKAGE_NAMESPACE=vmware-system-supervisor-services
PACKAGE_NAME=svc-tkg.vsphere.vmware.com

echo "Refreshing authentication for ${CONTEXT_NAME}"
vcf context refresh ${CONTEXT_NAME} >/dev/null 2>&1

echo "VKS Supervisor Service upgrade"
SERVICE=$(kubectl --context ${CONTEXT_NAME} -n ${PACKAGE_NAMESPACE} get pkgi ${PACKAGE_NAME} -o json)
jq -r --arg target ${TARGET_VERSION} '
    "Target version     \($target)",
    "Requested version  \(.spec.packageRef.versionSelection.constraints)",
    "Installed version  \(.status.version // "Pending")",
    "Reconciliation     \(.status.friendlyDescription // "Pending")"
' <<< "${SERVICE}"

if jq -e '.spec.paused == true or any(.status.conditions[]?;
    .type == "ReconcileFailed" and .status == "True")' <<< "${SERVICE}" >/dev/null; then
    echo "VKS upgrade: Blocked. Review the package reconciliation status above."
    exit 1
fi

if ! jq -e --arg target ${TARGET_VERSION} '.spec.packageRef.versionSelection.constraints == $target' <<< "${SERVICE}" >/dev/null; then
    echo "VKS upgrade: The service package is not targeting ${TARGET_VERSION}."
    exit 1
fi

if ! jq -e --arg target ${TARGET_VERSION} '.status.version == $target and
    .status.observedGeneration == .metadata.generation and
    any(.status.conditions[]?; .type == "ReconcileSucceeded" and .status == "True")' <<< "${SERVICE}" >/dev/null; then
    echo "VKS upgrade: Pending reconciliation of ${TARGET_VERSION}."
    exit 1
fi

echo "Finding the VKS service namespace"
NAMESPACES=$(kubectl --context ${CONTEXT_NAME} get namespaces -l appplatform.vmware.com/serviceId=tkg -o json)
SERVICE_NAMESPACE=$(jq -er '[.items[] | select(.metadata.deletionTimestamp == null) | .metadata.name] |
    if length == 1 then .[0] else error("Expected one active VKS service namespace") end' <<< "${NAMESPACES}")

echo "VKS component health in ${SERVICE_NAMESPACE}"
COMPONENTS=$(kubectl --context ${CONTEXT_NAME} -n ${SERVICE_NAMESPACE} get pkgi,deploy,ds,pods -o json)
ROWS=$(jq -r '
    def condition($name): any(.status.conditions[]?; .type == $name and .status == "True");
    def current: .status.observedGeneration == .metadata.generation;
    def healthy:
        if .metadata.deletionTimestamp then false
        elif .kind == "PackageInstall" then current and .spec.paused != true and condition("ReconcileSucceeded")
        elif .kind == "Deployment" then current and .status.updatedReplicas == .spec.replicas
            and .status.availableReplicas == .spec.replicas and .status.replicas == .spec.replicas
        elif .kind == "DaemonSet" then current and .status.updatedNumberScheduled == .status.desiredNumberScheduled
            and .status.numberAvailable == .status.desiredNumberScheduled and .status.numberMisscheduled == 0
        elif .kind == "Pod" then .status.phase == "Succeeded" or (.status.phase == "Running" and condition("Ready"))
        else false end;
    .items | group_by(.kind)[] |
    [.[0].kind, (map(select(healthy)) | length), length, (map(select(healthy | not) | .metadata.name) | join(", "))] | @tsv
' <<< "${COMPONENTS}")
printf 'COMPONENT\tHEALTHY\tTOTAL\tNEEDS ATTENTION\n%s\n' "${ROWS}" | column -t -s $'\t'

if ! awk -F '\t' '$2 != $3 {bad=1} END {exit (bad || NR != 4)}' <<< "${ROWS}"; then
    echo "VKS service health: Degraded. Check missing or unhealthy components in ${SERVICE_NAMESPACE}."
    exit 1
fi

echo "VKS service health: Healthy. Version ${TARGET_VERSION} is installed and reconciled."
