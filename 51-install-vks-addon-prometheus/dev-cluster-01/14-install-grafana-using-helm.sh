#!/bin/bash
#-------------+------------------------------------------------------------------------+
# Script Name | 14-install-grafana-using-helm.sh                                       |
# Updated     | 2026-11-19                                                             |
# Version     | 2.2                                                                    |
# VCF Version | 9.1.1                                                                  |
# Description | Install Grafana with Helm and provision ten Prometheus dashboards.     |
#-------------+------------------------------------------------------------------------+

#-------------+------------------------------------------------------------------------+
# Requirement | Details                                                                |
#-------------+------------------------------------------------------------------------+
# Runtime     | Bash on macOS or Linux.                                                |
# Tools       | VCF CLI, kubectl, Helm, curl, jq 1.6+ and base64.                      |
# Access      | Authenticated DEV workload context and cluster API access.             |
# Network     | Helm repository, Grafana dashboard downloads and container registries. |
# Storage     | Workload StorageClass vsan-default-storage-policy.                     |
# Backend     | Existing prometheus-server Service in tanzu-system-monitoring.         |
# Permissions | Manage the Grafana namespace, Helm release and dashboard ConfigMaps.   |
# Output      | Writes Helm values and downloaded and embedded dashboard JSON.         |
# Credentials | Prints the generated Grafana administrator password.                   |
# Home        | Sets VKS Best as the default landing dashboard.                        |
#-------------+------------------------------------------------------------------------+

# Stop if a command or pipeline fails.
set -eo pipefail

CLUSTER_NAME=dev-cluster-01
READY_TIMEOUT=10m

# Resolve the script directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DEPLOYMENT_FILES=${SCRIPT_DIR}/deployment-files

# Create the directory for deployment files.
mkdir -p "${DEPLOYMENT_FILES}"

# Write the embedded Grafana Helm values.
cat <<'GRAFANA_VALUES_EOF' > "${DEPLOYMENT_FILES}/grafana-data-values.yaml"
# Grafana for VMware VKS — Helm community chart, not a VKS Add-on.
# Verify the Prometheus Service name and the StorageClass before deploying.
# Deploy to the `grafana` namespace with release name `grafana`.

replicas: 1

# Release the single-writer volume before starting the replacement Pod.
deploymentStrategy:
  type: Recreate

service:
  type: ClusterIP
  port: 80
  targetPort: 3000

persistence:
  type: pvc
  enabled: true
  storageClassName: vsan-default-storage-policy
  accessModes:
    - ReadWriteOnce
  size: 10Gi

resources:
  requests:
    cpu: 100m
    memory: 256Mi
  limits:
    cpu: 500m
    memory: 512Mi

# The chart creates an administrator Secret automatically.
# Retrieve the password using `helm get notes grafana -n grafana`.
grafana.ini:
  dashboards:
    default_home_dashboard_path: /tmp/dashboards/vks-best.json
  users:
    allow_sign_up: false
  auth.anonymous:
    enabled: false

# Grafana queries the existing VKS-managed Prometheus server internally.
# Verify Service name: kubectl get svc -n tanzu-system-monitoring
datasources:
  datasources.yaml:
    apiVersion: 1
    datasources:
      - name: VKS Prometheus
        uid: vks-prometheus
        type: prometheus
        access: proxy
        url: http://prometheus-server.tanzu-system-monitoring.svc.cluster.local:80
        isDefault: true
        jsonData:
          timeInterval: 1m
        editable: true

# Import dashboards automatically from labeled ConfigMaps in grafana.
sidecar:
  dashboards:
    enabled: true
    label: grafana_dashboard
    labelValue: "1"
    searchNamespace: grafana
GRAFANA_VALUES_EOF

# Write the embedded VKS overview dashboard.
cat <<'VKS_DASHBOARD_EOF' > "${DEPLOYMENT_FILES}/vks-overview-dashboard.json"
{
  "id": null,
  "uid": "vks-overview",
  "title": "VKS Cluster Overview",
  "tags": [
    "vmware",
    "vks",
    "kubernetes",
    "prometheus"
  ],
  "timezone": "browser",
  "schemaVersion": 39,
  "version": 1,
  "editable": true,
  "description": "VKS workload-cluster metrics sourced from the existing VKS-managed Prometheus installation. Some panels require node-exporter, kube-state-metrics, kubelet, or cAdvisor scrape targets.",
  "refresh": "30s",
  "time": {
    "from": "now-1h",
    "to": "now"
  },
  "annotations": {
    "list": []
  },
  "templating": {
    "list": []
  },
  "panels": [
    {
      "id": 1,
      "title": "Scrape targets UP",
      "type": "stat",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 4,
        "w": 6,
        "x": 0,
        "y": 0
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "count(up == 1) or vector(0)",
          "legendFormat": "{{instance}}",
          "editorMode": "code",
          "instant": true,
          "range": false
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "short"
        },
        "overrides": []
      },
      "options": {
        "reduceOptions": {
          "values": false,
          "calcs": [
            "lastNotNull"
          ],
          "fields": ""
        },
        "orientation": "auto",
        "textMode": "value",
        "colorMode": "value",
        "graphMode": "none",
        "justifyMode": "auto"
      }
    },
    {
      "id": 2,
      "title": "Scrape targets DOWN",
      "type": "stat",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 4,
        "w": 6,
        "x": 6,
        "y": 0
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "count(up == 0) or vector(0)",
          "legendFormat": "{{instance}}",
          "editorMode": "code",
          "instant": true,
          "range": false
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "short"
        },
        "overrides": []
      },
      "options": {
        "reduceOptions": {
          "values": false,
          "calcs": [
            "lastNotNull"
          ],
          "fields": ""
        },
        "orientation": "auto",
        "textMode": "value",
        "colorMode": "value",
        "graphMode": "none",
        "justifyMode": "auto"
      }
    },
    {
      "id": 3,
      "title": "Ready VKS nodes",
      "type": "stat",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 4,
        "w": 6,
        "x": 12,
        "y": 0
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "sum(kube_node_status_condition{condition=\"Ready\",status=\"true\"})",
          "legendFormat": "{{instance}}",
          "editorMode": "code",
          "instant": true,
          "range": false
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "short"
        },
        "overrides": []
      },
      "options": {
        "reduceOptions": {
          "values": false,
          "calcs": [
            "lastNotNull"
          ],
          "fields": ""
        },
        "orientation": "auto",
        "textMode": "value",
        "colorMode": "value",
        "graphMode": "none",
        "justifyMode": "auto"
      }
    },
    {
      "id": 4,
      "title": "Running pods",
      "type": "stat",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 4,
        "w": 6,
        "x": 18,
        "y": 0
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "sum(kube_pod_status_phase{phase=\"Running\"})",
          "legendFormat": "{{instance}}",
          "editorMode": "code",
          "instant": true,
          "range": false
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "short"
        },
        "overrides": []
      },
      "options": {
        "reduceOptions": {
          "values": false,
          "calcs": [
            "lastNotNull"
          ],
          "fields": ""
        },
        "orientation": "auto",
        "textMode": "value",
        "colorMode": "value",
        "graphMode": "none",
        "justifyMode": "auto"
      }
    },
    {
      "id": 5,
      "title": "Node CPU usage (%)",
      "type": "timeseries",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 8,
        "w": 12,
        "x": 0,
        "y": 4
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "100 * (1 - avg by (instance) (rate(node_cpu_seconds_total{mode=\"idle\"}[5m])))",
          "legendFormat": "{{instance}}",
          "editorMode": "code",
          "instant": false,
          "range": true
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "percent"
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "none"
        },
        "legend": {
          "displayMode": "list",
          "placement": "bottom",
          "showLegend": true
        }
      }
    },
    {
      "id": 6,
      "title": "Node memory usage (%)",
      "type": "timeseries",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 8,
        "w": 12,
        "x": 12,
        "y": 4
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)",
          "legendFormat": "{{instance}}",
          "editorMode": "code",
          "instant": false,
          "range": true
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "percent"
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "none"
        },
        "legend": {
          "displayMode": "list",
          "placement": "bottom",
          "showLegend": true
        }
      }
    },
    {
      "id": 7,
      "title": "Pod CPU usage (cores)",
      "type": "timeseries",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 8,
        "w": 12,
        "x": 0,
        "y": 12
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "sum by (namespace,pod) (rate(container_cpu_usage_seconds_total{container!=\"\",container!=\"POD\",image!=\"\"}[5m]))",
          "legendFormat": "{{namespace}}/{{pod}}",
          "editorMode": "code",
          "instant": false,
          "range": true
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "short"
        },
        "overrides": []
      },
      "description": "Requires cAdvisor scraping",
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "none"
        },
        "legend": {
          "displayMode": "list",
          "placement": "bottom",
          "showLegend": true
        }
      }
    },
    {
      "id": 8,
      "title": "Pod memory working set (MiB)",
      "type": "timeseries",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 8,
        "w": 12,
        "x": 12,
        "y": 12
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "sum by (namespace,pod) (container_memory_working_set_bytes{container!=\"\",container!=\"POD\",image!=\"\"}) / 1024 / 1024",
          "legendFormat": "{{namespace}}/{{pod}}",
          "editorMode": "code",
          "instant": false,
          "range": true
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "mbytes"
        },
        "overrides": []
      },
      "description": "Values are in MiB; requires cAdvisor",
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "none"
        },
        "legend": {
          "displayMode": "list",
          "placement": "bottom",
          "showLegend": true
        }
      }
    },
    {
      "id": 9,
      "title": "Pod restarts (last hour)",
      "type": "timeseries",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 8,
        "w": 12,
        "x": 0,
        "y": 20
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "sum by (namespace,pod) (increase(kube_pod_container_status_restarts_total[1h]))",
          "legendFormat": "{{namespace}}/{{pod}}",
          "editorMode": "code",
          "instant": false,
          "range": true
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "short"
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "none"
        },
        "legend": {
          "displayMode": "list",
          "placement": "bottom",
          "showLegend": true
        }
      }
    },
    {
      "id": 10,
      "title": "Pods by phase",
      "type": "timeseries",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 8,
        "w": 12,
        "x": 12,
        "y": 20
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "sum by (phase) (kube_pod_status_phase)",
          "legendFormat": "{{phase}}",
          "editorMode": "code",
          "instant": false,
          "range": true
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "short"
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "none"
        },
        "legend": {
          "displayMode": "list",
          "placement": "bottom",
          "showLegend": true
        }
      }
    },
    {
      "id": 11,
      "title": "PVC usage (bytes)",
      "type": "timeseries",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 8,
        "w": 12,
        "x": 0,
        "y": 28
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "sum by (namespace,persistentvolumeclaim) (kubelet_volume_stats_used_bytes)",
          "legendFormat": "{{namespace}}/{{persistentvolumeclaim}}",
          "editorMode": "code",
          "instant": false,
          "range": true
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "bytes"
        },
        "overrides": []
      },
      "description": "Requires kubelet volume metrics; no data if not scraped",
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "none"
        },
        "legend": {
          "displayMode": "list",
          "placement": "bottom",
          "showLegend": true
        }
      }
    },
    {
      "id": 12,
      "title": "Antrea metrics target UP",
      "type": "timeseries",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "gridPos": {
        "h": 8,
        "w": 12,
        "x": 12,
        "y": 28
      },
      "targets": [
        {
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "refId": "A",
          "expr": "up{instance=~\".*:10350\"}",
          "legendFormat": "{{job}}/{{instance}}",
          "editorMode": "code",
          "instant": false,
          "range": true
        }
      ],
      "fieldConfig": {
        "defaults": {
          "color": {
            "mode": "palette-classic"
          },
          "unit": "short"
        },
        "overrides": []
      },
      "description": "Use to investigate the VKS Antrea TLS scrape failure; 0 indicates DOWN",
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "none"
        },
        "legend": {
          "displayMode": "list",
          "placement": "bottom",
          "showLegend": true
        }
      }
    }
  ]
}
VKS_DASHBOARD_EOF

# Write the embedded VKS Best operations dashboard.
cat <<'VKS_BEST_EOF' > "${DEPLOYMENT_FILES}/vks-best.json"
{
  "id": null,
  "uid": "vks-best",
  "title": "VKS Best",
  "description": "VKS operations: live cluster health, compute, workloads, storage, network and platform availability.",
  "tags": [
    "vks",
    "vmware",
    "operations"
  ],
  "timezone": "browser",
  "schemaVersion": 39,
  "version": 2,
  "editable": true,
  "refresh": "30s",
  "time": {
    "from": "now-3h",
    "to": "now"
  },
  "graphTooltip": 1,
  "annotations": {
    "list": []
  },
  "templating": {
    "list": [
      {
        "name": "namespace",
        "label": "Namespace",
        "type": "query",
        "datasource": {
          "type": "prometheus",
          "uid": "vks-prometheus"
        },
        "query": {
          "query": "label_values(kube_namespace_status_phase, namespace)",
          "refId": "StandardVariableQuery"
        },
        "definition": "label_values(kube_namespace_status_phase, namespace)",
        "refresh": 1,
        "sort": 1,
        "multi": true,
        "includeAll": true,
        "allValue": ".*",
        "current": {
          "text": "All",
          "value": "$__all"
        },
        "options": []
      },
      {
        "name": "node",
        "label": "Node",
        "type": "query",
        "datasource": {
          "type": "prometheus",
          "uid": "vks-prometheus"
        },
        "query": {
          "query": "label_values(kube_node_info, node)",
          "refId": "StandardVariableQuery"
        },
        "definition": "label_values(kube_node_info, node)",
        "refresh": 1,
        "sort": 1,
        "multi": true,
        "includeAll": true,
        "allValue": ".*",
        "current": {
          "text": "All",
          "value": "$__all"
        },
        "options": []
      }
    ]
  },
  "links": [
    {
      "title": "Nodes detail \u2197",
      "type": "link",
      "url": "/d/k8s_views_nodes",
      "targetBlank": false,
      "includeVars": false,
      "keepTime": true
    }
  ],
  "panels": [
    {
      "id": 1,
      "title": "",
      "type": "text",
      "gridPos": {
        "x": 0,
        "y": 0,
        "w": 24,
        "h": 3
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {
        "mode": "markdown",
        "content": "# VKS BEST  /  Cluster Operations\n**DEV CLUSTER 01** \u00b7 VMware Kubernetes Service\n\nLive health, compute demand, workload behavior and storage capacity. **Node** filters infrastructure and PVCs; **Namespace** filters workloads and PVCs. Pod inventory and deployment counts follow namespace selection."
      }
    },
    {
      "id": 2,
      "title": "Ready nodes",
      "type": "stat",
      "gridPos": {
        "x": 0,
        "y": 3,
        "w": 4,
        "h": 4
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "thresholds"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "cyan",
                "value": null
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "colorMode": "value",
        "graphMode": "none",
        "textMode": "value_and_name",
        "orientation": "auto",
        "justifyMode": "center"
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum(kube_node_status_condition{condition=\"Ready\",status=\"true\",node=~\"$node\"})",
          "legendFormat": "",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 3,
      "title": "Nodes not ready",
      "type": "stat",
      "gridPos": {
        "x": 4,
        "y": 3,
        "w": 4,
        "h": 4
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "thresholds"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 1
              },
              {
                "color": "red",
                "value": 5
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "colorMode": "value",
        "graphMode": "none",
        "textMode": "value_and_name",
        "orientation": "auto",
        "justifyMode": "center"
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum(kube_node_status_condition{condition=\"Ready\",status=\"true\",node=~\"$node\"} == bool 0)",
          "legendFormat": "",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 4,
      "title": "Running pods",
      "type": "stat",
      "gridPos": {
        "x": 8,
        "y": 3,
        "w": 4,
        "h": 4
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "thresholds"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "cyan",
                "value": null
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "colorMode": "value",
        "graphMode": "none",
        "textMode": "value_and_name",
        "orientation": "auto",
        "justifyMode": "center"
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum(kube_pod_status_phase{phase=\"Running\",namespace=~\"$namespace\"})",
          "legendFormat": "",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 5,
      "title": "Pending pods",
      "type": "stat",
      "gridPos": {
        "x": 12,
        "y": 3,
        "w": 4,
        "h": 4
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "thresholds"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 1
              },
              {
                "color": "red",
                "value": 5
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "colorMode": "value",
        "graphMode": "none",
        "textMode": "value_and_name",
        "orientation": "auto",
        "justifyMode": "center"
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum(kube_pod_status_phase{phase=\"Pending\",namespace=~\"$namespace\"})",
          "legendFormat": "",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 6,
      "title": "Restarts / 1 hour",
      "type": "stat",
      "gridPos": {
        "x": 16,
        "y": 3,
        "w": 4,
        "h": 4
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "thresholds"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 1
              },
              {
                "color": "red",
                "value": 5
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "colorMode": "value",
        "graphMode": "none",
        "textMode": "value_and_name",
        "orientation": "auto",
        "justifyMode": "center"
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum(increase(kube_pod_container_status_restarts_total{namespace=~\"$namespace\"}[1h]))",
          "legendFormat": "",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 7,
      "title": "Bound PVCs",
      "type": "stat",
      "gridPos": {
        "x": 20,
        "y": 3,
        "w": 4,
        "h": 4
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "thresholds"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "cyan",
                "value": null
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "colorMode": "value",
        "graphMode": "none",
        "textMode": "value_and_name",
        "orientation": "auto",
        "justifyMode": "center"
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum(kube_persistentvolumeclaim_status_phase{phase=\"Bound\",namespace=~\"$namespace\"})",
          "legendFormat": "",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 8,
      "title": "01  /  COMPUTE \u2022 pressure and headroom",
      "type": "row",
      "gridPos": {
        "x": 0,
        "y": 7,
        "w": 24,
        "h": 1
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {},
      "collapsed": false,
      "panels": []
    },
    {
      "id": 9,
      "title": "CPU utilization",
      "type": "timeseries",
      "gridPos": {
        "x": 0,
        "y": 8,
        "w": 12,
        "h": 8
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "percent",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0,
          "max": 100
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "100 * (1 - avg by (node) (rate(node_cpu_seconds_total{job=\"node-exporter\",node=~\"$node\",mode=\"idle\"}[$__rate_interval])))",
          "legendFormat": "{{node}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 10,
      "title": "Memory utilization",
      "type": "timeseries",
      "gridPos": {
        "x": 12,
        "y": 8,
        "w": 12,
        "h": 8
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "percent",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0,
          "max": 100
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "100 * (1 - node_memory_MemAvailable_bytes{job=\"node-exporter\",node=~\"$node\"} / node_memory_MemTotal_bytes{job=\"node-exporter\",node=~\"$node\"})",
          "legendFormat": "{{node}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 11,
      "title": "CPU \u2022 current",
      "type": "bargauge",
      "gridPos": {
        "x": 0,
        "y": 16,
        "w": 12,
        "h": 6
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "percent",
          "color": {
            "mode": "thresholds"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "min": 0,
          "max": 100
        },
        "overrides": []
      },
      "options": {
        "displayMode": "gradient",
        "orientation": "horizontal",
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "showUnfilled": true
      },
      "targets": [
        {
          "refId": "A",
          "expr": "100 * (1 - avg by (node) (rate(node_cpu_seconds_total{job=\"node-exporter\",node=~\"$node\",mode=\"idle\"}[$__rate_interval])))",
          "legendFormat": "{{node}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 12,
      "title": "Memory \u2022 current",
      "type": "bargauge",
      "gridPos": {
        "x": 12,
        "y": 16,
        "w": 12,
        "h": 6
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "percent",
          "color": {
            "mode": "thresholds"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "min": 0,
          "max": 100
        },
        "overrides": []
      },
      "options": {
        "displayMode": "gradient",
        "orientation": "horizontal",
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "showUnfilled": true
      },
      "targets": [
        {
          "refId": "A",
          "expr": "100 * (1 - node_memory_MemAvailable_bytes{job=\"node-exporter\",node=~\"$node\"} / node_memory_MemTotal_bytes{job=\"node-exporter\",node=~\"$node\"})",
          "legendFormat": "{{node}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 13,
      "title": "02  /  WORKLOADS \u2022 demand and stability",
      "type": "row",
      "gridPos": {
        "x": 0,
        "y": 22,
        "w": 24,
        "h": 1
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {},
      "collapsed": false,
      "panels": []
    },
    {
      "id": 14,
      "title": "CPU demand by namespace",
      "type": "timeseries",
      "gridPos": {
        "x": 0,
        "y": 23,
        "w": 12,
        "h": 8
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "cores",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          }
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(namespace)(rate(container_cpu_usage_seconds_total{namespace=~\"$namespace\",kubernetes_io_hostname=~\"$node\",container!=\"\",container!=\"POD\",image!=\"\"}[$__rate_interval]))",
          "legendFormat": "{{namespace}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 15,
      "title": "Memory working set by namespace",
      "type": "timeseries",
      "gridPos": {
        "x": 12,
        "y": 23,
        "w": 12,
        "h": 8
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "bytes",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          }
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(namespace)(container_memory_working_set_bytes{namespace=~\"$namespace\",kubernetes_io_hostname=~\"$node\",container!=\"\",container!=\"POD\",image!=\"\"})",
          "legendFormat": "{{namespace}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 16,
      "title": "Top 10 pods \u2022 CPU",
      "type": "bargauge",
      "gridPos": {
        "x": 0,
        "y": 31,
        "w": 12,
        "h": 8
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "cores",
          "color": {
            "mode": "thresholds"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {
        "displayMode": "gradient",
        "orientation": "horizontal",
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "showUnfilled": true
      },
      "targets": [
        {
          "refId": "A",
          "expr": "topk(10,sum by(namespace,pod)(rate(container_cpu_usage_seconds_total{namespace=~\"$namespace\",kubernetes_io_hostname=~\"$node\",container!=\"\",container!=\"POD\",image!=\"\"}[$__rate_interval])))",
          "legendFormat": "{{namespace}} / {{pod}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 17,
      "title": "Top 10 pods \u2022 memory",
      "type": "bargauge",
      "gridPos": {
        "x": 12,
        "y": 31,
        "w": 12,
        "h": 8
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "bytes",
          "color": {
            "mode": "thresholds"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {
        "displayMode": "gradient",
        "orientation": "horizontal",
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "showUnfilled": true
      },
      "targets": [
        {
          "refId": "A",
          "expr": "topk(10,sum by(namespace,pod)(container_memory_working_set_bytes{namespace=~\"$namespace\",kubernetes_io_hostname=~\"$node\",container!=\"\",container!=\"POD\",image!=\"\"}))",
          "legendFormat": "{{namespace}} / {{pod}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 18,
      "title": "Container restarts \u2022 rolling hour",
      "type": "timeseries",
      "gridPos": {
        "x": 0,
        "y": 39,
        "w": 12,
        "h": 8
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          }
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(namespace)(increase(kube_pod_container_status_restarts_total{namespace=~\"$namespace\"}[1h]))",
          "legendFormat": "{{namespace}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 19,
      "title": "Pod lifecycle",
      "type": "timeseries",
      "gridPos": {
        "x": 12,
        "y": 39,
        "w": 12,
        "h": 8
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          }
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(phase)(kube_pod_status_phase{namespace=~\"$namespace\"})",
          "legendFormat": "{{phase}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 20,
      "title": "03  /  STORAGE \u2022 every mounted claim",
      "type": "row",
      "gridPos": {
        "x": 0,
        "y": 47,
        "w": 24,
        "h": 1
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {},
      "collapsed": false,
      "panels": []
    },
    {
      "id": 21,
      "title": "PVC capacity used",
      "type": "bargauge",
      "gridPos": {
        "x": 0,
        "y": 48,
        "w": 12,
        "h": 7
      },
      "description": "Mounted filesystem PVCs matching the namespace and node filters. Select All nodes to view every mounted claim. Unmounted claims have no kubelet usage sample.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "percent",
          "color": {
            "mode": "thresholds"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "min": 0,
          "max": 100
        },
        "overrides": []
      },
      "options": {
        "displayMode": "gradient",
        "orientation": "horizontal",
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "showUnfilled": true
      },
      "targets": [
        {
          "refId": "A",
          "expr": "100 * max by(namespace,persistentvolumeclaim)(kubelet_volume_stats_used_bytes{namespace=~\"$namespace\",node=~\"$node\",job=\"kubelet\"}) / max by(namespace,persistentvolumeclaim)(kubelet_volume_stats_capacity_bytes{namespace=~\"$namespace\",node=~\"$node\",job=\"kubelet\"})",
          "legendFormat": "{{namespace}} / {{persistentvolumeclaim}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 22,
      "title": "PVC available space",
      "type": "bargauge",
      "gridPos": {
        "x": 12,
        "y": 48,
        "w": 12,
        "h": 7
      },
      "description": "Mounted filesystem PVCs matching the namespace and node filters. Select All nodes to view every mounted claim. Unmounted claims have no kubelet usage sample.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "bytes",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {
        "displayMode": "gradient",
        "orientation": "horizontal",
        "reduceOptions": {
          "calcs": [
            "lastNotNull"
          ],
          "values": false
        },
        "showUnfilled": true
      },
      "targets": [
        {
          "refId": "A",
          "expr": "max by(namespace,persistentvolumeclaim)(kubelet_volume_stats_capacity_bytes{namespace=~\"$namespace\",node=~\"$node\",job=\"kubelet\"}) - max by(namespace,persistentvolumeclaim)(kubelet_volume_stats_used_bytes{namespace=~\"$namespace\",node=~\"$node\",job=\"kubelet\"})",
          "legendFormat": "{{namespace}} / {{persistentvolumeclaim}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": false,
          "instant": true,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 23,
      "title": "PVC usage over time",
      "type": "timeseries",
      "gridPos": {
        "x": 0,
        "y": 55,
        "w": 12,
        "h": 7
      },
      "description": "Mounted filesystem PVCs matching the namespace and node filters. Select All nodes to view every mounted claim. Unmounted claims have no kubelet usage sample.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "bytes",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          }
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "max by(namespace,persistentvolumeclaim)(kubelet_volume_stats_used_bytes{namespace=~\"$namespace\",node=~\"$node\",job=\"kubelet\"})",
          "legendFormat": "{{namespace}} / {{persistentvolumeclaim}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 24,
      "title": "PVC inode utilization",
      "type": "timeseries",
      "gridPos": {
        "x": 12,
        "y": 55,
        "w": 12,
        "h": 7
      },
      "description": "Mounted filesystem PVCs matching the namespace and node filters. Select All nodes to view every mounted claim. Unmounted claims have no kubelet usage sample.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "percent",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0,
          "max": 100
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "100 * max by(namespace,persistentvolumeclaim)(kubelet_volume_stats_inodes_used{namespace=~\"$namespace\",node=~\"$node\",job=\"kubelet\"}) / max by(namespace,persistentvolumeclaim)(kubelet_volume_stats_inodes{namespace=~\"$namespace\",node=~\"$node\",job=\"kubelet\"})",
          "legendFormat": "{{namespace}} / {{persistentvolumeclaim}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 25,
      "title": "04  /  NETWORK & PLATFORM \u2022 traffic and availability",
      "type": "row",
      "gridPos": {
        "x": 0,
        "y": 62,
        "w": 24,
        "h": 1
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          }
        },
        "overrides": []
      },
      "options": {},
      "collapsed": false,
      "panels": []
    },
    {
      "id": 26,
      "title": "Network receive",
      "type": "timeseries",
      "gridPos": {
        "x": 0,
        "y": 63,
        "w": 12,
        "h": 8
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "Bps",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          }
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(node)(rate(node_network_receive_bytes_total{job=\"node-exporter\",node=~\"$node\",device!=\"lo\"}[$__rate_interval]))",
          "legendFormat": "{{node}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 27,
      "title": "Network transmit",
      "type": "timeseries",
      "gridPos": {
        "x": 12,
        "y": 63,
        "w": 12,
        "h": 8
      },
      "description": "",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "Bps",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          }
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(node)(rate(node_network_transmit_bytes_total{job=\"node-exporter\",node=~\"$node\",device!=\"lo\"}[$__rate_interval]))",
          "legendFormat": "{{node}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 28,
      "title": "Deployment replicas \u2022 desired vs available",
      "type": "timeseries",
      "gridPos": {
        "x": 0,
        "y": 71,
        "w": 12,
        "h": 8
      },
      "description": "Deployment replica totals for the selected namespaces.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "short",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          }
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum(kube_deployment_spec_replicas{namespace=~\"$namespace\"})",
          "legendFormat": "Desired",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        },
        {
          "refId": "B",
          "expr": "sum(kube_deployment_status_replicas_available{namespace=~\"$namespace\"})",
          "legendFormat": "Available",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 29,
      "title": "Prometheus scrape availability",
      "type": "timeseries",
      "gridPos": {
        "x": 12,
        "y": 71,
        "w": 12,
        "h": 8
      },
      "description": "Percentage of healthy scrape targets per job across the entire cluster. Independent of the namespace and node filters.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "percent",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0,
          "max": 100
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "100 * avg by(job)(up)",
          "legendFormat": "{{job}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 30,
      "title": "05  /  NAMESPACE PERFORMANCE \u2022 usage, demand and disk I/O",
      "type": "row",
      "gridPos": {
        "x": 0,
        "y": 79,
        "w": 24,
        "h": 1
      },
      "collapsed": false,
      "panels": []
    },
    {
      "id": 31,
      "title": "Namespace CPU \u2022 usage and requests",
      "type": "timeseries",
      "gridPos": {
        "x": 0,
        "y": 80,
        "w": 12,
        "h": 8
      },
      "description": "CPU consumed versus configured container requests, grouped by namespace on the selected nodes.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "cores",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(namespace)(rate(container_cpu_usage_seconds_total{job=\"kubernetes-nodes-cadvisor\",namespace=~\"$namespace\",namespace!=\"\",kubernetes_io_hostname=~\"$node\",container!=\"\",container!=\"POD\",image!=\"\"}[$__rate_interval]))",
          "legendFormat": "{{namespace}} \u2022 used",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        },
        {
          "refId": "B",
          "expr": "sum by(namespace)(kube_pod_container_resource_requests{namespace=~\"$namespace\",namespace!=\"\",node=~\"$node\",resource=\"cpu\"})",
          "legendFormat": "{{namespace}} \u2022 requested",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 32,
      "title": "Namespace memory \u2022 usage and requests",
      "type": "timeseries",
      "gridPos": {
        "x": 12,
        "y": 80,
        "w": 12,
        "h": 8
      },
      "description": "Memory working set versus configured container requests, grouped by namespace on the selected nodes.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "bytes",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(namespace)(container_memory_working_set_bytes{job=\"kubernetes-nodes-cadvisor\",namespace=~\"$namespace\",namespace!=\"\",kubernetes_io_hostname=~\"$node\",container!=\"\",container!=\"POD\",image!=\"\"})",
          "legendFormat": "{{namespace}} \u2022 working set",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        },
        {
          "refId": "B",
          "expr": "sum by(namespace)(kube_pod_container_resource_requests{namespace=~\"$namespace\",namespace!=\"\",node=~\"$node\",resource=\"memory\"})",
          "legendFormat": "{{namespace}} \u2022 requested",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 33,
      "title": "Namespace CPU \u2022 throttled periods",
      "type": "timeseries",
      "gridPos": {
        "x": 0,
        "y": 88,
        "w": 12,
        "h": 8
      },
      "description": "Percentage of reported CFS periods that were throttled. Includes containers with CFS quota metrics; absent series mean the metrics are not exposed.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "percent",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "100 * sum by(namespace)(rate(container_cpu_cfs_throttled_periods_total{job=\"kubernetes-nodes-cadvisor\",namespace=~\"$namespace\",namespace!=\"\",kubernetes_io_hostname=~\"$node\",container!=\"\",container!=\"POD\",image!=\"\"}[$__rate_interval])) / (sum by(namespace)(rate(container_cpu_cfs_periods_total{job=\"kubernetes-nodes-cadvisor\",namespace=~\"$namespace\",namespace!=\"\",kubernetes_io_hostname=~\"$node\",container!=\"\",container!=\"POD\",image!=\"\"}[$__rate_interval])) > 0)",
          "legendFormat": "{{namespace}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 34,
      "title": "Namespace memory \u2022 resident set",
      "type": "timeseries",
      "gridPos": {
        "x": 12,
        "y": 88,
        "w": 12,
        "h": 8
      },
      "description": "Resident anonymous memory reported by cAdvisor for workload containers.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "bytes",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(namespace)(container_memory_rss{job=\"kubernetes-nodes-cadvisor\",namespace=~\"$namespace\",namespace!=\"\",kubernetes_io_hostname=~\"$node\",container!=\"\",container!=\"POD\",image!=\"\"})",
          "legendFormat": "{{namespace}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 35,
      "title": "Namespace PVC storage \u2022 used and capacity",
      "type": "timeseries",
      "gridPos": {
        "x": 0,
        "y": 96,
        "w": 12,
        "h": 8
      },
      "description": "Aggregated mounted PVC filesystem usage and capacity. Namespaces without mounted PVCs do not have usage metrics.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "bytes",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(namespace)(max by(namespace,persistentvolumeclaim)(kubelet_volume_stats_used_bytes{job=\"kubelet\",namespace=~\"$namespace\",namespace!=\"\",node=~\"$node\"}))",
          "legendFormat": "{{namespace}} \u2022 used",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        },
        {
          "refId": "B",
          "expr": "sum by(namespace)(max by(namespace,persistentvolumeclaim)(kubelet_volume_stats_capacity_bytes{job=\"kubelet\",namespace=~\"$namespace\",namespace!=\"\",node=~\"$node\"}))",
          "legendFormat": "{{namespace}} \u2022 capacity",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 36,
      "title": "Namespace PVC storage \u2022 utilization",
      "type": "timeseries",
      "gridPos": {
        "x": 12,
        "y": 96,
        "w": 12,
        "h": 8
      },
      "description": "Capacity-weighted utilization of mounted PVCs for each namespace.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "percent",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "100 * sum by(namespace)(max by(namespace,persistentvolumeclaim)(kubelet_volume_stats_used_bytes{job=\"kubelet\",namespace=~\"$namespace\",namespace!=\"\",node=~\"$node\"})) / sum by(namespace)(max by(namespace,persistentvolumeclaim)(kubelet_volume_stats_capacity_bytes{job=\"kubelet\",namespace=~\"$namespace\",namespace!=\"\",node=~\"$node\"}))",
          "legendFormat": "{{namespace}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 37,
      "title": "Namespace disk I/O \u2022 read throughput",
      "type": "timeseries",
      "gridPos": {
        "x": 0,
        "y": 104,
        "w": 12,
        "h": 8
      },
      "description": "Pod-cgroup block I/O grouped by namespace. Includes workload disk I/O; this metric does not identify individual PVCs or vSAN backend latency.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "Bps",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(namespace)(rate(container_fs_reads_bytes_total{job=\"kubernetes-nodes-cadvisor\",namespace=~\"$namespace\",namespace!=\"\",kubernetes_io_hostname=~\"$node\",pod!=\"\",container=\"\",image=\"\"}[$__rate_interval]))",
          "legendFormat": "{{namespace}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 38,
      "title": "Namespace disk I/O \u2022 write throughput",
      "type": "timeseries",
      "gridPos": {
        "x": 12,
        "y": 104,
        "w": 12,
        "h": 8
      },
      "description": "Pod-cgroup block I/O grouped by namespace. Includes workload disk I/O; this metric does not identify individual PVCs or vSAN backend latency.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "Bps",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(namespace)(rate(container_fs_writes_bytes_total{job=\"kubernetes-nodes-cadvisor\",namespace=~\"$namespace\",namespace!=\"\",kubernetes_io_hostname=~\"$node\",pod!=\"\",container=\"\",image=\"\"}[$__rate_interval]))",
          "legendFormat": "{{namespace}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 39,
      "title": "Namespace disk I/O \u2022 operations",
      "type": "timeseries",
      "gridPos": {
        "x": 0,
        "y": 112,
        "w": 12,
        "h": 8
      },
      "description": "Read and write operations per second from pod cgroups, grouped by namespace. Zero means no observed block I/O during the window.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "iops",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(namespace)(rate(container_fs_reads_total{job=\"kubernetes-nodes-cadvisor\",namespace=~\"$namespace\",namespace!=\"\",kubernetes_io_hostname=~\"$node\",pod!=\"\",container=\"\",image=\"\"}[$__rate_interval]))",
          "legendFormat": "{{namespace}} \u2022 reads",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        },
        {
          "refId": "B",
          "expr": "sum by(namespace)(rate(container_fs_writes_total{job=\"kubernetes-nodes-cadvisor\",namespace=~\"$namespace\",namespace!=\"\",kubernetes_io_hostname=~\"$node\",pod!=\"\",container=\"\",image=\"\"}[$__rate_interval]))",
          "legendFormat": "{{namespace}} \u2022 writes",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    },
    {
      "id": 40,
      "title": "Namespace memory \u2022 cache",
      "type": "timeseries",
      "gridPos": {
        "x": 12,
        "y": 112,
        "w": 12,
        "h": 8
      },
      "description": "Container page-cache memory reported by cAdvisor, grouped by namespace.",
      "datasource": {
        "type": "prometheus",
        "uid": "vks-prometheus"
      },
      "fieldConfig": {
        "defaults": {
          "unit": "bytes",
          "color": {
            "mode": "palette-classic"
          },
          "decimals": 1,
          "thresholds": {
            "mode": "absolute",
            "steps": [
              {
                "color": "green",
                "value": null
              },
              {
                "color": "orange",
                "value": 75
              },
              {
                "color": "red",
                "value": 90
              }
            ]
          },
          "custom": {
            "drawStyle": "line",
            "lineInterpolation": "smooth",
            "lineWidth": 2,
            "fillOpacity": 12,
            "gradientMode": "opacity",
            "showPoints": "never",
            "spanNulls": false,
            "axisBorderShow": false,
            "axisColorMode": "text",
            "scaleDistribution": {
              "type": "linear"
            },
            "stacking": {
              "mode": "none",
              "group": "A"
            }
          },
          "min": 0
        },
        "overrides": []
      },
      "options": {
        "tooltip": {
          "mode": "multi",
          "sort": "desc"
        },
        "legend": {
          "showLegend": true,
          "displayMode": "table",
          "placement": "bottom",
          "calcs": [
            "lastNotNull",
            "max"
          ]
        }
      },
      "targets": [
        {
          "refId": "A",
          "expr": "sum by(namespace)(container_memory_cache{job=\"kubernetes-nodes-cadvisor\",namespace=~\"$namespace\",namespace!=\"\",kubernetes_io_hostname=~\"$node\",container!=\"\",container!=\"POD\",image!=\"\"})",
          "legendFormat": "{{namespace}}",
          "datasource": {
            "type": "prometheus",
            "uid": "vks-prometheus"
          },
          "range": true,
          "instant": false,
          "interval": "1m"
        }
      ]
    }
  ]
}
VKS_BEST_EOF

# Download the latest Node Exporter Full dashboard.
curl -fLsS --connect-timeout 15 --max-time 120 \
    https://grafana.com/api/dashboards/1860/revisions/latest/download \
    -o "${DEPLOYMENT_FILES}/node-exporter-full-download.json"

# Select the provisioned Prometheus data source for Node Exporter Full.
jq '.id = null | .templating.list |= map(
    if .name == "ds_prometheus" then
        .current = {"text": "VKS Prometheus", "value": "vks-prometheus"}
    else . end) | walk(if type == "object" and has("expr") then .interval = "1m" else . end) | .templating.list |= map(if .name == "job" then .current = {"text":"node-exporter","value":"node-exporter"} else . end)' "${DEPLOYMENT_FILES}/node-exporter-full-download.json" \
    > "${DEPLOYMENT_FILES}/node-exporter-full.json"

# Download the latest Kubernetes cluster monitoring dashboard.
curl -fLsS --connect-timeout 15 --max-time 120 \
    https://grafana.com/api/dashboards/15479/revisions/latest/download \
    -o "${DEPLOYMENT_FILES}/kubernetes-cluster-monitoring-download.json"

# Adapt cluster monitoring rates and system service labels to VKS.
jq 'walk(if type == "string" and . == "${DS_PROMETHEUS}" then "vks-prometheus" else . end)
    | .id = null | del(.__inputs)
    | walk(if type == "object" and has("expr") then
        .interval = "1m"
        | .expr |= (split("[1m]") | join("[$__rate_interval]"))
    else . end)
    | walk(if type == "object" and has("title") then
        .title |= (split("(1m avg)") | join("(adaptive avg)"))
        | if has("targets") and (.title | startswith("System services")) then
            .description = "System service cgroups exposed by kubelet cAdvisor. This VKS cluster currently exposes kubelet.service."
            | .targets |= map(.expr |= (split("systemd_service_name!=\"\"") | join("id=~\"/system.slice/.*[.]service\""))
                | .expr |= (split("by (systemd_service_name)") | join("by (id)"))
                | .legendFormat = "{{id}}")
        else . end
    else . end) | walk(if type == "object" and has("expr") then .interval = "1m" else . end)' \
    "${DEPLOYMENT_FILES}/kubernetes-cluster-monitoring-download.json" \
    > "${DEPLOYMENT_FILES}/kubernetes-cluster-monitoring.json"

# Download dashboard 15757, Kubernetes Views Global.
curl -fLsS --connect-timeout 15 --max-time 120 \
    https://grafana.com/api/dashboards/15757/revisions/latest/download \
    -o "${DEPLOYMENT_FILES}/kubernetes-global-download.json"

# Connect Kubernetes Views Global to the provisioned Prometheus data source.
jq --arg cluster "${CLUSTER_NAME}" 'walk(if type == "string" and . == "${DS_PROMETHEUS}" then
    "vks-prometheus" else . end)
    | .id = null | del(.__inputs)
    | .templating.list |= map(
        if .type == "datasource" and .query == "prometheus" then
            .current = {"text": "VKS Prometheus", "value": "vks-prometheus"}
        else . end) | walk(if type == "string" then
        split(", cluster=\"$cluster\"") | join("")
        | split("cluster=\"$cluster\", ") | join("")
        | split("cluster=\"$cluster\"") | join("")
    else . end)
    | .templating.list |= map(if .name == "cluster" then
        .type = "constant" | .query = $cluster | .current = {"text":$cluster,"value":$cluster}
        | .options = [] | del(.definition,.datasource)
    elif .name == "resolution" then
        .query = "1m, 3m, 5m" | .current = {"text":"1m","value":"1m"}
        | .options = [{"text":"1m","value":"1m","selected":true},{"text":"3m","value":"3m","selected":false},{"text":"5m","value":"5m","selected":false}]
    else . end) | walk(if type == "object" and has("expr") then .interval = "1m" else . end) | walk(if type == "object" and has("expr") then if (.expr | contains("kube_namespace_labels")) then .expr = "count(kube_namespace_created) or vector(0)" elif (.expr | contains("kube_endpoint_info")) then .expr = "count(kube_endpointslice_info) or vector(0)" | .legendFormat = "EndpointSlices" elif (.expr | contains("kube_ingress_info")) then .expr = "count(kube_ingress_info) or vector(0)" elif (.expr | contains("kube_deployment_labels")) then .expr = "count(kube_deployment_created) or vector(0)" elif (.expr | contains("kube_statefulset_labels")) then .expr = "count(kube_statefulset_created) or vector(0)" elif (.expr | contains("kube_daemonset_labels")) then .expr = "count(kube_daemonset_created) or vector(0)" elif (.expr | contains("kube_hpa_labels")) then .expr = "count(kube_horizontalpodautoscaler_info) or vector(0)" elif (.expr | contains("kube_networkpolicy_labels")) then .expr = "count(kube_networkpolicy_created) or vector(0)" else . end else . end) | .templating.list |= map(if .name == "job" then .current = {"text":"node-exporter","value":"node-exporter"} else . end) | walk(if type == "string" then
        gsub("cluster=~?\\\"\\$cluster\\\"\\s*,?\\s*"; "")
        | gsub("\\{\\s*,\\s*"; "{") | gsub(",\\s*\\}"; "}")
    else . end)' "${DEPLOYMENT_FILES}/kubernetes-global-download.json" \
    > "${DEPLOYMENT_FILES}/kubernetes-global.json"

# Download dashboard 15759, Kubernetes Views Nodes.
curl -fLsS --connect-timeout 15 --max-time 120 \
    https://grafana.com/api/dashboards/15759/revisions/latest/download \
    -o "${DEPLOYMENT_FILES}/kubernetes-nodes-download.json"

# Adapt Kubernetes Views Nodes to the VKS Prometheus scrape labels.
jq --arg cluster "${CLUSTER_NAME}" '
    walk(if type == "string" then
        split(", cluster=\"$cluster\"") | join("")
        | split("cluster=\"$cluster\", ") | join("")
        | split("cluster=\"$cluster\"") | join("")
    else . end)
    | walk(if type == "object" and has("expr") then
        if (.expr | test("machine_|container_")) then
            .expr |= (split("node=\"$node\"") | join("kubernetes_io_hostname=\"$node\""))
        else . end
    else . end)
    | walk(if type == "string" and . == "${DS_PROMETHEUS}" then
        "vks-prometheus" else . end)
    | .id = null | del(.__inputs)
    | .templating.list |= map(
        if .name == "cluster" then
            .type = "constant" | .query = $cluster
            | .current = {"text": $cluster, "value": $cluster}
            | .options = [] | del(.definition, .datasource)
        elif .name == "instance" then
            .query.query = "label_values(node_uname_info{job=\"node-exporter\", node=\"$node\"}, instance)"
            | .definition = .query.query
        elif .type == "datasource" and .query == "prometheus" then
            .current = {"text": "VKS Prometheus", "value": "vks-prometheus"}
        else . end) | walk(if type == "object" and has("expr") then .interval = "1m" else . end)' "${DEPLOYMENT_FILES}/kubernetes-nodes-download.json" \
    > "${DEPLOYMENT_FILES}/kubernetes-nodes.json"

# Download dashboard 15760, Kubernetes Views Pods.
curl -fLsS --connect-timeout 15 --max-time 120 \
    https://grafana.com/api/dashboards/15760/revisions/latest/download \
    -o "${DEPLOYMENT_FILES}/kubernetes-pods-download.json"

# Adapt Kubernetes Views Pods to VKS labels and the one-minute scrape interval.
jq --arg cluster "${CLUSTER_NAME}" 'walk(if type == "string" then
        split(", cluster=\"$cluster\"") | join("")
        | split("cluster=\"$cluster\", ") | join("")
        | split("cluster=\"$cluster\"") | join("")
        | split("pod=\"$pod\"") | join("pod=~\"$pod\"")
        | if . == "${DS_PROMETHEUS}" then "vks-prometheus" else . end
    else . end)
    | .id = null | del(.__inputs)
    | walk(if type == "object" and has("expr") then .interval = "1m" else . end)
    | .templating.list |= map(
        if .name == "cluster" then
            .type = "constant" | .query = $cluster
            | .current = {"text": $cluster, "value": $cluster}
            | .options = [] | del(.definition, .datasource)
        elif .name == "namespace" then .current = {"text": "grafana", "value": "grafana"}
        elif .name == "pod" then .current = {"text": "All", "value": "$__all"}
        elif .name == "resolution" then
            .current = {"text": "1m", "value": "1m"}
            | .query = "1m, 3m, 5m" | .options = [{"text":"1m","value":"1m","selected":true},{"text":"3m","value":"3m","selected":false},{"text":"5m","value":"5m","selected":false}]
        elif .type == "datasource" and .query == "prometheus" then
            .current = {"text": "VKS Prometheus", "value": "vks-prometheus"}
        else . end)
    | walk(if type == "object" and has("title") then
        if .title == "Priority Class" then .fieldConfig.defaults.noValue = "Not assigned"
        elif (.title | startswith("Last Terminated")) then .fieldConfig.defaults.noValue = "No recorded termination"
        elif .title == "OOM Events by container" or .title == "Container Restarts by container" then
            .targets |= map(.expr |= (split(" > 0") | join("")))
        elif .title == "Pods with Container Issues" or .title == "Unscheduled Pods" then
            .description = "Only matching problem pods are returned. No data means no matching pods."
            | .targets |= map(.expr |= (split("{reason=") | join("{namespace=\"$namespace\", pod=~\"$pod\", reason="))
                | .expr |= (split("{condition=") | join("{namespace=\"$namespace\", pod=~\"$pod\", condition=")))
        else . end
    else . end) | walk(if type == "object" and has("expr") then .interval = "1m" else . end)' \
    "${DEPLOYMENT_FILES}/kubernetes-pods-download.json" \
    > "${DEPLOYMENT_FILES}/kubernetes-pods.json"

# Download dashboard 17092, Kubernetes Persistent Volumes.
curl -fLsS --connect-timeout 15 --max-time 120 \
    https://grafana.com/api/dashboards/17092/revisions/latest/download \
    -o "${DEPLOYMENT_FILES}/kubernetes-persistent-volumes-download.json"

# Adapt Kubernetes Persistent Volumes to the VKS scrape labels and data source.
jq --arg cluster "${CLUSTER_NAME}" '
    walk(if type == "string" then
        split("cluster=\"$cluster\", ") | join("")
        | split(", cluster=\"$cluster\"") | join("")
        | split("persistentvolumeclaim=\"$volume\"") | join("persistentvolumeclaim=~\"$volume\"")
    elif type == "object" and .type? == "prometheus" and has("uid") then
        .uid = "vks-prometheus"
    else . end)
    | walk(if type == "string" and . == "${DS_PROMETHEUS}" then
        "vks-prometheus" else . end)
    | .id = null | del(.__inputs)
    | .templating.list |= map(
        if .name == "cluster" then
            .type = "constant" | .query = $cluster
            | .current = {"text": $cluster, "value": $cluster}
            | .options = [] | del(.definition, .datasource)
        elif .name == "count_of_volumes" then
            .regex = "/\\s([0-9]+)\\s/" | .refresh = 2
        elif .type == "datasource" and .query == "prometheus" then
            .current = {"text": "VKS Prometheus", "value": "vks-prometheus"}
        else . end) | walk(if type == "object" and has("expr") then .interval = "1m" else . end)' "${DEPLOYMENT_FILES}/kubernetes-persistent-volumes-download.json" \
    > "${DEPLOYMENT_FILES}/kubernetes-persistent-volumes.json"

# Download dashboard 7639, Istio Mesh.
curl -fLsS --connect-timeout 15 --max-time 120 \
    https://grafana.com/api/dashboards/7639/revisions/latest/download \
    -o "${DEPLOYMENT_FILES}/istio-mesh-download.json"

# Connect Istio Mesh to the provisioned Prometheus data source.
jq 'walk(if type == "string" and . == "${DS_PROMETHEUS}" then
    "vks-prometheus" else . end)
    | .id = null | del(.__inputs)
    | .templating.list |= map(
        if .type == "datasource" and .query == "prometheus" then
            .current = {"text": "VKS Prometheus", "value": "vks-prometheus"}
        else . end) | walk(if type == "object" and has("expr") then .interval = "1m" else . end)' "${DEPLOYMENT_FILES}/istio-mesh-download.json" \
    > "${DEPLOYMENT_FILES}/istio-mesh.json"

# Download dashboard 15761, Kubernetes System API Server.
curl -fLsS --connect-timeout 15 --max-time 120 \
    https://grafana.com/api/dashboards/15761/revisions/latest/download \
    -o "${DEPLOYMENT_FILES}/kubernetes-api-server-download.json"

# Connect Kubernetes System API Server to the provisioned Prometheus data source.
jq --arg cluster "${CLUSTER_NAME}" 'walk(if type == "string" and . == "${DS_PROMETHEUS}" then
    "vks-prometheus" else . end)
    | .id = null | del(.__inputs)
    | .templating.list |= map(
        if .type == "datasource" and .query == "prometheus" then
            .current = {"text": "VKS Prometheus", "value": "vks-prometheus"}
        else . end) | walk(if type == "string" then
        split(", cluster=\"$cluster\"") | join("")
        | split("cluster=\"$cluster\", ") | join("")
        | split("cluster=\"$cluster\"") | join("")
    else . end)
    | .templating.list |= map(if .name == "cluster" then
        .type = "constant" | .query = $cluster | .current = {"text":$cluster,"value":$cluster}
        | .options = [] | del(.definition,.datasource)
    elif .name == "resolution" then
        .query = "1m, 3m, 5m" | .current = {"text":"1m","value":"1m"}
        | .options = [{"text":"1m","value":"1m","selected":true},{"text":"3m","value":"3m","selected":false},{"text":"5m","value":"5m","selected":false}]
    else . end) | walk(if type == "object" and has("expr") then .interval = "1m" else . end) | walk(if type == "string" then
        gsub("cluster=~?\\\"\\$cluster\\\"\\s*,?\\s*"; "")
        | gsub("\\{\\s*,\\s*"; "{") | gsub(",\\s*\\}"; "}")
    else . end)' "${DEPLOYMENT_FILES}/kubernetes-api-server-download.json" \
    > "${DEPLOYMENT_FILES}/kubernetes-api-server.json"

# Refresh workload cluster authentication and retain error messages.
vcf context refresh ${CLUSTER_NAME} >/dev/null 2>&1

# Select the workload Kubernetes context.
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

# Add the Grafana Helm repository.
helm repo add grafana-community \
    https://grafana-community.github.io/helm-charts

# Update the Helm repositories.
helm repo update

# Check available chart versions.
helm search repo grafana-community/grafana

# Create the Grafana namespace.
kubectl create namespace grafana \
    --dry-run=client -o yaml | kubectl apply -f -

# Install or upgrade Grafana using the saved values.
helm upgrade --install grafana grafana-community/grafana \
    --namespace grafana \
    --values "${DEPLOYMENT_FILES}/grafana-data-values.yaml" \
    --wait \
    --timeout ${READY_TIMEOUT}

# Verify the Helm release.
helm list -n grafana

# Verify Pods, Services and persistent storage.
kubectl get pods,svc,pvc -n grafana

# Create the VKS overview dashboard ConfigMap.
kubectl create configmap vks-overview-dashboard \
    --namespace grafana \
    --from-file="${DEPLOYMENT_FILES}/vks-overview-dashboard.json" \
    --dry-run=client -o yaml | kubectl apply --server-side -f -

# Label the VKS dashboard for automatic discovery.
kubectl label configmap vks-overview-dashboard -n grafana \
    grafana_dashboard=1 --overwrite

# Create the VKS Best dashboard ConfigMap.
kubectl create configmap vks-best-dashboard \
    --namespace grafana \
    --from-file="${DEPLOYMENT_FILES}/vks-best.json" \
    --dry-run=client -o yaml | kubectl apply --server-side -f -

# Label VKS Best for automatic discovery.
kubectl label configmap vks-best-dashboard -n grafana \
    grafana_dashboard=1 --overwrite

# Create the Node Exporter Full dashboard ConfigMap.
kubectl create configmap node-exporter-full-dashboard \
    --namespace grafana \
    --from-file="${DEPLOYMENT_FILES}/node-exporter-full.json" \
    --dry-run=client -o yaml | kubectl apply --server-side -f -

# Label Node Exporter Full for automatic discovery.
kubectl label configmap node-exporter-full-dashboard -n grafana \
    grafana_dashboard=1 --overwrite

# Create the Kubernetes cluster monitoring dashboard ConfigMap.
kubectl create configmap kubernetes-cluster-monitoring-dashboard \
    --namespace grafana \
    --from-file="${DEPLOYMENT_FILES}/kubernetes-cluster-monitoring.json" \
    --dry-run=client -o yaml | kubectl apply --server-side -f -

# Label Kubernetes cluster monitoring for automatic discovery.
kubectl label configmap kubernetes-cluster-monitoring-dashboard -n grafana \
    grafana_dashboard=1 --overwrite

# Create the Kubernetes Views Global dashboard ConfigMap.
kubectl create configmap kubernetes-global-dashboard \
    --namespace grafana \
    --from-file="${DEPLOYMENT_FILES}/kubernetes-global.json" \
    --dry-run=client -o yaml | kubectl apply --server-side -f -

# Label Kubernetes Views Global for automatic discovery.
kubectl label configmap kubernetes-global-dashboard -n grafana \
    grafana_dashboard=1 --overwrite

# Create the Kubernetes Views Nodes dashboard ConfigMap.
kubectl create configmap kubernetes-nodes-dashboard \
    --namespace grafana \
    --from-file="${DEPLOYMENT_FILES}/kubernetes-nodes.json" \
    --dry-run=client -o yaml | kubectl apply --server-side -f -

# Label Kubernetes Views Nodes for automatic discovery.
kubectl label configmap kubernetes-nodes-dashboard -n grafana \
    grafana_dashboard=1 --overwrite

# Create the Kubernetes Views Pods dashboard ConfigMap.
kubectl create configmap kubernetes-pods-dashboard \
    --namespace grafana \
    --from-file="${DEPLOYMENT_FILES}/kubernetes-pods.json" \
    --dry-run=client -o yaml | kubectl apply --server-side -f -

# Label Kubernetes Views Pods for automatic discovery.
kubectl label configmap kubernetes-pods-dashboard -n grafana \
    grafana_dashboard=1 --overwrite

# Create the Kubernetes Persistent Volumes dashboard ConfigMap.
kubectl create configmap kubernetes-persistent-volumes-dashboard \
    --namespace grafana \
    --from-file="${DEPLOYMENT_FILES}/kubernetes-persistent-volumes.json" \
    --dry-run=client -o yaml | kubectl apply --server-side -f -

# Label Kubernetes Persistent Volumes for automatic discovery.
kubectl label configmap kubernetes-persistent-volumes-dashboard -n grafana \
    grafana_dashboard=1 --overwrite

# Create the Istio Mesh dashboard ConfigMap.
kubectl create configmap istio-mesh-dashboard \
    --namespace grafana \
    --from-file="${DEPLOYMENT_FILES}/istio-mesh.json" \
    --dry-run=client -o yaml | kubectl apply --server-side -f -

# Label Istio Mesh for automatic discovery.
kubectl label configmap istio-mesh-dashboard -n grafana \
    grafana_dashboard=1 --overwrite

# Create the Kubernetes System API Server dashboard ConfigMap.
kubectl create configmap kubernetes-api-server-dashboard \
    --namespace grafana \
    --from-file="${DEPLOYMENT_FILES}/kubernetes-api-server.json" \
    --dry-run=client -o yaml | kubectl apply --server-side -f -

# Label Kubernetes System API Server for automatic discovery.
kubectl label configmap kubernetes-api-server-dashboard -n grafana \
    grafana_dashboard=1 --overwrite

# Display the provisioned dashboard ConfigMaps.
kubectl get configmap -n grafana -l grafana_dashboard=1

echo "#-----------------------------------------------------------------------------------"
# Display the administrator login name.
echo "Grafana username  admin"

# Retrieve the generated administrator password.
kubectl get secret grafana -n grafana \
    -o jsonpath='{.data.admin-password}' | base64 --decode
echo ""
echo "#-----------------------------------------------------------------------------------"



