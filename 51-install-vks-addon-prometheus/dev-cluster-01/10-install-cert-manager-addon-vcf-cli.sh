#!/bin/bash
#-------------+------------------------------------------------------------------------+
# Script Name | 10-install-cert-manager-addon-vcf-cli.sh                               |
# Updated     | 2026-11-19                                                             |
# Version     | 1.28                                                                   |
# VCF Version | 9.1.1.0-545627-2026-09                                                 |
# Description | Install or update the cert-manager add-on using VCF CLI.               |
#-------------+------------------------------------------------------------------------+

#-------------+------------------------------------------------------------------------+
# Requirement | Details                                                                |
#-------------+------------------------------------------------------------------------+
# Runtime     | Bash on macOS or Linux.                                                |
# Tools       | VCF CLI 9.1.1, kubectl and standard shell utilities.                   |
# Access      | Existing authenticated Supervisor and workload contexts.               |
# Inputs      | Set context, cluster, Supervisor namespace and add-on releases.        |
# Permissions | Install cert-manager and update its add-on configuration.              |
# Network     | API access and package image pulls.                                    |
# Files       | Write access to deployment-files beside the script.                    |
# Behavior    | Changes context; command failures do not stop execution.               |
#-------------+------------------------------------------------------------------------+

# set -eo pipefail

CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01

CERT_MANAGER_RELEASE=cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1

READY_TIMEOUT=10m

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEPLOYMENT_FILES=${SCRIPT_DIR}/deployment-files
mkdir -p "${DEPLOYMENT_FILES}"

# ------------------------------------------------------------------------------------------------------------
# Install Cert Manager Addon using VCF CLI
#
# NAMESPACE           vmware-system-vks-public
# ADDONNAME           cert-manager
# VERSION             1.20.2+vmware.1-vks.1
# ADDON-RELEASE-NAME  cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1
# PACKAGE             cert-manager.kubernetes.vmware.com/1.20.2+vmware.1-vks.1  
# ------------------------------------------------------------------------------------------------------------

echo "Refresh Supervisor authentication."
vcf context refresh ${CONTEXT_NAME} >/dev/null 2>&1

echo "Select the target Supervisor namespace."
vcf context use ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}
# kubectl config use-context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}

echo "Check the pinned cert-manager release before installation."
vcf addon available-releases get ${CERT_MANAGER_RELEASE}

echo "Export the values from the exact cert-manager release to be installed."
vcf addon available-releases get ${CERT_MANAGER_RELEASE} \
    --values-config-file-output "${DEPLOYMENT_FILES}/cert-manager-default-data-values.yaml"

# ---------------------------------------+--------------------------+--------------------------------------------------------+
# Recommended cert-manager settings                                                                                          |
# ---------------------------------------+--------------------------+--------------------------------------------------------+
# Setting                                | Recommended              | Purpose                                                |
# ---------------------------------------+--------------------------+--------------------------------------------------------+
# certManager.pspNames                   | vmware-system-privileged | Retain VMware package security configuration.          |
# controller.enableGatewayAPI            | true                     | Enable Gateway API certificate management.             |
# controller.enableGatewayAPIListenerSet | false                    | Disable experimental ListenerSet integration.          |
# deploymentMode.resources.requests.cpu  | 10m                      | Retain default CPU request for deployment components.  |
# deploymentMode.resources.requests.memory| 64Mi                    | Retain default memory request.                         |
# issuers                                | []                       | Configure certificate issuers separately.              |
# kubernetes_distribution                | ""                       | Use automatic distribution detection.                  |
# kubernetes_version                     | ""                       | Use automatic Kubernetes version detection.            |
# namespace                              | cert-manager             | Deploy cert-manager in its dedicated namespace.        |
# nsLimitRange.defaultRequests.cpu       | 10m                      | Set default namespace CPU requests.                    |
# nsLimitRange.defaultRequests.memory    | 64Mi                     | Set default namespace memory requests.                 |
# priorityClassName                      | ""                       | Use default Kubernetes scheduling priority.            |
# ---------------------------------------+--------------------------+--------------------------------------------------------+

echo "Write the cert-manager data values file."
cat << EOF > "${DEPLOYMENT_FILES}/cert-manager-data-values.yaml"
certManager:
  pspNames:
    - vmware-system-privileged
# Enable standard Gateway API certificate integration.
controller:
  enableGatewayAPI: true
  enableGatewayAPIListenerSet: false
# Retain VMware default deployment resource requests.
deploymentMode:
  resources:
    requests:
      cpu: 10m
      memory: 64Mi
# Certificate issuers will be configured separately.
issuers: []
# Use package defaults for Kubernetes distribution and version.
kubernetes_distribution: ""
kubernetes_version: ""
# cert-manager installation namespace.
namespace: cert-manager
# Default namespace resource requests.
nsLimitRange:
  defaultRequests:
    cpu: 10m
    memory: 64Mi
# Use default Kubernetes scheduling priority.
priorityClassName: ""
EOF

echo "Check whether cert-manager is already installed for this cluster."
EXISTING_ADDON=$(kubectl --context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE} get addoninstall cert-manager-${CLUSTER_NAME} \
    -n ${CLUSTER_NAMESPACE} --ignore-not-found -o name)

# Create a new installation or update its existing configuration on reruns.
ADDON_ACTION=create
RELEASE_ARGS=(--addon-release-name ${CERT_MANAGER_RELEASE})
if [ -n "${EXISTING_ADDON}" ]; then
    ADDON_ACTION=update
    RELEASE_ARGS=()
fi

echo "${ADDON_ACTION} cert-manager using the saved values file."
vcf addon install ${ADDON_ACTION} cert-manager \
    --cluster-name ${CLUSTER_NAME} \
    --namespace ${CLUSTER_NAMESPACE} \
    "${RELEASE_ARGS[@]}" \
    --values-config-file "${DEPLOYMENT_FILES}/cert-manager-data-values.yaml" \
    --yes

echo "Wait for the cert-manager ClusterAddon to be created on the Supervisor."
kubectl wait clusteraddon/${CLUSTER_NAME}-cert-manager \
    -n ${CLUSTER_NAMESPACE} --for=create --timeout=${READY_TIMEOUT}

echo "Wait for cert-manager readiness; stop if the wait times out."
kubectl wait clusteraddon/${CLUSTER_NAME}-cert-manager \
    -n ${CLUSTER_NAMESPACE} --for=condition=Ready --timeout=${READY_TIMEOUT}

echo "Display the add-on status after the readiness check."
vcf addon install list --cluster-name ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE}

echo "Refresh workload cluster authentication and retain error messages."
vcf context refresh ${CLUSTER_NAME} >/dev/null 2>&1

echo "Select the workload cluster context."
vcf context use ${CLUSTER_NAME}:${CLUSTER_NAME}
# kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

echo "------------------------------------------------------------------------------------------------------------"
echo "Display cert-manager resources after the readiness checks."
kubectl get all -n cert-manager
echo "------------------------------------------------------------------------------------------------------------"

