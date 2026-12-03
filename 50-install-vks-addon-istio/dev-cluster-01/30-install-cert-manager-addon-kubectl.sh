#!/bin/bash
#-------------+-------------------------------------------------------------------+
# Script Name | 30-install-cert-manager-addon-kubectl.sh                          |
# Updated     | 2026-11-19                                                        |
# Version     | 1.1                                                               |
# VCF Version | 9.1.1.0-545627-2026-09                                            |
# Description | Install the cert-manager add-on using kubectl.                    |
#-------------+-------------------------------------------------------------------+

#-------------+-------------------------------------------------------------------+
# Requirement | Details                                                           |
#-------------+-------------------------------------------------------------------+
# Tools       | Bash, kubectl, jq and standard shell utilities.                   |
# Access      | Authenticated Supervisor and workload contexts; no login refresh. |
# Inputs      | Set context, cluster, Supervisor namespace and add-on releases.   |
# Permissions | Install cert-manager and update its add-on configuration.         |
# Network     | API access and package image pulls.                               |
# Files       | Write access to deployment-files beside the script.               |
# Behavior    | Changes context; command failures do not stop execution.          |
#-------------+-------------------------------------------------------------------+
set -eo pipefail

CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01

CERT_MANAGER_RELEASE=cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1

READY_TIMEOUT=10m

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEPLOYMENT_FILES=${SCRIPT_DIR}/deployment-files
mkdir -p "${DEPLOYMENT_FILES}"

# ------------------------------------------------------------------------------------------------------------
# Install Cert Manager Addon using kubectl
#
# NAMESPACE           vmware-system-vks-public
# ADDONNAME           cert-manager
# VERSION             1.20.2+vmware.1-vks.1
# ADDON-RELEASE-NAME  cert-manager.kubernetes.vmware.com.1.20.2-vmware.1-vks.1
# PACKAGE             cert-manager.kubernetes.vmware.com/1.20.2+vmware.1-vks.1  
# ------------------------------------------------------------------------------------------------------------

echo "Select the target Supervisor namespace."
kubectl config use-context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}

echo "Check the pinned cert-manager release before installation."
kubectl get addonrelease ${CERT_MANAGER_RELEASE} -n vmware-system-vks-public

echo "Export the values from the exact cert-manager release to be installed."
ADDON_CONFIG_DEFINITION=$(kubectl get addonrelease ${CERT_MANAGER_RELEASE} \
    -n vmware-system-vks-public -o jsonpath='{.spec.addonConfigDefinitionRef.name}')

kubectl get addonconfigdefinition ${ADDON_CONFIG_DEFINITION} \
    -n vmware-system-vks-public -o json | \
    jq '.spec.schema.openAPIV3Schema | def defaults: if has("default") then .default elif .properties then .properties | map_values(defaults) else null end; defaults' \
    > "${DEPLOYMENT_FILES}/cert-manager-default-data-values.yaml"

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
if [ -n "${EXISTING_ADDON}" ]; then
    ADDON_ACTION=update
    ADDON_CONFIG_DEFINITION=$(kubectl get addonconfig ${CLUSTER_NAME}-cert-manager \
        -n ${CLUSTER_NAMESPACE} -o jsonpath='{.spec.addonConfigDefinitionRef.name}')
fi

echo "${ADDON_ACTION} cert-manager using the saved values file."
cat << EOF > "${DEPLOYMENT_FILES}/cert-manager-addonconfig.yaml"
apiVersion: addons.kubernetes.vmware.com/v1alpha1
kind: AddonConfig
metadata:
  name: ${CLUSTER_NAME}-cert-manager
  namespace: ${CLUSTER_NAMESPACE}
spec:
  addonConfigDefinitionRef:
    name: ${ADDON_CONFIG_DEFINITION}
    namespace: vmware-system-vks-public
  clusterName: ${CLUSTER_NAME}
  values:
EOF
sed 's/^/    /' "${DEPLOYMENT_FILES}/cert-manager-data-values.yaml" \
    >> "${DEPLOYMENT_FILES}/cert-manager-addonconfig.yaml"

kubectl apply -f "${DEPLOYMENT_FILES}/cert-manager-addonconfig.yaml"

if [ -z "${EXISTING_ADDON}" ]; then
    cat << EOF > "${DEPLOYMENT_FILES}/cert-manager-addoninstall.yaml"
apiVersion: addons.kubernetes.vmware.com/v1alpha1
kind: AddonInstall
metadata:
  name: cert-manager-${CLUSTER_NAME}
  namespace: ${CLUSTER_NAMESPACE}
spec:
  addonRef:
    name: cert-manager
  addonConfigNameTemplate: ${CLUSTER_NAME}-cert-manager
  releaseFilter:
    ref:
      name: ${CERT_MANAGER_RELEASE}
      namespace: vmware-system-vks-public
  clusters:
    - selector:
        matchLabels:
          cluster.x-k8s.io/cluster-name: ${CLUSTER_NAME}
  crossNamespaceSelection: Blocked
  stopMatchingBehavior: Delete
EOF

    kubectl create -f "${DEPLOYMENT_FILES}/cert-manager-addoninstall.yaml"
fi

echo "Wait for the cert-manager ClusterAddon to be created on the Supervisor."
kubectl wait clusteraddon/${CLUSTER_NAME}-cert-manager \
    -n ${CLUSTER_NAMESPACE} --for=create --timeout=${READY_TIMEOUT}

echo "Wait for cert-manager readiness; stop if the wait times out."
kubectl wait clusteraddon/${CLUSTER_NAME}-cert-manager \
    -n ${CLUSTER_NAMESPACE} --for=condition=Ready --timeout=${READY_TIMEOUT}

echo "Display the add-on status after the readiness check."
kubectl get clusteraddons -n ${CLUSTER_NAMESPACE} \
    -l cluster.x-k8s.io/cluster-name=${CLUSTER_NAME}

echo "Select the workload cluster context."
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

echo "------------------------------------------------------------------------------------------------------------"
echo "Display cert-manager resources after the readiness checks."
kubectl get all -n cert-manager
echo "------------------------------------------------------------------------------------------------------------"

