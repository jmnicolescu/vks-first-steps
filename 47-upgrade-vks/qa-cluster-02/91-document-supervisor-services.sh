#!/usr/bin/env bash
#-------------+-----------------------------------------------------------------------------+
# Script Name | 91-document-supervisor-services.sh                                          |
# Updated     | 2026-12-03                                                                  |
# Version     | 2.1                                                                         |
# VCF Version | 9.1.1.0-545627-2026-09                                                      |
# Description | Report all Supervisor Services, versions, installations and workloads.      |
#-------------+-----------------------------------------------------------------------------+

#-------------+-----------------------------------------------------------------------------+
# Requirement | Details                                                                     |
#-------------+-----------------------------------------------------------------------------+
# Runtime     | Bash 3.2+ on macOS/Linux; curl, jq 1.6+, tee and standard Unix tools.       |
# Inputs      | vCenter credentials and connection timeouts below.                          |
# Access      | HTTPS to vCenter and discovered Supervisor endpoints; -k skips TLS checks.  |
# Permissions | System.Read, Namespaces.Manage and SupervisorServices.Install;              |
#             | Kubernetes list access to pods and services in service namespaces.          |
# Output      | One text report directly in output-YYYY-MM-DD beside this script.           |
# Behavior    | Read-only inventory; login/logout only. Stops on the first failed command.  |
#             | A failed run leaves partial text; session logout runs on normal completion. |
#-------------+-----------------------------------------------------------------------------+
set -eo pipefail

# Restrict report permissions to the current user.
umask 077

VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'
CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=60

# Locate the script directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Use the local date for the output directory.
DATE=$(date +%Y-%m-%d)

OUTPUT_DIR=${SCRIPT_DIR}/output-${DATE}
REPORT=${OUTPUT_DIR}/91-document-supervisor-services.txt
BASE_URL=https://${VCENTER}/api
SERVICES_URL=${BASE_URL}/vcenter/namespace-management/supervisor-services
SUPERVISORS_URL=${BASE_URL}/vcenter/namespace-management/supervisors
CURL_OPTIONS=(-fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT})

# Create the daily report directory.
mkdir -p "${OUTPUT_DIR}"

# Collect the report and mirror its output to the terminal.
{
    # Print the report title and vCenter.
    printf 'SUPERVISOR SERVICES REPORT\nvCenter: %s\n' ${VCENTER}

    # Print the local collection time.
    date '+Generated: %Y-%m-%d %H:%M:%S %Z'

    # Authenticate with vCenter without saving the session token.
    SESSION_ID=$(curl "${CURL_OPTIONS[@]}" --user "${VC_USER}:${VC_PASS}" \
        --request POST ${BASE_URL}/session | jq -er 'select(type == "string" and length > 0)')

    # Read every registered Supervisor Service.
    SERVICES=$(curl "${CURL_OPTIONS[@]}" --header "vmware-api-session-id: ${SESSION_ID}" \
        ${SERVICES_URL})

    # Print the service registration summary.
    printf '\nREGISTERED SUPERVISOR SERVICES\n'

    # Show service identifiers, names and registration states.
    printf '%s' "${SERVICES}" | jq -r \
        '(["SERVICE ID","NAME","STATE"], (sort_by(.display_name)[] |
        [.supervisor_service,.display_name,.state])) | @tsv'

    # Extract URL-encoded identifiers for all registered services.
    SERVICE_IDS=$(printf '%s' "${SERVICES}" | jq -r '.[].supervisor_service | @uri')

    # Read each registration and all its registered versions.
    for SERVICE_ID in ${SERVICE_IDS}; do
        # Print the service heading.
        printf '\nSERVICE: %s\n' ${SERVICE_ID}

        # Show registration metadata without package content.
        curl "${CURL_OPTIONS[@]}" --header "vmware-api-session-id: ${SESSION_ID}" \
            ${SERVICES_URL}/${SERVICE_ID} | jq \
            '{display_name,state,description,has_default_versions_registered,must_be_installed}'

        # Read all versions of this service.
        VERSIONS=$(curl "${CURL_OPTIONS[@]}" --header "vmware-api-session-id: ${SESSION_ID}" \
            ${SERVICES_URL}/${SERVICE_ID}/versions)

        # Print registered versions and states.
        printf '%s' "${VERSIONS}" | jq -r \
            '(["VERSION","NAME","STATE"], (sort_by(.version)[] |
            [.version,.display_name,.state])) | @tsv'

        # Encode version identifiers, including plus signs, for API paths.
        VERSION_IDS=$(printf '%s' "${VERSIONS}" | jq -r '.[].version | @uri')

        # Read the metadata for every registered version.
        for VERSION_ID in ${VERSION_IDS}; do
            # Print the version heading.
            printf '\nVERSION: %s\n' ${VERSION_ID}

            # Show version metadata without definitions or EULA text.
            curl "${CURL_OPTIONS[@]}" --header "vmware-api-session-id: ${SESSION_ID}" \
                ${SERVICES_URL}/${SERVICE_ID}/versions/${VERSION_ID} | jq \
                '{display_name,state,description,content_type,trust_verified,registered_by_default,
                definition_available:((.content // "") | length > 0),
                eula_available:((.eula // "") | length > 0)}'
        done
    done

    # Discover every visible Supervisor without a name filter.
    SUPERVISORS=$(curl "${CURL_OPTIONS[@]}" --header "vmware-api-session-id: ${SESSION_ID}" \
        ${SUPERVISORS_URL}/summaries)

    # Print the Supervisor inventory heading.
    printf '\nSUPERVISORS\n'

    # Show Supervisor names, identifiers, API endpoints and states.
    printf '%s' "${SUPERVISORS}" | jq '.items[] |
        {supervisor,name:.info.name,config_status:.info.config_status,
        kubernetes_status:.info.kubernetes_status,api_endpoint:.info.apiendpoint}'

    # Extract discovered Supervisor identifiers.
    SUPERVISOR_IDS=$(printf '%s' "${SUPERVISORS}" | jq -r '.items[].supervisor')

    # Collect service installations on every Supervisor.
    for SUPERVISOR_ID in ${SUPERVISOR_IDS}; do
        # Resolve the unique Supervisor inventory entry.
        SUPERVISOR=$(printf '%s' "${SUPERVISORS}" | jq -ce --arg id ${SUPERVISOR_ID} \
            '[.items[] | select(.supervisor == $id)] |
            if length == 1 then .[0] else error("Missing or ambiguous Supervisor") end')

        # Encode the Supervisor identifier for API requests.
        SUPERVISOR_PATH=$(printf '%s' ${SUPERVISOR_ID} | jq -sRr @uri)

        # Print the Supervisor name and identifier.
        printf '%s' "${SUPERVISOR}" | jq -r '"\nSUPERVISOR: " + .info.name + " (" + .supervisor + ")"'

        # Read every service installation on this Supervisor.
        INSTALLATIONS=$(curl "${CURL_OPTIONS[@]}" --header "vmware-api-session-id: ${SESSION_ID}" \
            ${SUPERVISORS_URL}/${SUPERVISOR_PATH}/supervisor-services)

        # Print current and desired versions alongside configuration state.
        printf '%s' "${INSTALLATIONS}" | jq -r \
            '(["SERVICE ID","CURRENT VERSION","DESIRED VERSION","STATUS"],
            (.supervisor_services[] | [.supervisor_service,.current_version,.desired_version,.config_status])) | @tsv'

        # Extract encoded identifiers for installed services.
        INSTALLATION_IDS=$(printf '%s' "${INSTALLATIONS}" | jq -r '.supervisor_services[].supervisor_service | @uri')

        SUPERVISOR_TOKEN=

        # Read installation details and namespace workloads.
        for SERVICE_ID in ${INSTALLATION_IDS}; do
            # Print the installation heading.
            printf '\nINSTALLATION: %s\n' ${SERVICE_ID}

            # Read the service installation configuration.
            INSTALLATION=$(curl "${CURL_OPTIONS[@]}" --header "vmware-api-session-id: ${SESSION_ID}" \
                ${SUPERVISORS_URL}/${SUPERVISOR_PATH}/supervisor-services/${SERVICE_ID})

            # Show operational fields without YAML or message arguments.
            printf '%s' "${INSTALLATION}" | jq \
                '{display_name,config_status,current_version,desired_version,service_namespace,prefix,
                configuration_supplied:((.yaml_service_config // "") | length > 0),
                messages:[.messages[]? | {severity,type,id:.details.id}]}'

            # Discover the service namespace, which may not yet exist during installation.
            NAMESPACE=$(printf '%s' "${INSTALLATION}" | jq -r '.service_namespace // empty | @uri')

            # Skip workload queries until the installation has a namespace.
            test -n "${NAMESPACE}" || continue

            # Authenticate once per Supervisor when namespace workloads are present.
            if [ -z "${SUPERVISOR_TOKEN}" ]; then
                # Resolve the Supervisor API endpoint from its inventory entry.
                ENDPOINT=$(printf '%s' "${SUPERVISOR}" | jq -er \
                    '.info.apiendpoint | select(type == "string" and length > 0)')

                SUPERVISOR_URL=https://${ENDPOINT#https://}
                SUPERVISOR_URL=${SUPERVISOR_URL%/}

                # Authenticate directly with the Supervisor without changing kubeconfig.
                SUPERVISOR_TOKEN=$(curl "${CURL_OPTIONS[@]}" --user "${VC_USER}:${VC_PASS}" \
                    --request POST ${SUPERVISOR_URL}/wcp/login | jq -er \
                    '.session_id | select(type == "string" and length > 0)')
            fi

            # Read pods and Kubernetes Services in the discovered namespace.
            for RESOURCE in pods services; do
                # Print the namespace and resource heading.
                printf '\nNAMESPACE: %s / %s\n' ${NAMESPACE} ${RESOURCE}

                CONTINUE=

                # Follow Kubernetes pagination until the final page.
                while :; do
                    # Read one page, encoding the continuation token as a query parameter.
                    PAGE=$(curl "${CURL_OPTIONS[@]}" --header "Authorization: Bearer ${SUPERVISOR_TOKEN}" \
                        --get --data-urlencode limit=500 --data-urlencode "continue=${CONTINUE}" \
                        ${SUPERVISOR_URL}/api/v1/namespaces/${NAMESPACE}/${RESOURCE})

                    # Print operational fields without pod specs, annotations or credentials.
                    printf '%s' "${PAGE}" | jq --arg resource ${RESOURCE} '.items[] |
                        if $resource == "pods" then
                            {name:.metadata.name,phase:.status.phase,
                            ready:([.status.containerStatuses[]? | select(.ready)] | length),
                            containers:(.spec.containers | length),
                            restarts:([.status.containerStatuses[]?.restartCount] | add // 0),
                            node:.spec.nodeName,pod_ips:[.status.podIPs[]?.ip],
                            reasons:([.status.reason,.status.containerStatuses[]? |
                                if type == "object" then (.state.waiting.reason // .state.terminated.reason)
                                else . end] | map(select(. != null))),
                            deleting:(.metadata.deletionTimestamp != null)}
                        else
                            {name:.metadata.name,type:.spec.type,
                            cluster_ips:(.spec.clusterIPs // [.spec.clusterIP]),
                            external_ips:((.spec.externalIPs // []) + [.status.loadBalancer.ingress[]? | .ip // .hostname]),
                            external_name:.spec.externalName,
                            ports:[.spec.ports[]? | {name,port,targetPort,protocol,nodePort}]}
                        end'

                    # Read the continuation token for the next page.
                    CONTINUE=$(printf '%s' "${PAGE}" | jq -r '.metadata.continue // empty')

                    # Stop after the final page.
                    test -n "${CONTINUE}" || break
                done
            done
        done

        # Clear the Supervisor bearer token after its inventory is collected.
        unset SUPERVISOR_TOKEN
    done

    # Close the vCenter session after collection.
    curl "${CURL_OPTIONS[@]}" --header "vmware-api-session-id: ${SESSION_ID}" \
        --request DELETE ${BASE_URL}/session

    # Clear the vCenter session token.
    unset SESSION_ID

    # Print the completed report path.
    printf '\nReport saved: %s\n' "${REPORT}"
} | tee "${REPORT}"
