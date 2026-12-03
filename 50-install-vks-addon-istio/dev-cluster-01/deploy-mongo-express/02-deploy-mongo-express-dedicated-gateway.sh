#!/bin/bash
#----------------+-------------------------------------------------------------+
# Script Name    | 02-deploy-mongo-express-dedicated-gateway.sh                |
# Updated        | 2026-12-02                                                  |
# Version        | 1.11                                                        |
# VCF Version    | 9.1.1                                                       |
# Description    | Deploy MongoDB and Mongo Express through Istio HTTPS.       |
#----------------+-------------------------------------------------------------+

#----------------+-------------------------------------------------------------+
# Requirement    | Details                                                     |
#----------------+-------------------------------------------------------------+
# Runtime        | Bash on macOS or Linux.                                     |
# Tools          | VCF CLI, kubectl, jq and curl in PATH.                      |
# Authentication | Existing VCF context with refreshable credentials.          |
# Access         | Workload cluster API connectivity.                          |
# Permissions    | Manage app resources, dedicated Gateway and TLS Secret.     |
# Configuration  | Set cluster, namespace, Gateway names and application FQDN. |
# Infrastructure | Istio with Gateway API v1 CRDs and istio-gateway namespace. |
# Files          | Matching certificates/<FQDN>.key and <FQDN>.cer.plusCA.     |
# Output         | Write access to deployment-files beside the script.         |
# HTTPS          | Use the issuing CA bundle to verify the Gateway endpoint.   |
# Effect         | Creates dedicated Gateway, TLS Secret and app resources.    |
# Storage        | Configured storage class with dynamic volume provisioning.  |
# Images         | MongoDB 8.0 and Mongo Express 1.0.2.                        |
#----------------+-------------------------------------------------------------+
set -e -o pipefail

# Editable lab inputs: set these names and the FQDN for the target environment.
CLUSTER_NAME=dev-cluster-01
NAMESPACE=dev-mongodb-istio
APP_FQDN=dev-mongo-express-istio.platformlab.vcf
STORAGE_CLASS=vsan-default-storage-policy

ROLLOUT_TIMEOUT=300s
LOAD_BALANCER_TIMEOUT=300s
# Timeout in seconds for each HTTPRoute.
ROUTE_TIMEOUT=300

GATEWAY_NAME=istio-mongo-express-gateway
GATEWAY_NAMESPACE=istio-gateway

# Static LoadBalancer IP request — subject to VKS LoadBalancer provider support
# The Gateway API specification identifies spec.addresses as an Extended Support feature rather than mandatory Core Support
# ENVOY_LB_IP=10.55.16.106
ENVOY_LB_IP=""

echo "Resolve the script directory, including paths containing spaces."
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEPLOYMENT_FILES=${SCRIPT_DIR}/deployment-files
CA_CERTIFICATE=${SCRIPT_DIR}/../../utilities/certificates/ca_platformlab_vcf.crt

CERTIFICATES_DIR=${SCRIPT_DIR}/certificates
SERVER_PRIVATE_KEY_PATH=${CERTIFICATES_DIR}/${APP_FQDN}.key
SERVER_CERTIFICATE_CHAIN_PATH=${CERTIFICATES_DIR}/${APP_FQDN}.cer.plusCA

# Check that the issuing CA bundle is available before deploying the application.
if [ ! -r "${CA_CERTIFICATE}" ]; then
    echo "Cannot read the issuing CA bundle at ${CA_CERTIFICATE}." >&2
    exit 1
fi

echo "Refresh workload cluster authentication and retain error messages."
vcf context refresh ${CLUSTER_NAME} >/dev/null

echo "Select the workload Kubernetes context."
kubectl config use-context ${CLUSTER_NAME}:${CLUSTER_NAME}

echo "Create or update the TLS Secret without saving the private key in output files."
kubectl create secret tls mongo-express-tls \
    --cert="${SERVER_CERTIFICATE_CHAIN_PATH}" --key="${SERVER_PRIVATE_KEY_PATH}" \
    --namespace=${GATEWAY_NAMESPACE} --dry-run=client -o yaml | kubectl apply -f -

echo "Display the TLS Secret metadata."
kubectl get secret mongo-express-tls --namespace=${GATEWAY_NAMESPACE}

echo "Create the deployment manifest directory."
mkdir -p "${DEPLOYMENT_FILES}"

echo "Write the dedicated Gateway HTTP and HTTPS listener configuration."
cat << EOF > "${DEPLOYMENT_FILES}/10-${GATEWAY_NAMESPACE}-gateway-tls.yaml"
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: ${GATEWAY_NAME}
  namespace: ${GATEWAY_NAMESPACE}
spec:
  gatewayClassName: istio
EOF

if [ -n "${ENVOY_LB_IP}" ]; then
    cat << EOF >> "${DEPLOYMENT_FILES}/10-${GATEWAY_NAMESPACE}-gateway-tls.yaml"
  addresses:
    - type: IPAddress
      value: "${ENVOY_LB_IP}"
EOF
fi

cat << EOF >> "${DEPLOYMENT_FILES}/10-${GATEWAY_NAMESPACE}-gateway-tls.yaml"
  listeners:
    - name: http
      protocol: HTTP
      port: 80
      allowedRoutes:
        namespaces:
          from: All
    - name: https
      hostname: ${APP_FQDN}
      protocol: HTTPS
      port: 443
      tls:
        mode: Terminate
        certificateRefs:
          - kind: Secret
            name: mongo-express-tls
      allowedRoutes:
        namespaces:
          from: All
EOF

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

echo "Write the Secret manifest."
cat << EOF > "${DEPLOYMENT_FILES}/12-${NAMESPACE}-secret.yaml"
apiVersion: v1
kind: Secret
metadata:
    name: mongodb-secret
    namespace: ${NAMESPACE}
type: Opaque
data:
    mongo-root-username: YWRtaW4=
    mongo-root-password: c3VwZXJzZWNyZXQ=
    mongo-express-password: cGFzcw==
EOF

echo "Write the PersistentVolumeClaim manifest."
cat << EOF > "${DEPLOYMENT_FILES}/13-${NAMESPACE}-pvc.yaml"
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: mongodb-pvc
  namespace: ${NAMESPACE}
spec:
  accessModes:
  - ReadWriteOnce
  resources:
    requests:
      storage: 5Gi
  storageClassName: ${STORAGE_CLASS}
EOF

echo "Write the MongoDB Deployment, Service, and ConfigMap manifests."
cat << EOF > "${DEPLOYMENT_FILES}/14-${NAMESPACE}-deployment.yaml"
apiVersion: apps/v1
kind: Deployment
metadata:
  name: mongodb-deployment
  namespace: ${NAMESPACE}
  labels:
    app: mongodb
spec:
  replicas: 1
  strategy:
    type: Recreate
  selector:
    matchLabels:
      app: mongodb
  template:
    metadata:
      labels:
        app: mongodb
    spec:
      containers:
        - name: mongodb
          image: mongo:8.0
          imagePullPolicy: IfNotPresent
          ports:
            - name: mongodb
              containerPort: 27017
              protocol: TCP
          env:
            - name: MONGO_INITDB_ROOT_USERNAME
              valueFrom:
                secretKeyRef:
                  name: mongodb-secret
                  key: mongo-root-username
            - name: MONGO_INITDB_ROOT_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: mongodb-secret
                  key: mongo-root-password
          volumeMounts:
            - name: mongodb-storage
              mountPath: /data/db
          startupProbe:
            tcpSocket:
              port: mongodb
            periodSeconds: 10
            failureThreshold: 30
          readinessProbe:
            tcpSocket:
              port: mongodb
            initialDelaySeconds: 5
            periodSeconds: 10
          livenessProbe:
            tcpSocket:
              port: mongodb
            initialDelaySeconds: 30
            periodSeconds: 20
      volumes:
        - name: mongodb-storage
          persistentVolumeClaim:
            claimName: mongodb-pvc
---
apiVersion: v1
kind: Service
metadata:
  name: mongodb-service
  namespace: ${NAMESPACE}
  labels:
    app: mongodb
spec:
  type: ClusterIP
  selector:
    app: mongodb
  ports:
    - name: mongodb
      protocol: TCP
      port: 27017
      targetPort: mongodb
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: mongodb-configmap
  namespace: ${NAMESPACE}
data:
  database_url: "mongodb-service"
  database_host: "mongodb-service"
  database_port: "27017"
  database_uri: "mongodb://mongodb-service:27017"
EOF

echo "Write the Mongo Express Deployment and Service manifests."
cat << EOF > "${DEPLOYMENT_FILES}/15-${NAMESPACE}-mongoexpress-deployment.yaml"
apiVersion: apps/v1
kind: Deployment
metadata:
  name: mongo-express-deployment
  namespace: ${NAMESPACE}
  labels:
    app: mongo-express
spec:
  replicas: 2
  selector:
    matchLabels:
      app: mongo-express
  template:
    metadata:
      labels:
        app: mongo-express
    spec:
      containers:
        - name: mongo-express
          image: mongo-express:1.0.2
          imagePullPolicy: IfNotPresent
          ports:
            - name: http
              containerPort: 8081
              protocol: TCP
          env:
            - name: ME_CONFIG_MONGODB_ADMINUSERNAME
              valueFrom:
                secretKeyRef:
                  name: mongodb-secret
                  key: mongo-root-username
            - name: ME_CONFIG_MONGODB_ADMINPASSWORD
              valueFrom:
                secretKeyRef:
                  name: mongodb-secret
                  key: mongo-root-password
            - name: ME_CONFIG_MONGODB_SERVER
              valueFrom:
                configMapKeyRef:
                  name: mongodb-configmap
                  key: database_url
            - name: ME_CONFIG_MONGODB_PORT
              value: "27017"
            - name: ME_CONFIG_MONGODB_ENABLE_ADMIN
              value: "true"
            - name: ME_CONFIG_BASICAUTH
              value: "true"
            - name: ME_CONFIG_BASICAUTH_USERNAME
              value: "admin"
            - name: ME_CONFIG_BASICAUTH_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: mongodb-secret
                  key: mongo-express-password
          startupProbe:
            tcpSocket:
              port: http
            periodSeconds: 10
            failureThreshold: 30
          readinessProbe:
            tcpSocket:
              port: http
            periodSeconds: 10
          livenessProbe:
            tcpSocket:
              port: http
            periodSeconds: 20
---
apiVersion: v1
kind: Service
metadata:
  name: mongo-express-service
  namespace: ${NAMESPACE}
  labels:
    app: mongo-express
spec:
  type: ClusterIP
  selector:
    app: mongo-express
  ports:
    - name: http
      protocol: TCP
      port: 8081
      targetPort: http
EOF

echo "Write the HTTPS route and HTTP-to-HTTPS redirect for the application."
cat << EOF > "${DEPLOYMENT_FILES}/16-${NAMESPACE}-httproute.yaml"
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: mongo-express-httproute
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
        - name: mongo-express-service
          port: 8081
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: mongo-express-http-redirect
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

echo "Create the dedicated Gateway."
kubectl apply -f "${DEPLOYMENT_FILES}/10-${GATEWAY_NAMESPACE}-gateway-tls.yaml"

echo "Create or update the application namespace."
kubectl apply -f "${DEPLOYMENT_FILES}/11-${NAMESPACE}-namespace.yaml"

echo "Apply the MongoDB Secret."
kubectl apply -f "${DEPLOYMENT_FILES}/12-${NAMESPACE}-secret.yaml"

echo "Apply the MongoDB PersistentVolumeClaim."
kubectl apply -f "${DEPLOYMENT_FILES}/13-${NAMESPACE}-pvc.yaml"

echo "Apply the MongoDB deployment, Service and ConfigMap."
kubectl apply -f "${DEPLOYMENT_FILES}/14-${NAMESPACE}-deployment.yaml"

echo "Wait for the MongoDB deployment rollout."
kubectl rollout status deployment/mongodb-deployment -n ${NAMESPACE} --timeout=${ROLLOUT_TIMEOUT}

echo "Apply the Mongo Express deployment and ClusterIP Service."
kubectl apply -f "${DEPLOYMENT_FILES}/15-${NAMESPACE}-mongoexpress-deployment.yaml"

echo "Apply the HTTPS route and HTTP redirect."
kubectl apply -f "${DEPLOYMENT_FILES}/16-${NAMESPACE}-httproute.yaml"

echo "Wait for the application deployment rollout."
kubectl rollout status deployment/mongo-express-deployment -n ${NAMESPACE} --timeout=${ROLLOUT_TIMEOUT}

echo "Wait for Istio to program the dedicated Gateway."
kubectl wait gateways.gateway.networking.k8s.io/${GATEWAY_NAME} -n ${GATEWAY_NAMESPACE} \
    --for=condition=Programmed --timeout=${LOAD_BALANCER_TIMEOUT}

echo "Wait for the dedicated Gateway to receive an address."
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
wait_for_route mongo-express-httproute https

# Check the redirect route on the HTTP listener.
wait_for_route mongo-express-http-redirect http

# ------------------------------------------------------------------------------------------------------------
echo "Display Mongo Express resources, Gateway API configuration, and test HTTPS connectivity."
# ------------------------------------------------------------------------------------------------------------

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Mongo Express resources"
echo "# ------------------------------------------------------------------------------------------------------------"
kubectl get all -n ${NAMESPACE}

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Mongo Express pods and container images"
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
echo "# Mongo Express HTTPRoute conditions"
echo "# ------------------------------------------------------------------------------------------------------------"
kubectl get httproute mongo-express-httproute mongo-express-http-redirect -n ${NAMESPACE} -o json | \
    jq '.items[] | {name: .metadata.name, parents: [.status.parents[]? | {
        parentRef, conditions: [.conditions[] | {type, status, reason, message}]
    }]}'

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
    --output /dev/null --write-out '%{http_code}' "https://${APP_FQDN}/status")
case ${HTTPS_STATUS} in
    2[0-9][0-9]) echo "HTTPS status: ${HTTPS_STATUS}" ;;
    *) echo "Unexpected HTTPS status: ${HTTPS_STATUS}" >&2; exit 1 ;;
esac

echo
echo "# ------------------------------------------------------------------------------------------------------------"
echo "# Mongo Express HTTPS endpoint"
echo "# ------------------------------------------------------------------------------------------------------------"
echo "Mongo Express URL: https://${APP_FQDN}/"
echo
