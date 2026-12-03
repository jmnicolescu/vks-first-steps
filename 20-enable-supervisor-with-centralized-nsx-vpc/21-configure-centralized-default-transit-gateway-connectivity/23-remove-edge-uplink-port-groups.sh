#!/usr/bin/env bash
#--------------+--------------------------------------------------------------------+
# Script Name  | 23-remove-edge-uplink-port-groups.sh                               |
# Updated      | 2026-12-03                                                         |
# Version      | 1.10                                                               |
# VCF Version  | 9.1.1                                                              |
# Description  | Remove the two Edge uplink port groups after VM teardown.          |
#--------------+--------------------------------------------------------------------+

#--------------+--------------------------------------------------------------------+
# Requirement  | Details                                                            |
#--------------+--------------------------------------------------------------------+
# Runtime      | Bash 3.2+; curl 7.76+; jq 1.6+; sleep; tee.                        |
# Order        | Run 21, 22, 23, then 24. These scripts delete lab resources.       |
# Access       | vCenter System.View and DVPortgroup.Delete on the target objects.  |
# Prerequisite | Run 22 first; both port groups must have no attached VMs.          |
# Identity     | Resolve configured names; verify VDS and VM usage before deletion. |
# Completion   | Wait for Destroy_Task success; keep the VDS and host uplinks.      |
# TLS          | curl -k accepts the lab certificate.                               |
# Output       | Script-named TXT and JSON directly in output-YYYY-MM-DD/.          |
#--------------+--------------------------------------------------------------------+

# Stop on a failed command.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'
API_RELEASE=9.1.1.0
CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=120
TASK_TIMEOUT=300
POLL_INTERVAL=2
# Select the same VDS and Edge uplink networks as scripts 12 and 13.
VDS_INVENTORY_PATH=platformlab-dc01/network/platformlab-cl01-vds01
EDGE_UPLINK1_NETWORK_NAME=platformlab-cl01-vds01-pg-edge-uplink1
EDGE_UPLINK2_NETWORK_NAME=platformlab-cl01-vds01-pg-edge-uplink2

# Keep cleanup artifacts private.
umask 077

# Locate the script directory for consistent output placement.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Capture one local timestamp for the daily output directory.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Group this run with the other scripts from the same day.
DAILY_OUTPUT_DIR=${SCRIPT_DIR}/output-${RUN_TIMESTAMP:0:10}
OUTPUT_DIR=${DAILY_OUTPUT_DIR}

# Create or reuse the daily output directory.
mkdir -p -m 700 "${DAILY_OUTPUT_DIR}"

# Create or reuse the daily output directory.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Use the script name for the same-day terminal report.
REPORT_FILE=${OUTPUT_DIR}/23-remove-edge-uplink-port-groups.txt

# Capture standard output and errors while preserving the script exit status.
{

# Build the VI JSON API URL.
BASE_URL=https://${VCENTER}/sdk/vim25/${API_RELEASE}

# Discover the vCenter service references.
SERVICE_CONTENT=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    ${BASE_URL}/ServiceInstance/ServiceInstance/content)

# Resolve the session manager from service content.
SESSION_MANAGER_ID=$(jq -er '.sessionManager.value | select(type == "string" and length > 0)' <<< "${SERVICE_CONTENT}")

# Resolve the inventory search service from service content.
SEARCH_INDEX_ID=$(jq -er '.searchIndex.value | select(type == "string" and length > 0)' <<< "${SERVICE_CONTENT}")

# Build the login payload.
LOGIN_PAYLOAD=$(jq -n --arg user "${VC_USER}" --arg password "${VC_PASS}" \
    '{userName:$user,password:$password}')

# Open a vCenter session.
LOGIN_HEADERS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -D - -o /dev/null -X POST ${BASE_URL}/SessionManager/${SESSION_MANAGER_ID}/Login \
    -H 'Content-Type: application/json' -d "${LOGIN_PAYLOAD}")

# Extract the session token.
SESSION_ID=$(awk 'tolower($1) == "vmware-api-session-id:" {gsub("\r", "", $2); print $2}' <<< "${LOGIN_HEADERS}")

# Look up the configured VDS inventory path.
VDS_LOOKUP=$(jq -n --arg path "${VDS_INVENTORY_PATH}" '{inventoryPath:$path}')

# Resolve the VDS managed-object reference.
VDS_REFERENCE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${SESSION_ID}" -X POST ${BASE_URL}/SearchIndex/${SEARCH_INDEX_ID}/FindByInventoryPath \
    -H 'Content-Type: application/json' -d "${VDS_LOOKUP}")

# Require an existing distributed switch at the selected location.
VDS_ID=$(jq -er 'select(.type == "DistributedVirtualSwitch" or .type == "VmwareDistributedVirtualSwitch") |
    .value | select(type == "string" and length > 0)' <<< "${VDS_REFERENCE}")

# Read the port groups belonging to this VDS.
PORTGROUP_REFERENCES=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${SESSION_ID}" ${BASE_URL}/DistributedVirtualSwitch/${VDS_ID}/portgroup)

# Require a valid complete port-group reference list.
jq -e 'type == "array" and all(.[]; .type == "DistributedVirtualPortgroup" and (.value | type) == "string")' \
    <<< "${PORTGROUP_REFERENCES}" >/dev/null

# Start the name-to-ID inventory.
PORTGROUP_INVENTORY='[]'

# Read configuration names for all port groups on the selected switch.
while IFS= read -r ID; do
    # Read one port-group configuration.
    CONFIG=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${SESSION_ID}" ${BASE_URL}/DistributedVirtualPortgroup/${ID}/config)

    # Keep the discovered ID and name for exact target selection.
    PORTGROUP_INVENTORY=$(jq -n --argjson inventory "${PORTGROUP_INVENTORY}" --arg id "${ID}" --argjson config "${CONFIG}" \
        '$inventory + [{id:$id,name:$config.name}]')
done < <(jq -r '.[].value' <<< "${PORTGROUP_REFERENCES}")

# Select each configured name once; an absent name is an already completed removal.
PORTGROUPS=$(jq -e --arg first "${EDGE_UPLINK1_NETWORK_NAME}" --arg second "${EDGE_UPLINK2_NETWORK_NAME}" '
    . as $inventory | if $first == $second then error("Uplink names must differ") else
    [$first,$second] | map(. as $name | [$inventory[] | select(.name == $name)] |
      if length > 1 then error("Ambiguous port-group name: " + $name) else .[] end) end' <<< "${PORTGROUP_INVENTORY}")

# Save the resolved deletion plan without inventing a request payload.
jq '[.[] | {method:"POST",path:("/DistributedVirtualPortgroup/" + .id + "/Destroy_Task"),name}]' \
    <<< "${PORTGROUPS}" > "${OUTPUT_DIR}/23-remove-edge-uplink-port-groups-delete-targets.json"

# Initialize the cleanup status and validated targets.
FAILED=0
TARGETS=''

# Validate both identities and VM usage before submitting any deletion.
while IFS=$'\t' read -r ID NAME; do
    # Read the port-group configuration, retaining errors for inspection.
    RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${SESSION_ID}" \
        ${BASE_URL}/DistributedVirtualPortgroup/${ID}/config --write-out '\n%{http_code}')

    # Extract the configuration and status.
    BODY=${RESPONSE%$'\n'*}
    HTTP_STATUS=${RESPONSE##*$'\n'}

    # Treat only a typed missing-object fault as an already completed removal.
    if jq -e '.. | objects | select(._typeName? == "ManagedObjectNotFound")' <<< "${BODY}" > /dev/null; then
        # Report the already absent target.
        echo "Already absent: ${ID} (${NAME})"
        # Continue validating the other target.
        continue
    fi

    # Require the configured name and VDS for the discovered object ID.
    if [ "${HTTP_STATUS}" != 200 ] || ! jq -e --arg name "${NAME}" --arg vds "${VDS_ID}" \
        '.name == $name and .distributedVirtualSwitch.value == $vds' <<< "${BODY}" > /dev/null; then
        # Display the identity mismatch or request failure.
        printf 'Port-group identity not verified: %s\n%s\n' "${ID}" "${RESPONSE}"
        # Stop without deleting either target.
        FAILED=1
        # Leave the preflight loop for logout.
        break
    fi

    # Read all VM references on the port group.
    VMS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${SESSION_ID}" \
        ${BASE_URL}/DistributedVirtualPortgroup/${ID}/vm)

    # Require an empty VM list before removing a network.
    if ! jq -e 'type == "array" and length == 0' <<< "${VMS}" > /dev/null; then
        # Display the consumers that prevent cleanup.
        printf 'Port group still has VM users: %s\n%s\n' "${NAME}" "${VMS}"
        # Stop before submitting any deletion.
        FAILED=1
        # Leave the preflight loop for logout.
        break
    fi

    # Record the fully validated target.
    TARGETS="${TARGETS} ${ID}"
done < <(jq -r '.[] | [.id,.name] | @tsv' <<< "${PORTGROUPS}")

# Delete only after both port groups have passed preflight.
if [ ${FAILED} -eq 0 ]; then
    # Process each existing, validated target.
    for ID in ${TARGETS}; do
        # Submit the port-group destroy task.
        TASK=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -H "vmware-api-session-id: ${SESSION_ID}" -X POST \
            ${BASE_URL}/DistributedVirtualPortgroup/${ID}/Destroy_Task)

        # Extract the task identifier.
        TASK_ID=$(jq -er 'select(.type == "Task") | .value' <<< "${TASK}")

        # Set a bounded task deadline.
        DEADLINE=$((SECONDS + TASK_TIMEOUT))

        # Wait for the asynchronous deletion task.
        while :; do
            # Read the current task state.
            INFO=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
                -H "vmware-api-session-id: ${SESSION_ID}" ${BASE_URL}/Task/${TASK_ID}/info)

            # Extract the task state.
            STATE=$(jq -r '.state' <<< "${INFO}")

            # Finish on task success.
            if [ "${STATE}" = success ]; then
                # Report the confirmed deletion.
                echo "Deleted ${ID}: task ${TASK_ID} succeeded."
                # Proceed to the next target.
                break
            fi

            # Stop on a task fault, unexpected state or timeout.
            if { [ "${STATE}" != running ] && [ "${STATE}" != queued ]; } || [ ${SECONDS} -ge ${DEADLINE} ]; then
                # Display the task fault or unfinished state.
                jq '{state,error}' <<< "${INFO}"
                # Preserve later targets for diagnosis.
                FAILED=1
                # Leave the task wait.
                break
            fi

            # Allow the deletion task to progress.
            sleep ${POLL_INTERVAL}
        done

        # Stop further deletions after a failed or unfinished task.
        if [ ${FAILED} -ne 0 ]; then
            # Leave the target loop.
            break
        fi
    done
fi

# Close the vCenter session.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${SESSION_ID}" -X POST ${BASE_URL}/SessionManager/${SESSION_MANAGER_ID}/Logout

# Return success only for completed or already absent targets.
exit ${FAILED}

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
