#!/usr/bin/env bash
#---------------+--------------------------------------------------------------+
# Script Name   | 02-delete-distributed-port-groups.sh                         |
# Updated       | 2026-12-03                                                   |
# Version       | 1.6                                                          |
# VCF Version   | 9.1.1.0-545627-2026-09                                       |
# Description   | Delete configured VLAN port groups on the selected VDS.      |
#---------------+--------------------------------------------------------------+

#---------------+--------------------------------------------------------------+
# Requirement   | Details                                                      |
#---------------+--------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS or Linux.                                 |
# Tools         | curl 7.76+, jq 1.6+, awk, tee and standard shell utilities.  |
# Access        | HTTPS TCP 443 to vCenter; System.View and System.Read.       |
# Privileges    | DVPortgroup.Delete on each group and its parent.             |
# Configuration | Edit local credentials, switch name and VLAN settings below. |
# TLS           | VC_INSECURE=true accepts the configured lab certificate.     |
# Output        | Script-named TXT and JSON directly in output-YYYY-MM-DD/.    |
# Usage         | No arguments: delete; --status: inspect without changes.     |
#---------------+--------------------------------------------------------------+

# Stop on command failures, including failed pipelines.
set -e
set -o pipefail

VCENTER="mgmt-vcsa.platformlab.vcf"
VC_USER="administrator@vsphere.local"
VC_PASS='XXXXXXXXXXXXXXXX'
VC_INSECURE="true"
VC_CA_BUNDLE=""
API_RELEASE="9.1.1.0"
CONNECT_TIMEOUT="10"
REQUEST_TIMEOUT="60"
POLL_INTERVAL="5"
WAIT_TIMEOUT="300"
VDS_NAME="platformlab-cl01-vds01"
INITIAL_PORTS="8"
PORT_GROUPS='[
  {"name":"vlan195-vks-management","vlan_id":195},
  {"name":"vlan196-vks-workload","vlan_id":196},
  {"name":"vlan197-vks-virtualserver","vlan_id":197}
]'

# Protect saved output.
umask 077

# Locate this script independently of the working directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Select the local date for this run.
DATE=$(date +%Y-%m-%d)

# Save output directly in the daily directory.
OUTPUT_DIR=${SCRIPT_DIR}/output-${DATE}
REPORT_FILE=${OUTPUT_DIR}/02-delete-distributed-port-groups.txt
RESULT_FILE=${OUTPUT_DIR}/02-delete-distributed-port-groups.json

# Accept the existing read-only status option.
case "$#:$*" in
    '0:') MODE=delete ;;
    '1:--status') MODE=status ;;
    *) echo 'Usage: ./02-delete-distributed-port-groups.sh [--status]' >&2; exit 2 ;;
esac

# Create the private daily output directory.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Capture terminal output and errors.
{
# Clear the previous result before this attempt.
printf '[]\n' > "${RESULT_FILE}"

# Select the version-matched API.
BASE_URL=https://${VCENTER}/sdk/vim25/${API_RELEASE}

# Set request limits and preserve literal brackets in view IDs.
CURL_OPTIONS=(--fail-with-body --silent --show-error --globoff
    --connect-timeout "${CONNECT_TIMEOUT}" --max-time "${REQUEST_TIMEOUT}")

# Preserve the configured TLS policy.
if [ "${VC_INSECURE}" = true ]; then
    # Accept the lab certificate.
    CURL_OPTIONS+=(--insecure)
fi

# Use a configured CA bundle.
if [ -n "${VC_CA_BUNDLE}" ]; then
    # Add the trusted CA bundle.
    CURL_OPTIONS+=(--cacert "${VC_CA_BUNDLE}")
fi

# Discover the service managers and inventory root.
SERVICE=$(curl "${CURL_OPTIONS[@]}" -X POST \
    ${BASE_URL}/ServiceInstance/ServiceInstance/RetrieveServiceContent)

# Resolve the session manager.
SESSION_MANAGER=$(jq -er '.sessionManager | select(.type=="SessionManager") | .value | select(type=="string" and length>0)' <<< "${SERVICE}")

# Resolve the view manager.
VIEW_MANAGER=$(jq -er '.viewManager | select(.type=="ViewManager") | .value | select(type=="string" and length>0)' <<< "${SERVICE}")

# Resolve the root folder.
ROOT_FOLDER=$(jq -ec '.rootFolder | select(.type=="Folder" and (.value|type=="string" and length>0))' <<< "${SERVICE}")

# Build the login request in memory.
LOGIN=$(jq -n --arg user "${VC_USER}" --arg password "${VC_PASS}" '{userName:$user,password:$password}')

# Log in without saving credentials or displaying the session token.
LOGIN_HEADERS=$(curl "${CURL_OPTIONS[@]/--fail-with-body/--fail}" -X POST \
    ${BASE_URL}/SessionManager/${SESSION_MANAGER}/Login \
    -H 'Content-Type: application/json' --data-binary @- -D - -o /dev/null <<< "${LOGIN}")

# Extract the session token from the response headers.
SESSION_ID=$(awk 'tolower($1)=="vmware-api-session-id:" {gsub("\r","",$2); print $2}' <<< "${LOGIN_HEADERS}")

# Require one nonempty session token.
SESSION_ID=$(jq -ern --arg token "${SESSION_ID}" '$token | select(length>0 and (contains("\n")|not))')

# Release the login payload and response headers.
unset LOGIN LOGIN_HEADERS

# Authenticate subsequent requests.
CURL_OPTIONS+=(-H "vmware-api-session-id: ${SESSION_ID}" -H 'Content-Type: application/json')

# Build the distributed-switch inventory request.
VIEW_PAYLOAD=$(jq -n --argjson root "${ROOT_FOLDER}" '{container:$root,type:["DistributedVirtualSwitch"],recursive:true}')

# Create a temporary inventory view.
VIEW_ID=$(curl "${CURL_OPTIONS[@]}" -X POST \
    ${BASE_URL}/ViewManager/${VIEW_MANAGER}/CreateContainerView --data "${VIEW_PAYLOAD}" |
    jq -er 'select(.type=="ContainerView") | .value | select(type=="string" and length>0)')

# Read every switch reference in the view.
SWITCHES=$(curl "${CURL_OPTIONS[@]}" "${BASE_URL}/ContainerView/${VIEW_ID}/view" |
    jq -er '(. // []) | map(.value) | join("\n")')

# Initialize exact-name matches.
MATCHES='[]'

# Resolve the name of every visible switch.
while IFS= read -r ID; do
    # Skip an empty inventory.
    [ -n "${ID}" ] || continue

    # Read this switch's name.
    NAME=$(curl "${CURL_OPTIONS[@]}" ${BASE_URL}/DistributedVirtualSwitch/${ID}/name | jq -er '.')

    # Retain exact configured-name matches.
    MATCHES=$(jq -cn --argjson matches "${MATCHES}" --arg name "${NAME}" \
        --arg wanted "${VDS_NAME}" --arg id "${ID}" \
        '$matches + (if $name==$wanted then [$id] else [] end)')
done <<< "${SWITCHES}"

# Require exactly one matching switch before writing infrastructure.
VDS_ID=$(jq -er 'if length==1 then .[0] else error("Expected exactly one matching distributed switch") end' <<< "${MATCHES}")

# Release the view after switch discovery.
curl "${CURL_OPTIONS[@]}" -X POST "${BASE_URL}/ContainerView/${VIEW_ID}/DestroyView"

# Inspect all targets before changes and read back the final configuration.
for PHASE in before after; do
    # Read this switch's port group references.
    REFERENCES=$(curl "${CURL_OPTIONS[@]}" ${BASE_URL}/DistributedVirtualSwitch/${VDS_ID}/portgroup |
        jq -er '(. // []) | map(.value) | join("\n")')

    # Initialize the current inventory.
    INVENTORY='[]'

    # Read each port group's configuration.
    while IFS= read -r ID; do
        # Skip an empty inventory.
        [ -n "${ID}" ] || continue

        # Read the full configuration.
        CONFIG=$(curl "${CURL_OPTIONS[@]}" ${BASE_URL}/DistributedVirtualPortgroup/${ID}/config)

        # Associate the managed object ID with its configuration.
        INVENTORY=$(jq -cn --argjson items "${INVENTORY}" --argjson config "${CONFIG}" \
            --arg id "${ID}" '$items + [$config + {object_id:$id}]')
    done <<< "${REFERENCES}"

    # Check exact names, parent switch, VLAN, static binding and elastic allocation.
    CHECKS=$(jq -n --argjson actual "${INVENTORY}" --argjson desired "${PORT_GROUPS}" --arg dvs "${VDS_ID}" '
        $desired | map(. as $want | [$actual[] | select(.name==$want.name)] as $found |
        {name:$want.name,vlan_id:$want.vlan_id,observed:$found,
         status:(if ($found|length)==0 then "MISSING"
           elif ($found|length)!=1 then "CONFLICT"
           elif ($found[0] | .distributedVirtualSwitch.value==$dvs and .type=="earlyBinding"
             and .autoExpand==true and .uplink!=true
             and .defaultPortConfig.vlan._typeName=="VmwareDistributedVirtualSwitchVlanIdSpec"
             and .defaultPortConfig.vlan.inherited==false
             and .defaultPortConfig.vlan.vlanId==$want.vlan_id) then "MATCH"
           else "CONFLICT" end)})')

    # Save the latest observations.
    jq '.' <<< "${CHECKS}" > "${RESULT_FILE}"

    # Display concise port group status.
    jq -r '.[] | "\(.name) : VLAN \(.vlan_id) : \(.status)"' <<< "${CHECKS}"

    # Finish final verification or the read-only status request.
    if [ "${PHASE}" = after ] || [ "${MODE}" = status ]; then
        # Record whether all groups have the required final state.
        STATUS=$(jq -r 'all(.[]; .status=="MISSING")' <<< "${CHECKS}")

        # End inspection without further writes.
        break
    fi

    # Reject conflicting existing settings before any changes.
    jq -e 'if any(.[]; .status=="CONFLICT") then error("Conflicting port group configuration") else true end' \
        <<< "${CHECKS}" >/dev/null

    # Resolve all deletion targets before checking VM usage.
    IDS=$(jq -r '.[] | select(.status=="MATCH") | .observed[0].object_id' <<< "${CHECKS}")

    # Check every target before the first deletion.
    while IFS= read -r ID; do
        # Skip an empty target list.
        [ -n "${ID}" ] || continue

        # Require an empty VM reference array.
        curl "${CURL_OPTIONS[@]}" ${BASE_URL}/DistributedVirtualPortgroup/${ID}/vm |
            jq -e 'if .==null or (type=="array" and length==0) then true else error("Port group has attached VMs or invalid usage data") end' >/dev/null
    done <<< "${IDS}"

    # Select only groups requiring this operation.
    TARGETS=$(jq -c '[.[] | select(.status=="MATCH")]' <<< "${CHECKS}")

    # Process each target without retrying mutations.
    while IFS= read -r TARGET; do
        # Skip an empty target list.
        [ -n "${TARGET}" ] || continue

        # Read the configured name.
        NAME=$(jq -r '.name' <<< "${TARGET}")

        # Read the port group ID resolved on the selected switch.
        ID=$(jq -er '.observed[0].object_id' <<< "${TARGET}")

        # Recheck VM usage immediately before deletion.
        curl "${CURL_OPTIONS[@]}" ${BASE_URL}/DistributedVirtualPortgroup/${ID}/vm |
            jq -e 'if .==null or (type=="array" and length==0) then true else error("Port group has attached VMs or invalid usage data") end' >/dev/null

        # Save the resolved bodyless deletion request.
        jq -n --arg name "${NAME}" --arg url "${BASE_URL}/DistributedVirtualPortgroup/${ID}/Destroy_Task" \
            '{name:$name,method:"POST",url:$url}' > "${OUTPUT_DIR}/02-delete-distributed-port-groups-${ID}-request.json"

        # Delete this exact port group and capture its task reference.
        TASK=$(curl "${CURL_OPTIONS[@]}" -X POST \
            ${BASE_URL}/DistributedVirtualPortgroup/${ID}/Destroy_Task)

        # Require the returned task reference.
        TASK_ID=$(jq -er 'select(.type=="Task") | .value | select(type=="string" and length>0)' <<< "${TASK}")

        # Display the submitted task.
        echo "${NAME} : ${TASK_ID}"

        # Set the task completion deadline.
        DEADLINE=$((SECONDS + WAIT_TIMEOUT))

        # Wait for task completion.
        while :; do
            # Read task status and fault details.
            TASK_INFO=$(curl "${CURL_OPTIONS[@]}" ${BASE_URL}/Task/${TASK_ID}/info)

            # Require a recognized task state.
            STATE=$(jq -er '.state | select(.=="queued" or .=="running" or .=="success" or .=="error")' <<< "${TASK_INFO}")

            # Finish on success or show task errors.
            case ${STATE} in
                success) break ;;
                error) jq '.error' <<< "${TASK_INFO}"; exit 1 ;;
            esac

            # Stop when the task wait expires.
            [ ${SECONDS} -lt ${DEADLINE} ] || exit 3

            # Wait before the next task query.
            sleep ${POLL_INTERVAL}
        done
    done <<< "$(jq -c '.[]' <<< "${TARGETS}")"
done

# End the vCenter session.
curl "${CURL_OPTIONS[@]}" -X POST ${BASE_URL}/SessionManager/${SESSION_MANAGER}/Logout

# Fail when status or read-back differs from the requested state.
[ "${STATUS}" = true ]

# Write the report and preserve pipeline failures.
} 2>&1 | tee "${REPORT_FILE}"
