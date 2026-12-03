#!/bin/bash
#--------------+----------------------------------------------------------------------+
# Script Name  | 13-install-headlamp-addon-vcf-cli.sh                                 |
# Updated      | 2027-02-09                                                           |
# Version      | 1.35                                                                 |
# VCF Version  | 9.1.1.0-545627-2026-09                                               |
# Description  | Install Headlamp using the Gateway created by script 12.             |
#--------------+----------------------------------------------------------------------+

#--------------+----------------------------------------------------------------------+
# Requirement  | Details                                                              |
#--------------+----------------------------------------------------------------------+
# Runtime      | Bash on macOS or Linux.                                              |
# Tools        | VCF CLI 9.1.1, kubectl and standard shell utilities.                 |
# Access       | Existing authenticated Supervisor and workload contexts.             |
# Inputs       | Set context, cluster, Supervisor namespace and add-on release.       |
# Permissions  | Manage add-ons, namespaces, TLS, service accounts and cluster RBAC.  |
# Network      | API access, package image pulls and LoadBalancer provisioning.       |
# Files        | Write access to deployment-files beside the script.                  |
# Behavior     | Changes context; stops on command or pipeline failure.               |
# Certificates | Matching certificates/<FQDN>.key and <FQDN>.cer.plusCA.              |
#--------------+----------------------------------------------------------------------+

# Choose one Headlamp installer for DEV. Run either script 13 or script 14.
#---------------+-----------------------------------------------------+----------------------------------------------------+
# Access        | Script 13 - scoped permissions                      | Script 14 - cluster-admin                          |
#---------------+-----------------------------------------------------+----------------------------------------------------+
# Dashboard     | Read configured resources, including Secret values  | Read and modify all DEV resources, including       |
#               | across all namespaces.                              | Secrets and RBAC rules.                            |
# Management    | Manage PersistentVolumeClaims, PersistentVolumes,   | Manage storage and workloads, delete namespaces,   |
#               | StorageClasses and VolumeAttributesClasses.         | and grant permissions to other users.              |
# New resources | Additional resource types may need a new RBAC rule. | The existing binding covers future resource types. |
#---------------+-----------------------------------------------------+----------------------------------------------------+
# set -e -o pipefail

CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01

# Set the upstream Headlamp version to install
HEADLAMP_RELEASE=headlamp.kubernetes.vmware.com.0.42.0-vmware.1-vks.1
HEADLAMP_NAMESPACE=headlamp
READY_TIMEOUT=10m
HEADLAMP_TOKEN_HOURS=8

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)
DEPLOYMENT_FILES=${SCRIPT_DIR}/deployment-files
CERTIFICATES_DIR=${SCRIPT_DIR}/certificates
mkdir -p "${DEPLOYMENT_FILES}"

APP_FQDN=dev-headlamp.platformlab.vcf
TLS_SECRET=headlamp-gateway-tls
SERVER_PRIVATE_KEY_PATH=${CERTIFICATES_DIR}/${APP_FQDN}.key
SERVER_CERTIFICATE_CHAIN_PATH=${CERTIFICATES_DIR}/${APP_FQDN}.cer.plusCA

GATEWAY_NAME=headlamp-istio-gateway

# ------------------------------------------------------------------------------------------------------------
# Create TLS_SECRET=headlamp-gateway-tls
# ------------------------------------------------------------------------------------------------------------

echo "Refresh workload cluster authentication."
vcf context refresh ${CLUSTER_NAME} >/dev/null 2>&1

echo "Select the workload Kubernetes context."
vcf context use ${CLUSTER_NAME}:${CLUSTER_NAME}
# kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

echo "Write the namespace manifest with privileged Pod Security labels."
cat << EOF > "${DEPLOYMENT_FILES}/11-create-${HEADLAMP_NAMESPACE}-namespace.yaml"
apiVersion: v1
kind: Namespace
metadata:
  name: ${HEADLAMP_NAMESPACE}
  labels:
    pod-security.kubernetes.io/enforce: privileged
    pod-security.kubernetes.io/audit: privileged
    pod-security.kubernetes.io/warn: privileged
EOF

echo "Apply the application namespace configuration."
kubectl apply -f "${DEPLOYMENT_FILES}/11-create-${HEADLAMP_NAMESPACE}-namespace.yaml"

echo "Create or update the TLS Secret without saving the private key in output files."
kubectl create secret tls ${TLS_SECRET} \
    --cert="${SERVER_CERTIFICATE_CHAIN_PATH}" --key="${SERVER_PRIVATE_KEY_PATH}" \
    --namespace=${HEADLAMP_NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -

echo "Display the TLS Secret metadata."
kubectl get secret ${TLS_SECRET} --namespace=${HEADLAMP_NAMESPACE}

# ------------------------------------------------------------------------------------------------------------
# Install Headlamp Addon using VCF CLI
#
# NAMESPACE           vmware-system-vks-public
# ADDONNAME           Headlamp
# VERSION             0.42.0+vmware.1-vks.1
# ADDON-RELEASE-NAME  headlamp.kubernetes.vmware.com.0.42.0-vmware.1-vks.1
# PACKAGE             headlamp.kubernetes.vmware.com.0.42.0-vmware.1-vks.1  
# ------------------------------------------------------------------------------------------------------------
 
echo "Refresh Supervisor authentication."
vcf context refresh ${CONTEXT_NAME} >/dev/null 2>&1

echo "Select the target Supervisor namespace."
vcf context use ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}
kubectl config use-context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}

echo "Check the pinned Headlamp release before installation."
vcf addon available-releases get ${HEADLAMP_RELEASE}

echo "Export the values from the exact Headlamp release to be installed."
vcf addon available-releases get ${HEADLAMP_RELEASE} \
    --values-config-file-output "${DEPLOYMENT_FILES}/headlamp-default-data-values.yaml"

# Recommended configuration for deploying Headlamp as a VKS-managed add-on, using a dedicated Istio Gateway API deployment and enterprise TLS certificates.
# ----------------------------------------+---------------------------------------------+--------------------------------------------------------------+
# Setting                                 | Recommended                                 | Purpose                                                      |
# ----------------------------------------+---------------------------------------------+--------------------------------------------------------------+
# config.extraArgs                        | []                                          | Retain default Headlamp arguments.                           |
# config.pluginsDir                       | /headlamp-plugins                           | Use the standard plugin directory.                           |
# config.watchPlugins                     | false                                       | Disable continuous plugin directory monitoring.              |
# createNamespace                         | false                                       | Use the pre-created Headlamp namespace containing TLS.       |
# gatewayApi.enabled                      | true                                        | Enable Gateway API integration for Headlamp.                 |
# gatewayApi.gateway.className            | istio                                       | Use the Istio Gateway API controller.                        |
# gatewayApi.gateway.create               | false                                        | Use the existing dedicated Gateway for Headlamp.                     |
# gatewayApi.gateway.name                 | headlamp-istio-gateway                      | Name the dedicated Headlamp Gateway.                         |
# hostname                                | dev-headlamp.platformlab.vcf                | Set the Headlamp application hostname.                       |
# image.pullPolicy                        | IfNotPresent                                | Reuse locally cached container images.                       |
# image.repository                        | ""                                          | Retain the VMware-managed image repository.                  |
# image.tag                               | ""                                          | Retain the package-managed image version.                    |
# installedAddons                         | []                                          | Retain the default optional add-on configuration.            |
# namespace                               | headlamp                                    | Deploy Headlamp in its dedicated namespace.                  |
# nodeSelector.kubernetes.io/os           | linux                                       | Schedule Headlamp on Linux worker nodes.                     |
# nsLimitRange.defaultRequests.cpu        | 100m                                        | Set default namespace CPU requests.                          |
# nsLimitRange.defaultRequests.memory     | 128Mi                                       | Set default namespace memory requests.                       |
# oidc.enabled                            | false                                       | Use Kubernetes token authentication for initial testing.     |
# oidc.usePKCE                            | false                                       | Retain default PKCE setting while OIDC is disabled.          |
# pluginsManager.enabled                  | false                                       | Avoid additional dynamic plugin management.                  |
# priorityClassName                       | ""                                          | Use default Kubernetes scheduling priority.                  |
# replicaCount                            | 2                                           | Provide redundancy for the Headlamp deployment.              |
# resources.requests.cpu                  | 100m                                        | Reserve baseline CPU resources.                              |
# resources.requests.memory               | 128Mi                                       | Reserve baseline memory resources.                           |
# resources.limits.cpu                    | 500m                                        | Limit maximum CPU consumption.                               |
# resources.limits.memory                 | 512Mi                                       | Allow additional memory for dashboard plugins.               |
# service.type                            | ClusterIP                                   | Keep Headlamp internal to the VKS cluster.                   |
# service.port                            | 443                                         | Expose the HTTPS service internally.                         |
# service.targetPort                      | 443                                         | Forward traffic to the Headlamp HTTPS endpoint.              |
# tls.certManager.enabled                 | false                                       | Use an existing enterprise-issued TLS certificate.           |
# tls.existingSecret                      | headlamp-gateway-tls                        | Reference the pre-created Kubernetes TLS Secret.             |
# tolerations                             | []                                          | Use standard worker node scheduling.                         |
# ----------------------------------------+---------------------------------------------+--------------------------------------------------------------+

cat << EOF > "${DEPLOYMENT_FILES}/headlamp-data-values.yaml"
config:
  extraArgs: []
  pluginsDir: /headlamp-plugins
  watchPlugins: false
  

# Pre-create the namespace to stage the TLS Secret before Headlamp is deployed.
createNamespace: false

gatewayApi:
  enabled: true
  gateway:
    className: istio
    create: false
    name: ${GATEWAY_NAME}

hostname: ${APP_FQDN}

# Package-managed image; do not override the repository or tag.
image:
  pullPolicy: IfNotPresent
  repository: ""
  tag: ""

installedAddons: []

namespace: ${HEADLAMP_NAMESPACE}

nodeSelector:
  kubernetes.io/os: linux

nsLimitRange:
  defaultRequests:
    cpu: 100m
    memory: 128Mi

# Token login for lab validation. Use an identity provider and least-privilege RBAC in production.
oidc:
  enabled: false
  useCookie: false
  usePKCE: false

pluginsManager:
  enabled: false

priorityClassName: ""

replicaCount: 2

resources:
  limits:
    cpu: 500m
    memory: 512Mi
  requests:
    cpu: 100m
    memory: 128Mi

# Request a ClusterIP Service for the Headlamp Gateway backend.
service:
  port: 443
  targetPort: 443
  type: ClusterIP

# Use the pre-created enterprise TLS Secret in the headlamp namespace.
tls:
  certManager:
    enabled: false
  existingSecret: ${TLS_SECRET}

tolerations: []
EOF

echo "Check whether Headlamp is already installed for this cluster."
EXISTING_ADDON=$(kubectl --context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE} get addoninstall headlamp-${CLUSTER_NAME} \
    -n ${CLUSTER_NAMESPACE} --ignore-not-found -o name)

echo "Select create or update for the Headlamp installation."
ADDON_ACTION=create
RELEASE_ARGS=(--addon-release-name ${HEADLAMP_RELEASE})
if [ -n "${EXISTING_ADDON}" ]; then
    ADDON_ACTION=update
    RELEASE_ARGS=()
fi

echo "${ADDON_ACTION} Headlamp using the saved values file."
vcf addon install ${ADDON_ACTION} headlamp \
    --cluster-name ${CLUSTER_NAME} \
    --namespace ${CLUSTER_NAMESPACE} \
    "${RELEASE_ARGS[@]}" \
    --values-config-file "${DEPLOYMENT_FILES}/headlamp-data-values.yaml" \
    --yes

echo "Wait for the Headlamp ClusterAddon to be created on the Supervisor."
kubectl wait clusteraddon/${CLUSTER_NAME}-headlamp \
    -n ${CLUSTER_NAMESPACE} --for=create --timeout=${READY_TIMEOUT}

echo "Wait for Headlamp readiness; stop if the wait times out."
kubectl wait clusteraddon/${CLUSTER_NAME}-headlamp \
    -n ${CLUSTER_NAMESPACE} --for=condition=Ready --timeout=${READY_TIMEOUT}

echo "Display the add-on status after the readiness check."
vcf addon install list --cluster-name ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE}


echo "Refresh workload cluster authentication."
vcf context refresh ${CLUSTER_NAME} >/dev/null 2>&1

echo "Select the workload cluster context for Headlamp authentication."
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

# Permissions for system:serviceaccount:kube-system:headlamp-admin on the workload cluster.
# ClusterRoleBindings grant access at cluster scope, including all namespaces.
# The Verbs column shows explicit rules. The aggregated view role can add overlapping permissions.
#---------------------------------+------------------------------+--------------------+--------------------------------------------------------------------------------+
# Resource or grant               | API group                    | Verbs              | What Headlamp can show                                                         |
#---------------------------------+------------------------------+--------------------+--------------------------------------------------------------------------------+
# backendtlspolicies              | gateway.networking.k8s.io    | get, list, watch   | Backend TLS settings when the Headlamp API version is served.                  |
# clusterrolebindings             | rbac.authorization.k8s.io    | get, list, watch   | Who receives a ClusterRole across the cluster.                                 |
# clusterroles                    | rbac.authorization.k8s.io    | get, list, watch   | Reusable RBAC rules defined at cluster scope.                                  |
# customresourcedefinitions       | apiextensions.k8s.io         | get, list, watch   | Installed custom resource types, versions and schemas.                         |
# gatewayclasses                  | gateway.networking.k8s.io    | get, list, watch   | Gateway classes and the controllers that manage them.                          |
# gateways                        | gateway.networking.k8s.io    | get, list, watch   | Gateway listeners, addresses and status.                                       |
# grpcroutes                      | gateway.networking.k8s.io    | get, list, watch   | gRPC routing rules, parent Gateways and backends.                              |
# httproutes                      | gateway.networking.k8s.io    | get, list, watch   | HTTP routing rules, parent Gateways and backends.                              |
# ingressclasses                  | networking.k8s.io            | get, list, watch   | Ingress classes and the controllers that manage them.                          |
# ingresses                       | networking.k8s.io            | get, list, watch   | Ingress routing rules, hosts, TLS settings and backends.                       |
# leases                          | coordination.k8s.io          | get, list, watch   | Lease holders and renewal times for leader election and heartbeats.            |
# nodes                           | Core                         | get, list, watch   | Node inventory, status, capacity and labels.                                   |
# nodes                           | metrics.k8s.io               | get, list          | CPU and memory usage by node.                                                  |
# persistentvolumeclaims          | Core                         | Full management    | Manage storage claims in all namespaces.                                       |
# persistentvolumes               | Core                         | Full management    | Create, inspect, update and delete PersistentVolume objects.                   |
# priorityclasses                 | scheduling.k8s.io            | get, list, watch   | Pod scheduling priorities and preemption policies.                             |
# referencegrants                 | gateway.networking.k8s.io    | get, list, watch   | Which cross-namespace Gateway API references are allowed.                      |
# rolebindings                    | rbac.authorization.k8s.io    | get, list, watch   | Who receives a Role or ClusterRole in each namespace.                          |
# roles                           | rbac.authorization.k8s.io    | get, list, watch   | Permission rules defined within each namespace.                                |
# runtimeclasses                  | node.k8s.io                  | get, list, watch   | Container runtime handlers, scheduling and overhead settings.                  |
# secrets                         | Core                         | get, list, watch   | Secret metadata and values in every namespace.                                 |
# serviceaccounts                 | Core                         | get, list, watch   | Service accounts and their metadata across namespaces.                         |
# storageclasses                  | storage.k8s.io               | Full management    | Manage volume provisioning classes and their settings.                         |
# validatingwebhookconfigurations | admissionregistration.k8s.io | get, list, watch   | Admission validation webhooks, targets and matching rules.                     |
# view (ClusterRole)              | Multiple                     | As defined by view | Namespaces, workloads, Services, ConfigMaps, events, pod logs and pod metrics. |
# volumeattributesclasses         | storage.k8s.io               | Full management    | Manage classes for changing supported CSI volume attributes.                   |
# xbackendtrafficpolicies         | gateway.networking.x-k8s.io  | get, list, watch   | Backend traffic policies when the experimental API is installed.               |
#---------------------------------+------------------------------+--------------------+--------------------------------------------------------------------------------+
# Full management grants create, delete, deletecollection, get, list, patch, update and watch.

echo "Create or update the Headlamp service account."
kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} create serviceaccount headlamp-admin -n kube-system \
    --dry-run=client -o yaml | kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} apply -f -

echo "Create or update the Headlamp dashboard view binding."
kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} create clusterrolebinding headlamp-dashboard-view \
    --serviceaccount=kube-system:headlamp-admin \
    --clusterrole=view --dry-run=client -o yaml | kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} apply -f -

echo "Create or update the Headlamp node inventory role."
kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} create clusterrole headlamp-dashboard-node-reader \
    --verb=get,list,watch --resource=nodes \
    --dry-run=client -o yaml | kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} apply -f -

echo "Bind the Headlamp node inventory role to the login service account."
kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} create clusterrolebinding headlamp-dashboard-node-reader \
    --serviceaccount=kube-system:headlamp-admin \
    --clusterrole=headlamp-dashboard-node-reader \
    --dry-run=client -o yaml | kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} apply -f -

echo "Create or update the Headlamp node metrics role."
kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} create clusterrole headlamp-admin-node-metrics \
    --verb=get,list --resource=nodes.metrics.k8s.io \
    --dry-run=client -o yaml | kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} apply -f -

echo "Bind the Headlamp node metrics role to the login service account."
kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} create clusterrolebinding headlamp-admin-node-metrics \
    --serviceaccount=kube-system:headlamp-admin \
    --clusterrole=headlamp-admin-node-metrics \
    --dry-run=client -o yaml | kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} apply -f -

echo "Create or update the Headlamp custom resource definition reader role."
kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} create clusterrole headlamp-dashboard-crd-reader \
    --verb=get,list,watch --resource=customresourcedefinitions.apiextensions.k8s.io \
    --dry-run=client -o yaml | kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} apply -f -

echo "Bind the Headlamp custom resource definition reader role to the login service account."
kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} create clusterrolebinding headlamp-dashboard-crd-reader \
    --serviceaccount=kube-system:headlamp-admin \
    --clusterrole=headlamp-dashboard-crd-reader \
    --dry-run=client -o yaml | kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} apply -f -

echo "Grant the Headlamp login service account dashboard read access and storage management access."
kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} apply -f - <<'EOF'
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: headlamp-dashboard-resource-reader
rules:
  - apiGroups: [""]
    resources: [secrets, serviceaccounts]
    verbs: [get, list, watch]
  - apiGroups: [rbac.authorization.k8s.io]
    resources: [roles, clusterroles, rolebindings, clusterrolebindings]
    verbs: [get, list, watch]
  - apiGroups: [scheduling.k8s.io]
    resources: [priorityclasses]
    verbs: [get, list, watch]
  - apiGroups: [node.k8s.io]
    resources: [runtimeclasses]
    verbs: [get, list, watch]
  - apiGroups: [coordination.k8s.io]
    resources: [leases]
    verbs: [get, list, watch]
  - apiGroups: [admissionregistration.k8s.io]
    resources: [validatingwebhookconfigurations]
    verbs: [get, list, watch]
  - apiGroups: [networking.k8s.io]
    resources: [ingresses, ingressclasses]
    verbs: [get, list, watch]
  - apiGroups: [gateway.networking.k8s.io]
    resources: [gateways, gatewayclasses, httproutes, grpcroutes, referencegrants, backendtlspolicies]
    verbs: [get, list, watch]
  - apiGroups: [gateway.networking.x-k8s.io]
    resources: [xbackendtrafficpolicies]
    verbs: [get, list, watch]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: headlamp-dashboard-resource-reader
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: headlamp-dashboard-resource-reader
subjects:
  - kind: ServiceAccount
    name: headlamp-admin
    namespace: kube-system
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: headlamp-dashboard-storage-manager
rules:
  - apiGroups: [""]
    resources: [persistentvolumeclaims, persistentvolumes]
    verbs: [create, delete, deletecollection, get, list, patch, update, watch]
  - apiGroups: [storage.k8s.io]
    resources: [storageclasses, volumeattributesclasses]
    verbs: [create, delete, deletecollection, get, list, patch, update, watch]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: headlamp-dashboard-storage-manager
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: headlamp-dashboard-storage-manager
subjects:
  - kind: ServiceAccount
    name: headlamp-admin
    namespace: kube-system
EOF

echo "Generate the Headlamp authentication token."
HEADLAMP_TOKEN=$(kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} create token headlamp-admin \
    -n kube-system --duration=${HEADLAMP_TOKEN_HOURS}h)

echo "Retrieve the Gateway IP address."
LB_IP=$(kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} get gateways.gateway.networking.k8s.io ${GATEWAY_NAME} -n ${HEADLAMP_NAMESPACE} \
    -o jsonpath='{.status.addresses[0].value}')

echo ""
echo "+------------------------------------------------------------------------------------------------------------+"
echo "| Headlamp Access Information                                                                                |"
echo "+------------------------------------------------------------------------------------------------------------+"
printf "| %-20s : %-81s |\n" "Gateway IP Address" "${LB_IP}"
printf "| %-20s : %-81s |\n" "DNS A Record" "${APP_FQDN} -> ${LB_IP}"
echo "+------------------------------------------------------------------------------------------------------------+"
echo ""
echo "+------------------------------------------------------------------------------------------------------------+"
echo "| Headlamp Authentication Token                                                                              |"
echo "+------------------------------------------------------------------------------------------------------------+"
echo "Headlamp authenticates as system:serviceaccount:kube-system:headlamp-admin."
echo ""
echo "+------------------------------------------------------------------------------------------------------------+"
echo "${HEADLAMP_TOKEN}"
echo "+------------------------------------------------------------------------------------------------------------+"
echo ""
echo "The Headlamp token is valid for ${HEADLAMP_TOKEN_HOURS} hours from issuance."
echo "Run this command to generate a new token."
echo "kubectl --context ${CLUSTER_NAME}:${CLUSTER_NAME} create token headlamp-admin -n kube-system --duration=${HEADLAMP_TOKEN_HOURS}h"


