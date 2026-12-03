#!/usr/bin/env bash
#---------------+----------------------------------------------------------------------+
# Script Name   | 12-create-edge-uplink-port-groups.sh                                 |
# Updated       | 2026-12-03                                                           |
# Version       | 1.11                                                                 |
# VCF Version   | 9.1.1                                                                |
# Description   | Create two Edge trunk port groups and print their network IDs.       |
#---------------+----------------------------------------------------------------------+

#---------------+----------------------------------------------------------------------+
# Requirement   | Details                                                              |
#---------------+----------------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS/Linux; curl, jq 1.6+, awk and sleep; tee.         |
# Access        | vCenter HTTPS TCP 443; System.View and DVPortgroup.Create.           |
# Configuration | Configured credentials and VDS inventory path; VDS ID is discovered. |
# Network       | VDS and physical network MTU 9000; VLANs 204 and 206 allowed.        |
# Uplinks       | Configured uplink names must exist on the selected VDS.              |
# Port groups   | Static binding, eight initial ports, automatic expansion.            |
# Effect        | Creates two new trunk port groups; no VDS or host-NIC changes.       |
# Completion    | Waits up to TASK_TIMEOUT for tasks before printing network IDs.      |
# Reruns        | Creation only; existing names cause task failure. Inspect output.    |
# Next step     | Script 13 resolves these port groups by their configured names.      |
# TLS           | curl -k accepts the lab certificate.                                 |
# Output        | Script-named TXT and JSON directly in output-YYYY-MM-DD/.            |
#---------------+----------------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'
API_RELEASE=9.1.1.0

CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=120
TASK_TIMEOUT=180
POLL_INTERVAL=2

# platformlab-cl01-vds01: uplink0 maps to vmnic2; uplink1 maps to vmnic3.
VDS_INVENTORY_PATH=platformlab-dc01/network/platformlab-cl01-vds01
PORTGROUP1_NAME=platformlab-cl01-vds01-pg-edge-uplink1
PORTGROUP2_NAME=platformlab-cl01-vds01-pg-edge-uplink2
UPLINK1=uplink0
UPLINK2=uplink1
TEP_VLAN=204
EXTERNAL_VLAN=206
PORT_COUNT=8

# Keep saved request payloads private, including Edge and BGP credentials.
umask 077

# Locate this script so output does not depend on the current working directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Timestamp this run using local time.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Group all runs from the same local date under one daily output directory.
DAILY_OUTPUT_DIR=${SCRIPT_DIR}/output-${RUN_TIMESTAMP:0:10}

# Create or reuse the shared daily directory.
mkdir -p -m 700 "${DAILY_OUTPUT_DIR}"

# Save this script's files directly in the daily directory.
OUTPUT_DIR=${DAILY_OUTPUT_DIR}

# Create or reuse the daily output directory.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Use the script name for the same-day terminal report.
REPORT_FILE=${OUTPUT_DIR}/12-create-edge-uplink-port-groups.txt

# Capture standard output and errors while preserving the script exit status.
{

# Select the manifest used by script 15.
MANIFEST_FILE=${OUTPUT_DIR}/12-create-edge-uplink-port-groups-payloads.json

# Record targets and mark this capture incomplete until all requests succeed.
MANIFEST=$(jq -n --arg script "12-create-edge-uplink-port-groups.sh" --arg created "${RUN_TIMESTAMP}" --arg vcenter "${VCENTER}" --arg api_release "${API_RELEASE}" \
    '{schema_version: 1, script: $script, created: $created, complete: false,
      targets: {vcenter: $vcenter, api_release: $api_release}, context: {}, requests: []}')

# Save the initial manifest before any infrastructure request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Build the VI JSON API base URL.
BASE_URL=https://${VCENTER}/sdk/vim25/${API_RELEASE}

# Discover the vCenter service references.
SERVICE_CONTENT=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    ${BASE_URL}/ServiceInstance/ServiceInstance/content)

# Resolve the session manager from service content.
SESSION_MANAGER_ID=$(jq -er '.sessionManager.value | select(type == "string" and length > 0)' <<< "${SERVICE_CONTENT}")

# Resolve the inventory search service from service content.
SEARCH_INDEX_ID=$(jq -er '.searchIndex.value | select(type == "string" and length > 0)' <<< "${SERVICE_CONTENT}")

# Build the vCenter login payload.
LOGIN_PAYLOAD=$(jq -n --arg user "${VC_USER}" --arg password "${VC_PASS}" \
    '{userName: $user, password: $password}')

# Display the login payload with its password redacted.
jq '.password = "***"' <<< "${LOGIN_PAYLOAD}"

# Open a VI JSON API session and capture its response headers.
LOGIN_HEADERS=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -D - -o /dev/null -X POST ${BASE_URL}/SessionManager/${SESSION_MANAGER_ID}/Login \
    -H 'Content-Type: application/json' -d "${LOGIN_PAYLOAD}")

# Extract the vCenter session token.
SESSION_ID=$(awk 'tolower($1) == "vmware-api-session-id:" {gsub("\r", "", $2); print $2}' <<< "${LOGIN_HEADERS}")

# Build the exact inventory-path lookup for the configured VDS.
VDS_LOOKUP=$(jq -n --arg path "${VDS_INVENTORY_PATH}" '{inventoryPath: $path}')

# Resolve the VDS through its inventory location rather than a saved managed-object ID.
VDS_REFERENCE=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${SESSION_ID}" -X POST ${BASE_URL}/SearchIndex/${SEARCH_INDEX_ID}/FindByInventoryPath \
    -H 'Content-Type: application/json' -d "${VDS_LOOKUP}")

# Require a distributed switch at the selected inventory path.
VDS_ID=$(jq -er 'select(.type == "DistributedVirtualSwitch" or .type == "VmwareDistributedVirtualSwitch") |
    .value | select(type == "string" and length > 0)' <<< "${VDS_REFERENCE}")

# Read the selected switch's configured uplink names.
VDS_CONFIG=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${SESSION_ID}" ${BASE_URL}/DistributedVirtualSwitch/${VDS_ID}/config)

# Require both configured uplink selectors to exist on this VDS.
jq -e --arg first "${UPLINK1}" --arg second "${UPLINK2}" '
    .uplinkPortPolicy.uplinkPortName as $names |
    $first != $second and ($names | index($first) != null) and ($names | index($second) != null)' \
    <<< "${VDS_CONFIG}" >/dev/null

# Save the resolved VDS identity and session service used by this deployment.
MANIFEST=$(jq --arg vds "${VDS_ID}" --arg session_manager "${SESSION_MANAGER_ID}" \
    --argjson config "${VDS_CONFIG}" \
    '.context = {vds_id: $vds, vds_name: $config.name, session_manager_id: $session_manager}' <<< "${MANIFEST}")

# Build the first trunk with the configured active and standby uplinks.
PORTGROUP1_PAYLOAD=$(jq -n --arg name ${PORTGROUP1_NAME} --arg active ${UPLINK1} --arg standby ${UPLINK2} \
    --argjson tep ${TEP_VLAN} --argjson external ${EXTERNAL_VLAN} --argjson ports ${PORT_COUNT} \
    '{spec: {_typeName: "DVPortgroupConfigSpec", name: $name, type: "earlyBinding",
      numPorts: $ports, autoExpand: true,
      defaultPortConfig: {_typeName: "VMwareDVSPortSetting",
        vlan: {_typeName: "VmwareDistributedVirtualSwitchTrunkVlanSpec", inherited: false,
          vlanId: [{_typeName: "NumericRange", start: $tep, end: $tep},
                   {_typeName: "NumericRange", start: $external, end: $external}]},
        uplinkTeamingPolicy: {_typeName: "VmwareUplinkPortTeamingPolicy", inherited: false,
          policy: {_typeName: "StringPolicy", inherited: false, value: "failover_explicit"},
          notifySwitches: {_typeName: "BoolPolicy", inherited: false, value: true},
          rollingOrder: {_typeName: "BoolPolicy", inherited: false, value: false},
          uplinkPortOrder: {_typeName: "VMwareUplinkPortOrderPolicy", inherited: false,
            activeUplinkPort: [$active], standbyUplinkPort: [$standby]}}}}}')

# Build the second trunk with the opposite active and standby uplinks.
PORTGROUP2_PAYLOAD=$(jq --arg name ${PORTGROUP2_NAME} --arg active ${UPLINK2} --arg standby ${UPLINK1} \
    '.spec.name = $name |
     .spec.defaultPortConfig.uplinkTeamingPolicy.uplinkPortOrder.activeUplinkPort = [$active] |
     .spec.defaultPortConfig.uplinkTeamingPolicy.uplinkPortOrder.standbyUplinkPort = [$standby]' \
    <<< "${PORTGROUP1_PAYLOAD}")

# Display the first port-group payload.
jq . <<< "${PORTGROUP1_PAYLOAD}"

# Submit creation of the first Edge trunk port group.
# Save the exact PORTGROUP1_PAYLOAD request before submitting it.
PORTGROUP1_PAYLOAD_FILE=${OUTPUT_DIR}/12-create-edge-uplink-port-groups-portgroup1-payload.json

# Write the configuration payload as JSON.
jq . <<< "${PORTGROUP1_PAYLOAD}" > "${PORTGROUP1_PAYLOAD_FILE}"

# Record the request target and payload filename for script 15.
MANIFEST=$(jq --arg name "12 PORTGROUP1_PAYLOAD" --arg file "12-create-edge-uplink-port-groups-portgroup1-payload.json" \
    --arg service "vcenter" --arg request_path "/DistributedVirtualSwitch/${VDS_ID}/CreateDVPortgroup_Task" --arg path "" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Persist the manifest before the request, including failed attempts.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Submit the saved configuration payload.
TASK1_RESPONSE=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${SESSION_ID}" -X POST \
    ${BASE_URL}/DistributedVirtualSwitch/${VDS_ID}/CreateDVPortgroup_Task \
    -H 'Content-Type: application/json' --data-binary @"${PORTGROUP1_PAYLOAD_FILE}")

# Extract the first creation task ID.
TASK1_ID=$(jq -r '.value' <<< "${TASK1_RESPONSE}")

# Display the second port-group payload.
jq . <<< "${PORTGROUP2_PAYLOAD}"

# Submit creation of the second Edge trunk port group.
# Save the exact PORTGROUP2_PAYLOAD request before submitting it.
PORTGROUP2_PAYLOAD_FILE=${OUTPUT_DIR}/12-create-edge-uplink-port-groups-portgroup2-payload.json

# Write the configuration payload as JSON.
jq . <<< "${PORTGROUP2_PAYLOAD}" > "${PORTGROUP2_PAYLOAD_FILE}"

# Record the request target and payload filename for script 15.
MANIFEST=$(jq --arg name "12 PORTGROUP2_PAYLOAD" --arg file "12-create-edge-uplink-port-groups-portgroup2-payload.json" \
    --arg service "vcenter" --arg request_path "/DistributedVirtualSwitch/${VDS_ID}/CreateDVPortgroup_Task" --arg path "" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Persist the manifest before the request, including failed attempts.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Submit the saved configuration payload.
TASK2_RESPONSE=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${SESSION_ID}" -X POST \
    ${BASE_URL}/DistributedVirtualSwitch/${VDS_ID}/CreateDVPortgroup_Task \
    -H 'Content-Type: application/json' --data-binary @"${PORTGROUP2_PAYLOAD_FILE}")

# Extract the second creation task ID.
TASK2_ID=$(jq -r '.value' <<< "${TASK2_RESPONSE}")

# Set the deadline for obtaining the new port-group IDs.
TASK_DEADLINE=$((SECONDS + TASK_TIMEOUT))

# Read the first creation task.
TASK1_INFO=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${SESSION_ID}" ${BASE_URL}/Task/${TASK1_ID}/info)

# Read the second creation task.
TASK2_INFO=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${SESSION_ID}" ${BASE_URL}/Task/${TASK2_ID}/info)

# Combine the task results for the bounded completion wait.
TASKS=$(jq -n --argjson first "${TASK1_INFO}" --argjson second "${TASK2_INFO}" '[$first, $second]')

# Wait for both creation tasks because their results contain the required network IDs.
while jq -e 'any(.[]; .state == "queued" or .state == "running")' <<< "${TASKS}" >/dev/null && (( SECONDS < TASK_DEADLINE )); do
    # Allow vCenter to finish the asynchronous port-group creation.
    sleep ${POLL_INTERVAL}

    # Refresh the first creation task.
    TASK1_INFO=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${SESSION_ID}" ${BASE_URL}/Task/${TASK1_ID}/info)

    # Refresh the second creation task.
    TASK2_INFO=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${SESSION_ID}" ${BASE_URL}/Task/${TASK2_ID}/info)

    # Combine the refreshed task results.
    TASKS=$(jq -n --argjson first "${TASK1_INFO}" --argjson second "${TASK2_INFO}" '[$first, $second]')
done

# Close the vCenter API session.
curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${SESSION_ID}" -X POST ${BASE_URL}/SessionManager/${SESSION_MANAGER_ID}/Logout

# Display task outcomes, including any vCenter fault or unfinished task.
jq '.[] | {task: .task.value, state, result, error}' <<< "${TASKS}"

# Require both tasks to succeed before reporting usable network IDs.
jq -e 'all(.[]; .state == "success" and .result.type == "DistributedVirtualPortgroup")' \
    <<< "${TASKS}" >/dev/null

# Extract the network ID for fp-eth0.
EDGE_UPLINK1_NETWORK_ID=$(jq -er '.[0].result.value' <<< "${TASKS}")

# Extract the network ID for fp-eth1.
EDGE_UPLINK2_NETWORK_ID=$(jq -er '.[1].result.value' <<< "${TASKS}")

# Print the created network IDs for reference; script 13 resolves them by name.
printf 'EDGE_UPLINK1_NETWORK_ID=%s\nEDGE_UPLINK2_NETWORK_ID=%s\n' \
    ${EDGE_UPLINK1_NETWORK_ID} ${EDGE_UPLINK2_NETWORK_ID}

# Bind saved creation requests to their resulting port-group configuration paths.
MANIFEST=$(jq --arg first "${EDGE_UPLINK1_NETWORK_ID}" --arg second "${EDGE_UPLINK2_NETWORK_ID}" '
    .requests[0].path = ("/DistributedVirtualPortgroup/" + $first + "/config") |
    .requests[1].path = ("/DistributedVirtualPortgroup/" + $second + "/config")' <<< "${MANIFEST}")

# Mark the payload set complete only after the script's API and task checks succeed.
MANIFEST=$(jq '.complete = true' <<< "${MANIFEST}")

# Save the completed manifest for the read-only audit.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Print the saved payload manifest location.
printf 'Saved payload manifest: %s\n' "${MANIFEST_FILE}"

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
