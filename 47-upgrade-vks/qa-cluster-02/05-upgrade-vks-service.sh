#!/usr/bin/env bash
#-------------+---------------------------------------------------------------------------+
# Script Name | 05-upgrade-vks-service.sh                                                 |
# Updated     | 2026-12-03                                                                |
# Version     | 1.16                                                                      |
# VCF Version | 9.1.1.0-545627-2026-09                                                    |
# Description | Register a VKS version and upgrade the existing Supervisor Service.       |
#-------------+---------------------------------------------------------------------------+

#-------------+---------------------------------------------------------------------------+
# Requirement | Details                                                                   |
#-------------+---------------------------------------------------------------------------+
# Runtime     | Linux or macOS with Bash 3.2+.                                            |
# Tools       | curl, jq 1.6+, base64 and standard Unix tools.                            |
# Inputs      | Set vCenter credentials, Supervisor name, version and YAML path.          |
# Target      | Existing VKS service and a compatible target VKS version.                 |
# Access      | HTTPS to vCenter; -k skips TLS certificate verification.                  |
# Permissions | System.Read, Namespaces.Manage, SupervisorServices.Manage and             |
#             | SupervisorServices.Install on the selected Supervisor.                    |
# Behavior    | Registers and activates the version, submits an upgrade and reads state.  |
#-------------+---------------------------------------------------------------------------+
set -eo pipefail

VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'
SUPERVISOR_NAME=lab-supervisor

VKS_SERVICE_ID=tkg.vsphere.vmware.com
VKS_VERSION=3.8.0+v1.37
VKS_DEFINITION_FILE=/Users/juliusn/Downloads/vsphere-kubernetes-service-legacy-3.8.0+v1.37.yaml

# Alternative definition for an environment with the Supervisor depot configured.
# VKS_DEFINITION_FILE=/Users/juliusn/Downloads/vsphere-kubernetes-service-3.8.0+v1.37.yaml

BASE_URL=https://${VCENTER}/api
SERVICES_URL=${BASE_URL}/vcenter/namespace-management/supervisor-services

if (( $# > 0 )); then
    echo "Usage: $0" >&2
    exit 2
fi

echo "Authenticating to ${VCENTER}"
SESSION_ID=$(curl -ksSf --user "${VC_USER}:${VC_PASS}" -X POST ${BASE_URL}/session |
    jq -er 'select(type == "string" and length > 0)')

# Close the session on success, a failed precheck or an API error.
trap 'curl -ksSf --max-time 10 -X DELETE -H "vmware-api-session-id: ${SESSION_ID}" "${BASE_URL}/session" >/dev/null' EXIT

api() {
    local response
    if response=$(curl -ksS --fail-with-body --connect-timeout 10 --max-time 60 \
        -H "vmware-api-session-id: ${SESSION_ID}" -H 'Content-Type: application/json' "$@"); then
        printf '%s\n' "${response}"
    else
        printf '%s\n' "${response}" >&2
        return 1
    fi
}

echo "Finding Supervisor ${SUPERVISOR_NAME}"
SUPERVISORS=$(api ${BASE_URL}/vcenter/namespace-management/supervisors/summaries)
SUPERVISOR_ID=$(jq -er --arg name "${SUPERVISOR_NAME}" '
    [.items[] | select(.info.name == $name) | .supervisor] |
    if length == 1 then .[0] | select(type == "string" and length > 0) | @uri
    else error("Supervisor name is missing or ambiguous") end' <<< "${SUPERVISORS}")

echo "Reading the installation of ${VKS_SERVICE_ID}"
VERSION_ID=$(jq -nr --arg version ${VKS_VERSION} '$version | @uri')
SERVICE_URL=${SERVICES_URL}/${VKS_SERVICE_ID}
INSTALLATION_URL=${BASE_URL}/vcenter/namespace-management/supervisors/${SUPERVISOR_ID}/supervisor-services/${VKS_SERVICE_ID}
PRECHECK_URL=${INSTALLATION_URL}/versions/${VERSION_ID}/precheck
SOURCE=$(api ${INSTALLATION_URL})
jq '{current_version,desired_version,config_status,messages}' <<< "${SOURCE}"
CURRENT=$(jq -er '.current_version' <<< "${SOURCE}")
if ! jq -e '.config_status == "CONFIGURED" and .desired_version == .current_version' <<< "${SOURCE}" >/dev/null; then
    echo "The installation has a pending or failed configuration. See the service state above." >&2
    exit 1
fi
if [[ ${CURRENT} == ${VKS_VERSION} ]]; then
    echo "VKS ${VKS_VERSION} is already configured."
    exit 0
fi

echo "Reading the service definition from ${VKS_DEFINITION_FILE}"
CONTENT=$(base64 < "${VKS_DEFINITION_FILE}" | tr -d '\r\n')

echo "Checking the registration of VKS ${VKS_VERSION}"
VERSIONS=$(api ${SERVICE_URL}/versions)
if ! jq -e --arg version ${VKS_VERSION} 'any(.[]; .version == $version)' <<< "${VERSIONS}" >/dev/null; then
    echo "Registering VKS ${VKS_VERSION}"
    jq -nc --arg content "${CONTENT}" '{carvel_spec:{content:$content}}' |
        api -X POST --data-binary @- ${SERVICE_URL}/versions
fi

echo "Comparing the registered definition with the selected YAML"
REGISTERED=$(api ${SERVICE_URL}/versions/${VERSION_ID})
if ! jq -e --arg content "${CONTENT}" \
    '.content_type == "CARVEL_APPS_YAML" and (.content | gsub("[\r\n]"; "")) == $content' <<< "${REGISTERED}" >/dev/null; then
    echo "The registered package differs from ${VKS_DEFINITION_FILE}." >&2
    exit 1
fi
if jq -e '.state == "DEACTIVATED"' <<< "${REGISTERED}" >/dev/null; then
    echo "Activating VKS ${VKS_VERSION}"
    api -X PATCH "${SERVICE_URL}/versions/${VERSION_ID}?action=activate"
fi

# HTTP 404 means vCenter has no completed result for this version yet.
read_precheck() {
    local reply
    reply=$(curl -ksS --connect-timeout 10 --max-time 30 -w '\n%{http_code}' \
        -H "vmware-api-session-id: ${SESSION_ID}" ${PRECHECK_URL}) || return 1
    case "${reply##*$'\n'}" in
        200) printf '%s\n' "${reply%$'\n'*}" ;;
        404) echo '{}' ;;
        *) printf '%s\n' "${reply}" >&2; return 1 ;;
    esac
}

echo "Requesting a fresh compatibility check for ${CURRENT} to ${VKS_VERSION}"
BASELINE=$(read_precheck | jq -r '.precheck_finish_time // ""')
jq -nc --arg version ${VKS_VERSION} '{target_version:$version}' |
    api -X POST --data-binary @- "${INSTALLATION_URL}?action=precheck"

echo "Waiting for the Supervisor compatibility result"
DEADLINE=$((SECONDS + 120))
while true; do
    RESULT=$(read_precheck)
    if jq -e --arg previous "${BASELINE}" --arg source ${CURRENT} --arg target ${VKS_VERSION} '
        .original_version == $source and .target_version == $target and
        (.precheck_finish_time | type == "string" and length > 0 and . != $previous)
    ' <<< "${RESULT}" >/dev/null; then
        break
    fi
    if (( SECONDS >= DEADLINE )); then
        echo "Timed out waiting for a new compatibility result." >&2
        exit 1
    fi
    sleep 5
done

echo "Supervisor compatibility result"
jq -r '.status, (.status_messages[]? | "\(.severity): \(.details.localized // .details.default_message // .details.id)")' <<< "${RESULT}"
jq -e '.status == "COMPATIBLE"' <<< "${RESULT}" >/dev/null

echo "Preparing the upgrade with the installed service configuration"
LATEST=$(api ${INSTALLATION_URL})
if ! jq -en --argjson before "${SOURCE}" --argjson now "${LATEST}" \
    '$now.config_status == "CONFIGURED" and $now.current_version == $before.current_version and
     $now.desired_version == $before.desired_version and $now.yaml_service_config == $before.yaml_service_config' >/dev/null; then
    echo "Service configuration changed during the precheck. Rerun the script." >&2
    exit 1
fi
UPGRADE_PAYLOAD=$(jq --arg version ${VKS_VERSION} '{version:$version} +
    (if .yaml_service_config == null then {} else {yaml_service_config} end)' <<< "${LATEST}")

echo "Submitting the upgrade to VKS ${VKS_VERSION}"
api -X PUT --data-binary "${UPGRADE_PAYLOAD}" ${INSTALLATION_URL}

echo "Reading service state after the asynchronous upgrade request"
api ${INSTALLATION_URL} | jq '{current_version,desired_version,config_status,messages}'
