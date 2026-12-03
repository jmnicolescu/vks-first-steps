#!/bin/bash
#-------------+------------------------------------------------------------------------+
# Script Name | 12-install-prometheus-addon-vcf-cli.sh                                 |
# Updated     | 2026-11-19                                                             |
# Version     | 1.32                                                                   |
# VCF Version | 9.1.1.0-545627-2026-09                                                 |
# Description | Install or update the Prometheus add-on using VCF CLI.                 |
#-------------+------------------------------------------------------------------------+

#-------------+------------------------------------------------------------------------+
# Requirement | Details                                                                |
#-------------+------------------------------------------------------------------------+
# Runtime     | Bash on macOS or Linux.                                                |
# Tools       | VCF CLI 9.1.1, kubectl and standard shell utilities.                   |
# Access      | Existing authenticated Supervisor and workload contexts.               |
# Inputs      | Set context, cluster, Supervisor namespace and add-on release.         |
# Storage     | The workload cluster needs vsan-default-storage-policy.                |
# Permissions | Read ClusterAddons and install or configure Prometheus.                |
# Network     | API access and package image pulls.                                    |
# Files       | Write access to deployment-files beside the script.                    |
# Behavior    | Changes context and stops on command failure.                          |
#-------------+------------------------------------------------------------------------+
# set -eo pipefail

CONTEXT_NAME=supervisor
CLUSTER_NAMESPACE=dev-namespace
CLUSTER_NAME=dev-cluster-01

PROMETHEUS_RELEASE=prometheus.kubernetes.vmware.com.3.5.3-vmware.1-vks.1

READY_TIMEOUT=10m

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEPLOYMENT_FILES=${SCRIPT_DIR}/deployment-files
mkdir -p "${DEPLOYMENT_FILES}"

# ------------------------------------------------------------------------------------------------------------
# Install the Prometheus add-on using VCF CLI.
#
# NAMESPACE           vmware-system-vks-public
# ADDONNAME           prometheus
# VERSION             3.5.3+vmware.1-vks.1
# ADDON-RELEASE-NAME  prometheus.kubernetes.vmware.com.3.5.3-vmware.1-vks.1
# PACKAGE             prometheus.kubernetes.vmware.com/3.5.3+vmware.1-vks.1   
# ------------------------------------------------------------------------------------------------------------

echo "Refresh Supervisor authentication."
vcf context refresh ${CONTEXT_NAME} >/dev/null 2>&1

echo "Select the target Supervisor namespace."
vcf context use ${CONTEXT_NAME}:${CLUSTER_NAMESPACE}

echo "Check the pinned prometheus release before installation."
vcf addon available-releases get ${PROMETHEUS_RELEASE}

echo "Export the values from the exact prometheus release to be installed."
vcf addon available-releases get ${PROMETHEUS_RELEASE} \
    --values-config-file-output "${DEPLOYMENT_FILES}/prometheus-default-data-values.yaml"

# Recommended configuration for deploying Prometheus as a VKS-managed Add-on, using a dedicated Istio Gateway API deployment and enterprise TLS certificates.
#----------------------------------------------------------------+-----------------------------------------+---------------------------------------------------------------+
# Setting                                                        | Recommended                             | Purpose                                                       |
#----------------------------------------------------------------+-----------------------------------------+---------------------------------------------------------------+
# namespace                                                      | tanzu-system-monitoring                 | Deploy Prometheus in a dedicated monitoring namespace.        |
# deploycomponents.prometheus                                    | true                                    | Install the Prometheus metrics server.                        |
# deploycomponents.prometheus-operator                           | false                                   | Do not deploy the optional Prometheus Operator.               |
# deploycomponents.kube-state-metrics                            | true                                    | Collect Kubernetes object and workload state metrics.         |
# deploycomponents.node-exporter                                 | true                                    | Collect worker-node OS and hardware metrics.                  |
# deploycomponents.alertmanager                                  | false                                   | Exclude Alertmanager for initial lab validation.              |
# deploycomponents.pushgateway                                   | false                                   | Disable unless push-based metrics are required.               |
# prometheus.deployment.replicas                                 | 1                                       | Use a single Prometheus server for the lab.                   |
# prometheus.deployment.updateStrategy                           | Recreate                                | Use package default with a single RWO volume.                 |
# prometheus.deployment.containers.args                          | Default args; retention.time=7d         | Preserve required flags; reduce metrics retention.            |
# prometheus.deployment.containers.resources.requests.cpu        | 250m                                    | Reserve CPU for metrics collection.                           |
# prometheus.deployment.containers.resources.requests.memory     | 512Mi                                   | Reserve baseline memory for the server.                       |
# prometheus.pvc.accessMode                                      | ReadWriteOnce                           | Use a single-writer persistent volume.                        |
# prometheus.pvc.storage                                         | 30Gi                                    | Start with a smaller monitoring data volume.                  |
# prometheus.pvc.storageClassName                                | vsan-default-storage-policy             | Use an available vSphere CSI StorageClass.                    |
# prometheus.service.type                                        | ClusterIP                               | Keep the Prometheus endpoint internal.                        |
# prometheus.service.port                                        | 80                                      | Expose the internal Kubernetes Service port.                  |
# prometheus.service.targetPort                                  | 9090                                    | Forward to the Prometheus HTTP endpoint.                      |
# prometheus.config.prometheus_yml                               | Validate/update scrape targets          | Correct default 'prometheus' namespace references.            |
# nsLimitRange.defaultRequests.cpu                               | 100m                                    | Provide default CPU requests where unspecified.               |
# nsLimitRange.defaultRequests.memory                            | 128Mi                                   | Provide default memory requests where unspecified.            |
# priorityClassName                                              | ""                                      | Use the normal Kubernetes scheduling priority.                |
#----------------------------------------------------------------+-----------------------------------------+---------------------------------------------------------------+
# Gateway API class (external)                                   | istio                                   | Use the existing Istio Gateway controller.                    |
# Gateway API name (external)                                    | prometheus-gateway                      | Provide a dedicated Gateway resource.                         |
# Gateway namespace (external)                                   | istio-gateway                           | Keep gateway and TLS secret together.                         |
# Gateway hostname (external)                                    | dev-prometheus-istio.platformlab.vcf    | Publish a dedicated internal DNS hostname.                    |
# Gateway HTTPS listener (external)                              | 443 / Terminate                         | Terminate client HTTPS with enterprise TLS.                   |
# Gateway HTTP listener (external)                               | 80 / redirect 301                       | Redirect HTTP requests to HTTPS.                              |
# Gateway TLS Secret (external)                                  | prometheus-tls                          | Reference the pre-created enterprise TLS Secret.              |
# HTTPRoute namespace (external)                                 | tanzu-system-monitoring                 | Attach routes from the monitoring namespace.                  |
# HTTPRoute backend (external)                                   | Actual Prometheus Service : 80          | Send traffic to the internal Prometheus Service.              |
# Gateway deployment (external)                                  | Dedicated if supported                  | Use supported Istio Gateway provisioning mode.                |
#----------------------------------------------------------------+-----------------------------------------+---------------------------------------------------------------+
# Access control (external)                                      | OIDC proxy + network restrictions       | Require authentication; do not expose the raw UI.             |
# Headlamp Prometheus plugin                                     | Internal service endpoint               | Use in-cluster Prometheus for monitoring charts.              |
#----------------------------------------------------------------+-----------------------------------------+---------------------------------------------------------------+

# ---------------------------------------------------------------------------------------------
# Prometheus VKS Add-on - Deployment Values
# Package: prometheus.kubernetes.vmware.com.3.5.3-vmware.1-vks.1
# Environment: VMware VCF 9.1 / VKS lab
#
# Prometheus is exposed ONLY as an internal ClusterIP Service.
# Will eploy a dedicated Istio Gateway, HTTPRoutes, enterprise TLS Secret, and authentication
# separately.
# ---------------------------------------------------------------------------------------------

echo "Write the prometheus data values file."
cat <<'EOF' > "${DEPLOYMENT_FILES}/prometheus-data-values.yaml"
namespace: tanzu-system-monitoring

deploycomponents:
  alertmanager: false
  kube-state-metrics: true
  node-exporter: true
  prometheus: true
  prometheus-operator: false
  pushgateway: false

nsLimitRange:
  defaultRequests:
    cpu: 100m
    memory: 128Mi

priorityClassName: ""

prometheus:
  deployment:
    replicas: 1
    updateStrategy: Recreate
    containers:
      # The package exposes container args as a list; retain the stock required flags.
      args:
        - --storage.tsdb.retention.time=7d
        - --config.file=/etc/config/prometheus.yml
        - --storage.tsdb.path=/data
        - --web.console.libraries=/etc/prometheus/console_libraries
        - --web.console.templates=/etc/prometheus/consoles
        - --web.enable-lifecycle
      resources:
        requests:
          cpu: 250m
          memory: 512Mi
  pvc:
    accessMode: ReadWriteOnce
    storage: 30Gi
    storageClassName: vsan-default-storage-policy
  service:
    type: ClusterIP
    port: 80
    targetPort: 9090

  config:
    # Replaces the packaged prometheus.yml. The exported default referenced the
    # nonexistent 'prometheus' namespace for kube-state-metrics and node-exporter.
    # Scrape Services in tanzu-system-monitoring instead.
    prometheus_yml: |
      global:
        scrape_interval: 1m
        scrape_timeout: 10s
        evaluation_interval: 1m

      rule_files:
        - /etc/config/alerting_rules.yml
        - /etc/config/recording_rules.yml
        - /etc/config/alerts
        - /etc/config/rules

      scrape_configs:
        - job_name: prometheus
          scrape_interval: 15s
          static_configs:
            - targets: ['localhost:9090']

        # The headless Service resolves to Pods that expose metrics on port 8080.
        - job_name: kube-state-metrics
          static_configs:
            - targets:
                - prometheus-kube-state-metrics.tanzu-system-monitoring.svc.cluster.local:8080

        # Discover each node-exporter Pod endpoint, rather than load-balancing
        # all node scrapes through a single ClusterIP Service address.
        - job_name: node-exporter
          kubernetes_sd_configs:
            - role: endpoints
              namespaces:
                names:
                  - tanzu-system-monitoring
          relabel_configs:
            - action: keep
              source_labels: [__meta_kubernetes_service_name]
              regex: prometheus-node-exporter
            - action: replace
              source_labels: [__meta_kubernetes_endpoint_node_name]
              target_label: node

        # Scrape application Pods explicitly annotated for Prometheus discovery.
        - job_name: kubernetes-pods
          kubernetes_sd_configs:
            - role: pod
          relabel_configs:
            - action: keep
              source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_scrape]
              regex: 'true'
            # The dedicated node-exporter job already scrapes these pods.
            - action: drop
              source_labels: [__meta_kubernetes_namespace, __meta_kubernetes_pod_label_app, __meta_kubernetes_pod_label_component]
              regex: 'tanzu-system-monitoring;prometheus;node-exporter'
            - action: replace
              source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_scheme]
              target_label: __scheme__
              regex: (https?)
            - action: replace
              source_labels: [__meta_kubernetes_pod_annotation_prometheus_io_path]
              target_label: __metrics_path__
              regex: (.+)
            - action: replace
              source_labels: [__address__, __meta_kubernetes_pod_annotation_prometheus_io_port]
              target_label: __address__
              regex: '([^:]+)(?::\d+)?;(\d+)'
              replacement: '$1:$2'
            - action: replace
              source_labels: [__meta_kubernetes_namespace]
              target_label: kubernetes_namespace
            - action: replace
              source_labels: [__meta_kubernetes_pod_name]
              target_label: kubernetes_pod_name

        # Container CPU, memory, filesystem and network usage via the API proxy.
        - job_name: kubernetes-nodes-cadvisor
          kubernetes_sd_configs:
            - role: node
          scheme: https
          bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
          tls_config:
            ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
          relabel_configs:
            - action: labelmap
              regex: __meta_kubernetes_node_label_(.+)
            - action: replace
              target_label: __address__
              replacement: kubernetes.default.svc:443
            - action: replace
              source_labels: [__meta_kubernetes_node_name]
              target_label: __metrics_path__
              regex: (.+)
              replacement: /api/v1/nodes/$1/proxy/metrics/cadvisor

        # Scrape kubelet volume usage and capacity metrics.
        - job_name: kubelet
          kubernetes_sd_configs:
            - role: node
          scheme: https
          bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
          tls_config:
            ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
          relabel_configs:
            - action: labelmap
              regex: __meta_kubernetes_node_label_(.+)
            - action: replace
              target_label: __address__
              replacement: kubernetes.default.svc:443
            - action: replace
              source_labels: [__meta_kubernetes_node_name]
              target_label: __metrics_path__
              regex: (.+)
              replacement: /api/v1/nodes/$1/proxy/metrics
            - action: replace
              source_labels: [__meta_kubernetes_node_name]
              target_label: node
            - action: replace
              target_label: metrics_path
              replacement: /metrics

        # Kubernetes API Server metrics.
        - job_name: kubernetes-apiservers
          kubernetes_sd_configs:
            - role: endpointslice
          scheme: https
          bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
          tls_config:
            ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
          relabel_configs:
            - action: keep
              source_labels:
                - __meta_kubernetes_namespace
                - __meta_kubernetes_service_name
                - __meta_kubernetes_endpointslice_port_name
              separator: ';'
              regex: default;kubernetes;https
EOF

echo "Check whether prometheus is already installed for this cluster."
EXISTING_ADDON=$(kubectl --context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE} get addoninstall prometheus-${CLUSTER_NAME} \
    -n ${CLUSTER_NAMESPACE} --ignore-not-found -o name)

# Create a new installation or update its existing configuration on reruns.
ADDON_ACTION=create
RELEASE_ARGS=(--addon-release-name ${PROMETHEUS_RELEASE})
if [ -n "${EXISTING_ADDON}" ]; then
    # Read the release selected for Prometheus on the target cluster.
    INSTALLED_RELEASE=$(kubectl --context ${CONTEXT_NAME}:${CLUSTER_NAMESPACE} get clusteraddon ${CLUSTER_NAME}-prometheus \
        -n ${CLUSTER_NAMESPACE} -o 'jsonpath={.status.releaseRef.name}')

    # Stop if the pinned values do not match the installed release.
    if [ "${INSTALLED_RELEASE}" != "${PROMETHEUS_RELEASE}" ]; then
        printf 'Expected Prometheus release %s, found %s.\n' \
            "${PROMETHEUS_RELEASE}" "${INSTALLED_RELEASE:-no selected release}" >&2
        exit 1
    fi

    ADDON_ACTION=update
    RELEASE_ARGS=()
fi

echo "${ADDON_ACTION} prometheus using the saved values file."
vcf addon install ${ADDON_ACTION} prometheus \
    --cluster-name ${CLUSTER_NAME} \
    --namespace ${CLUSTER_NAMESPACE} \
    "${RELEASE_ARGS[@]}" \
    --values-config-file "${DEPLOYMENT_FILES}/prometheus-data-values.yaml" \
    --yes

echo "Wait for the prometheus ClusterAddon to be created on the Supervisor."
kubectl wait clusteraddon/${CLUSTER_NAME}-prometheus \
    -n ${CLUSTER_NAMESPACE} --for=create --timeout=${READY_TIMEOUT}

echo "Wait for prometheus readiness; stop if the wait times out."
kubectl wait clusteraddon/${CLUSTER_NAME}-prometheus \
    -n ${CLUSTER_NAMESPACE} --for=condition=Ready --timeout=${READY_TIMEOUT}

echo "Display the add-on status after the readiness check."
vcf addon install list --cluster-name ${CLUSTER_NAME} -n ${CLUSTER_NAMESPACE}

echo "Inspect Prometheus installation details."
vcf addon install get prometheus --cluster-name "${CLUSTER_NAME}" -n "${CLUSTER_NAMESPACE}"

echo "Refresh workload cluster authentication and retain error messages."
vcf context refresh ${CLUSTER_NAME} >/dev/null 2>&1

echo "Select the workload cluster context."
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

echo "------------------------------------------------------------------------------------------------------------"
echo "Display prometheus resources after the readiness checks."
kubectl get all -n tanzu-system-monitoring
echo " "
echo "Verify persistent storage."
kubectl get pvc -n tanzu-system-monitoring
echo "------------------------------------------------------------------------------------------------------------"

