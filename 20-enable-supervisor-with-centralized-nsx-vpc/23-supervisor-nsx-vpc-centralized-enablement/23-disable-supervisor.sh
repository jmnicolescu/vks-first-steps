#!/usr/bin/env bash
#-------------+---------------------------------------------------------------------------------------+
# Script Name | 23-disable-supervisor.sh                                                              |
# Updated     | 2026-12-03                                                                            |
# Version     | 1.14                                                                                  |
# VCF Version | 9.1.1                                                                                 |
# Description | Disable lab-supervisor using the vCenter Supervisor deletion API.                     |
#-------------+---------------------------------------------------------------------------------------+

#-------------+---------------------------------------------------------------------------------------+
# Requirement | Details                                                                               |
#-------------+---------------------------------------------------------------------------------------+
# Runtime     | Bash 3.2+, curl 7.76+, jq 1.6+ and tee; macOS or Linux.                               |
# Access      | vCenter HTTPS 443; Namespaces.Manage and System.Read on Supervisor clusters.          |
# Target      | Exactly one Supervisor named lab-supervisor, enabled by script 21 or 22.              |
# Effect      | Deletes its control plane, namespaces, workloads and Supervisor configuration.        |
# Retained    | Preserves zone and cluster association; zone deletion belongs to script 12.           |
# Completion  | API acceptance only; removal is asynchronous. Monitor Supervisor Management.          |
# Reruns      | Stops before deletion if the name is absent or matches multiple Supervisors.          |
# TLS         | Accepts the lab certificate with curl -k.                                             |
# Output      | Script-named TXT and JSON files directly in output-YYYY-MM-DD/.                       |
#-------------+---------------------------------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if an operation or the report pipeline fails.
set -o pipefail

# Edit these connection settings for the target environment.
VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'

CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=120

SUPERVISOR_NAME=lab-supervisor

# Protect saved output files.
umask 077

# Resolve the script directory so output is independent of the working directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Get the local date for the shared output directory.
DATE=$(date +%Y-%m-%d)
OUTPUT_DIR=${SCRIPT_DIR}/output-${DATE}

# Create the private output directory.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Use the current script name for the same-day terminal report.
REPORT_FILE=${OUTPUT_DIR}/23-disable-supervisor.txt

# Capture standard output and errors while preserving the script exit status.
{

# Clear the previous deletion capture before resolving the current target.
printf 'null\n' > "${OUTPUT_DIR}/23-disable-supervisor-delete-request.json"

# Create the vCenter API session.
SESSION=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${VC_USER}:${VC_PASS}" -X POST https://${VCENTER}/api/session)

# Extract the session token.
TOKEN=$(jq -er 'select(type == "string" and length > 0)' <<< "${SESSION}")

# Read Supervisor inventory separately so curl failures remain visible.
SUPERVISORS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" \
    https://${VCENTER}/api/vcenter/namespace-management/supervisors/summaries)

# Resolve exactly one Supervisor by name; missing or duplicate matches stop the script.
TARGET=$(jq -e --arg name "${SUPERVISOR_NAME}" \
    '[.items[] | select(.info.name == $name)] |
    if length == 1 then .[0] else error("Expected exactly one Supervisor named " + $name) end' <<< "${SUPERVISORS}")

# Extract and URL-encode the selected Supervisor identifier.
SUPERVISOR_ID=$(jq -er '.supervisor | select(type == "string" and length > 0) | @uri' <<< "${TARGET}")

# Display the exact Supervisor selected for removal.
jq '{supervisor, name: .info.name, config_status: .info.config_status}' <<< "${TARGET}"

# Resolve the exact deletion URL.
DELETE_URL=https://${VCENTER}/api/vcenter/namespace-management/supervisors/${SUPERVISOR_ID}

# Save the DELETE request details; this API does not accept a JSON body.
jq -n --arg method DELETE --arg url "${DELETE_URL}" --arg name "${SUPERVISOR_NAME}" \
    '{method: $method, url: $url, supervisor_name: $name}' > "${OUTPUT_DIR}/23-disable-supervisor-delete-request.json"

# Delete this Supervisor and its namespaces/workloads; leave the zone and shared networking.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" -X DELETE \
    "${DELETE_URL}" \
    --write-out '\nHTTP %{http_code}\n'

# Close the vCenter API session.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" -X DELETE https://${VCENTER}/api/session

# Report acceptance without claiming removal has completed.
echo "Supervisor removal accepted: ${SUPERVISOR_NAME}. Removal is asynchronous; monitor Supervisor Management."

# Explain the separate zone lifecycle after Supervisor removal completes.
echo "Zone and cluster association retained. Use 12-delete-supervisor-zone.sh for zone deletion."

# Display the saved request directory.
echo "Saved requests: ${OUTPUT_DIR}"

# Write the terminal report and retain the operation exit status.
} 2>&1 | tee "${REPORT_FILE}"
