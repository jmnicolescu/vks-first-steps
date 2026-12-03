#!/bin/bash
#----------------+-------------------------------------------------------------+
# Script Name    | 03-deploy-assembly-webapp-shared-gateway.sh                 |
# Updated        | 2026-11-19                                                  |
# Version        | 1.9                                                         |
# VCF Version    | 9.1.1                                                       |
# Description    | Deploy Assembly through Istio Gateway API with HTTPS.       |
#----------------+-------------------------------------------------------------+

#----------------+-------------------------------------------------------------+
# Requirement    | Details                                                     |
#----------------+-------------------------------------------------------------+
# Runtime        | Bash on macOS or Linux.                                     |
# Tools          | VCF CLI, kubectl, jq and curl in PATH.                      |
# Authentication | Existing VCF context with refreshable credentials.          |
# Access         | Workload cluster API connectivity.                          |
# Permissions    | Manage app namespace resources and HTTPRoutes.              |
# Configuration  | Set cluster, namespace, Gateway names and application FQDN. |
# Infrastructure | Istio with Gateway API v1 CRDs and existing istio-gateway.  |
# Files          | Issuing CA bundle from the certificate utilities.           |
# Output         | Write access to deployment-files beside the script.         |
# HTTPS          | Use the issuing CA bundle to verify the Gateway endpoint.   |
# Effect         | Uses the shared Gateway and its existing TLS Secret.        |
#----------------+-------------------------------------------------------------+
set -e -o pipefail

# Editable lab inputs: set these names and the FQDN for the target environment.
CLUSTER_NAME=dev-cluster-01
NAMESPACE=dev-assembly-istio
APP_FQDN=dev-assembly-istio.platformlab.vcf

ROLLOUT_TIMEOUT=300s
LOAD_BALANCER_TIMEOUT=300s
# Timeout in seconds for each HTTPRoute.
ROUTE_TIMEOUT=300

# Using a shared Istio Gateway API resource with HTTP and HTTPS.
GATEWAY_NAME=istio-gateway
GATEWAY_NAMESPACE=istio-gateway

echo "Resolve the script directory, including paths containing spaces."
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEPLOYMENT_FILES=${SCRIPT_DIR}/deployment-files
CA_CERTIFICATE=${SCRIPT_DIR}/../../utilities/certificates/ca_platformlab_vcf.crt

# Check that the issuing CA bundle is available before deploying the application.
if [ ! -r "${CA_CERTIFICATE}" ]; then
    echo "Cannot read the issuing CA bundle at ${CA_CERTIFICATE}." >&2
    exit 1
fi

echo "Refresh workload cluster authentication and retain error messages."
vcf context refresh ${CLUSTER_NAME} >/dev/null 2>&1

echo "Select the workload Kubernetes context."
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

# Kubernetes defines three Pod Security Standards:
#------------+----------------------------------------------------------------------+----------+
# Level      | Description                                                          | Security |
#------------+----------------------------------------------------------------------+----------+
# privileged | Unrestricted policy; permits privileged containers and configurations| Low      |
#------------+----------------------------------------------------------------------+----------+
# baseline   | Prevents known privilege escalation risks; supports common apps      | Medium   |
#------------+----------------------------------------------------------------------+----------+
# restricted | Enforces stronger container security controls                        | High     |
#------------+----------------------------------------------------------------------+----------+

# Create the directory for the generated manifests.
mkdir -p "${DEPLOYMENT_FILES}"

echo "Create the application namespace with privileged Pod Security, auditing and warnings enforcement."
cat << EOF > "${DEPLOYMENT_FILES}/11-${NAMESPACE}-namespace.yaml"
apiVersion: v1
kind: Namespace
metadata:
  name: ${NAMESPACE}
  labels:
    pod-security.kubernetes.io/enforce: privileged
    pod-security.kubernetes.io/audit: privileged
    pod-security.kubernetes.io/warn: privileged
EOF

echo "Write the Assembly deployment and ClusterIP Service manifest."
cat << EOF > "${DEPLOYMENT_FILES}/12-${NAMESPACE}-deployment.yaml"
apiVersion: apps/v1
kind: Deployment
metadata:
  name: assembly-deployment
  namespace: ${NAMESPACE}
  labels:
    app: assembly-webapp
spec:
  replicas: 3
  selector:
    matchLabels:
      app: assembly-webapp
  template:
    metadata:
      name: assembly-webapp-pod
      labels:
        app: assembly-webapp
    spec:
      containers:
      - name: assembly-webapp
        image: jmnicolescu/assembly-webapp:latest
        imagePullPolicy: Always
        ports:
        - containerPort: 8080
---
apiVersion: v1
kind: Service
metadata:
  name: assembly-service
  namespace: ${NAMESPACE}
  labels:
    app: assembly-webapp
spec:
  type: ClusterIP
  selector:
    app: assembly-webapp
  ports:
    - protocol: TCP
      port: 8080
      targetPort: 8080
EOF

echo "Write the HTTPS route and HTTP-to-HTTPS redirect for the application."
cat << EOF > "${DEPLOYMENT_FILES}/13-${NAMESPACE}-httproute.yaml"
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: assembly-httproute
  namespace: ${NAMESPACE}
spec:
  parentRefs:
    - name: ${GATEWAY_NAME}
      namespace: ${GATEWAY_NAMESPACE}
      sectionName: https
  hostnames:
    - ${APP_FQDN}
  rules:
    - matches:
        - path:
            type: PathPrefix
            value: /
      backendRefs:
        - name: assembly-service
          port: 8080
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: assembly-http-redirect
  namespace: ${NAMESPACE}
spec:
  parentRefs:
    - name: ${GATEWAY_NAME}
      namespace: ${GATEWAY_NAMESPACE}
      sectionName: http
  hostnames:
    - ${APP_FQDN}
  rules:
    - matches:
        - path:
            type: PathPrefix
            value: /
      filters:
        - type: RequestRedirect
          requestRedirect:
            scheme: https
            statusCode: 301
EOF

echo "Create or update the application namespace."
kubectl apply -f "${DEPLOYMENT_FILES}/11-${NAMESPACE}-namespace.yaml"

echo "Apply the application deployment and ClusterIP Service."
kubectl apply -f "${DEPLOYMENT_FILES}/12-${NAMESPACE}-deployment.yaml"

echo "Apply the HTTPS route and HTTP redirect."
kubectl apply -f "${DEPLOYMENT_FILES}/13-${NAMESPACE}-httproute.yaml"

echo "Wait for the application deployment rollout."
kubectl rollout status deployment/assembly-deployment -n ${NAMESPACE} --timeout=${ROLLOUT_TIMEOUT}

echo "Wait for Istio to program the shared Gateway."
kubectl wait gateways.gateway.networking.k8s.io/${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
    --for=condition=Programmed --timeout=${LOAD_BALANCER_TIMEOUT}

echo "Wait for the shared Gateway to receive an address."
kubectl wait gateways.gateway.networking.k8s.io/${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
    --for=jsonpath='{.status.addresses[0].value}' --timeout=${LOAD_BALANCER_TIMEOUT}

# Wait for both current route conditions on the intended Istio Gateway listener.
wait_for_route() {
    local ROUTE_NAME=$1
    local LISTENER_NAME=$2
    local DEADLINE=$((SECONDS + ROUTE_TIMEOUT))
    local ROUTE_STATUS

    echo "Wait for ${ROUTE_NAME} on ${GATEWAY_NAMESPACE}/${GATEWAY_NAME} (${LISTENER_NAME})."
    while true; do
        # Read the desired generation and parent status from the same object.
        ROUTE_STATUS=$(kubectl get httproute ${ROUTE_NAME} -n ${NAMESPACE} \
            --request-timeout=10s -o json)
        if jq -e --arg gateway "${GATEWAY_NAME}" --arg namespace "${GATEWAY_NAMESPACE}" \
            --arg listener "${LISTENER_NAME}" '
                .metadata.generation as $generation |
                any(.status.parents[]?;
                    .controllerName == "istio.io/gateway-controller" and
                    .parentRef.name == $gateway and
                    .parentRef.namespace == $namespace and
                    .parentRef.sectionName == $listener and
                    any(.conditions[]?;
                        .type == "Accepted" and .status == "True" and .observedGeneration == $generation) and
                    any(.conditions[]?;
                        .type == "ResolvedRefs" and .status == "True" and .observedGeneration == $generation))
            ' <<< "${ROUTE_STATUS}" >/dev/null; then
            return 0
        fi

        if (( SECONDS >= DEADLINE )); then
            echo "HTTPRoute ${NAMESPACE}/${ROUTE_NAME} did not become ready on ${GATEWAY_NAME}/${LISTENER_NAME}." >&2
            jq '.status.parents // []' <<< "${ROUTE_STATUS}" >&2
            return 1
        fi

        # Allow the Gateway controller to reconcile the route.
        sleep 2
    done
}

# Check the backend route on the HTTPS listener.
wait_for_route assembly-httproute https

# Check the redirect route on the HTTP listener.
wait_for_route assembly-http-redirect http

# ------------------------------------------------------------------------------------------------------------
echo "Display Assembly WebApp resources, Gateway API configuration, and test HTTPS connectivity."
# ------------------------------------------------------------------------------------------------------------

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Assembly WebApp resources"
echo "# ------------------------------------------------------------------------------------------------------------"
kubectl get all -n ${NAMESPACE}

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Assembly WebApp pods and container images"
echo "# ------------------------------------------------------------------------------------------------------------"
kubectl get pods -n ${NAMESPACE} -o custom-columns='POD:.metadata.name,IMAGE:.spec.containers[*].image'

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Istio Gateway API resources"
echo "# ------------------------------------------------------------------------------------------------------------"
kubectl get gateways.gateway.networking.k8s.io ${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE}
kubectl get httproutes -n ${NAMESPACE}

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Istio Gateway listener status"
echo "# ------------------------------------------------------------------------------------------------------------"
kubectl get gateways.gateway.networking.k8s.io ${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} -o json | \
    jq '.status.listeners[] | {
        name,
        attachedRoutes,
        conditions: [.conditions[] | {type, status}]
    }'

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Assembly WebApp HTTPRoute conditions"
echo "# ------------------------------------------------------------------------------------------------------------"
kubectl describe httproute assembly-httproute assembly-http-redirect -n ${NAMESPACE}

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Gateway IP address and DNS configuration"
echo "# ------------------------------------------------------------------------------------------------------------"

echo "Retrieve the Gateway IP address."
LB_IP=$(kubectl get gateways.gateway.networking.k8s.io ${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
    -o jsonpath='{.status.addresses[0].value}')

echo "Display the required DNS configuration."
echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "Gateway IP Address : ${LB_IP}"
echo "DNS A Record       : ${APP_FQDN} -> ${LB_IP}"
echo "# ------------------------------------------------------------------------------------------------------------"

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Test HTTPS connectivity directly through the Gateway IP"
echo "# ------------------------------------------------------------------------------------------------------------"
echo "Verify the HTTPS endpoint at the Gateway IP using the issuing CA."
HTTPS_STATUS=$(curl --disable --fail --silent --show-error --max-time 15 \
    --noproxy "${APP_FQDN}" --cacert "${CA_CERTIFICATE}" --resolve "${APP_FQDN}:443:${LB_IP}" \
    --output /dev/null --write-out '%{http_code}' "https://${APP_FQDN}/")
case ${HTTPS_STATUS} in
    2[0-9][0-9]) echo "HTTPS status: ${HTTPS_STATUS}" ;;
    *) echo "Unexpected HTTPS status: ${HTTPS_STATUS}" >&2; exit 1 ;;
esac

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Assembly WebApp HTTPS endpoint"
echo "# ------------------------------------------------------------------------------------------------------------"
echo "Assembly WebApp URL: https://${APP_FQDN}/"
echo
