#!/usr/bin/env bash
#-------------+-------------------------------------------------------------------------------------------+
# Script Name | 12-delete-supervisor-zone.sh                                                              |
# Updated     | 2026-12-03                                                                                |
# Version     | 1.11                                                                                      |
# VCF Version | 9.1.1                                                                                     |
# Description | Remove the cluster association, then delete the empty zone.                               |
#-------------+-------------------------------------------------------------------------------------------+

#-------------+-------------------------------------------------------------------------------------------+
# Requirement | Details                                                                                   |
#-------------+-------------------------------------------------------------------------------------------+
# Runtime     | Bash 3.2+, curl 7.76+, jq 1.6+ and tee; macOS or Linux.                                   |
# Access      | vCenter HTTPS 443; System.Read, Namespaces.Manage, Zone.Manage and Zone.ObjectAttachable. |
# Placement   | platformlab-cl01 in platformlab-dc01; zone lab-zone-01.                                   |
# Scope       | Requires completed Supervisor removal; never deletes a Supervisor.                        |
# TLS         | Accepts the lab certificate with curl -k.                                                 |
# Output      | Script-named TXT and JSON files directly in output-YYYY-MM-DD/.                           |
#-------------+-------------------------------------------------------------------------------------------+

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

DATACENTER_NAME=platformlab-dc01
CLUSTER_NAME=platformlab-cl01
ZONE_NAME=lab-zone-01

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
REPORT_FILE=${OUTPUT_DIR}/12-delete-supervisor-zone.txt

# Capture standard output and errors while preserving the script exit status.
{

# Create the vCenter API session.
SESSION=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${VC_USER}:${VC_PASS}" -X POST https://${VCENTER}/api/session)

# Extract the session token.
TOKEN=$(jq -er 'select(type == "string" and length > 0)' <<< "${SESSION}")

# Read datacenter inventory separately so curl failures remain visible.
DATACENTERS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" https://${VCENTER}/api/vcenter/datacenter)

# Resolve the unique configured datacenter.
DATACENTER_ID=$(jq -er --arg name "${DATACENTER_NAME}" \
    '[.[] | select(.name == $name)] | select(length == 1) | .[0].datacenter | select(type == "string" and length > 0)' <<< "${DATACENTERS}")

# Read clusters in the configured datacenter.
CLUSTERS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" --get https://${VCENTER}/api/vcenter/cluster \
    --data-urlencode "datacenters=${DATACENTER_ID}")

# Resolve the unique configured cluster.
CLUSTER_ID=$(jq -er --arg name "${CLUSTER_NAME}" \
    '[.[] | select(.name == $name)] | select(length == 1) | .[0].cluster | select(type == "string" and length > 0)' <<< "${CLUSTERS}")

# Find the configured zone before attempting creation.
ZONES=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" --get https://${VCENTER}/api/vcenter/consumption-domains/zones \
    --data-urlencode "zones=${ZONE_NAME}")

# Require exactly one matching zone; stop if missing or ambiguous.
ZONE_ID=$(jq -er --arg zone "${ZONE_NAME}" '
    [.items[] | select(.zone == $zone)] |
    if length == 1 then .[0].zone else error("Expected exactly one zone named " + $zone) end' <<< "${ZONES}")

# Encode the zone identifier for the association URL.
ZONE_URL_ID=$(jq -rn --arg zone "${ZONE_ID}" '$zone | @uri')

# Read the existing zone membership before changing it.
ZONE_CLUSTERS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" \
    https://${VCENTER}/api/vcenter/consumption-domains/zones/cluster/${ZONE_URL_ID}/associations)

# Reject a zone attached to another cluster or multiple clusters.
jq -e --arg cluster "${CLUSTER_ID}" '
    if type == "array" and (. == [] or . == [$cluster]) then true
    else error("Zone must be empty or attached only to cluster " + $cluster) end' <<< "${ZONE_CLUSTERS}" > /dev/null

# Read all Supervisors before removing zone dependencies.
SUPERVISORS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" \
    https://${VCENTER}/api/vcenter/namespace-management/supervisors/summaries)

# Extract Supervisor identifiers and reject an invalid inventory response.
SUPERVISOR_IDS=$(jq -er '
    if (.items | type) == "array" and all(.items[]; (.supervisor | type) == "string" and (.supervisor | length) > 0)
    then [.items[].supervisor | @uri] | join(" ") else error("Invalid Supervisor inventory") end' <<< "${SUPERVISORS}")

# Check each Supervisor topology for references to this zone or cluster.
for SUPERVISOR_ID in ${SUPERVISOR_IDS}; do
    # Read the placement of this Supervisor.
    TOPOLOGY=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${TOKEN}" \
        https://${VCENTER}/api/vcenter/namespace-management/supervisors/${SUPERVISOR_ID}/topology)

    # Stop until script 23 has completed removal of any dependent Supervisor.
    jq -e --arg zone "${ZONE_ID}" --arg cluster "${CLUSTER_ID}" '
        if type == "array" and all(.[]; .zone != $zone and (.clusters | type) == "array" and (.clusters | index($cluster) == null))
        then true else error("Supervisor still references this zone or cluster; complete Supervisor removal first") end' \
        <<< "${TOPOLOGY}" > /dev/null
done

# Remove only the configured cluster association when present.
if [ "$(jq length <<< "${ZONE_CLUSTERS}")" -gt 0 ]; then
    # Save the exact cluster membership selected for removal.
    jq . <<< "${ZONE_CLUSTERS}" > "${OUTPUT_DIR}/12-delete-supervisor-zone-association-payload.json"

    # Display the association removal payload.
    jq . <<< "${ZONE_CLUSTERS}"

    # Remove the cluster association and expose API error details.
    RESULT=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${TOKEN}" -H 'Content-Type: application/json' -X POST \
        "https://${VCENTER}/api/vcenter/consumption-domains/zones/cluster/${ZONE_URL_ID}/associations?action=remove" \
        --data-binary @"${OUTPUT_DIR}/12-delete-supervisor-zone-association-payload.json") || {
        # Show the captured error before stopping.
        printf '%s\n' "${RESULT}" >&2
        exit 1
    }

    # Reject unsuccessful or partial association removal.
    jq -e 'select(.success == true and .failed_clusters == {})' <<< "${RESULT}"
fi

# Read back membership before deleting the zone.
ZONE_CLUSTERS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" \
    https://${VCENTER}/api/vcenter/consumption-domains/zones/cluster/${ZONE_URL_ID}/associations)

# Stop if any cluster association remains.
jq -e 'select(. == [])' <<< "${ZONE_CLUSTERS}"

# Delete the empty zone; curl prints any API error body directly.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" -X DELETE \
    https://${VCENTER}/api/vcenter/consumption-domains/zones/${ZONE_URL_ID}

# Save the lookup response and HTTP status to verify actual absence.
STATUS=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" --output "${OUTPUT_DIR}/12-delete-supervisor-zone-zone-after.json" --write-out '%{http_code}' \
    https://${VCENTER}/api/vcenter/consumption-domains/zones/${ZONE_URL_ID})

# Require HTTP 404 rather than treating deletion acceptance as completion.
if [ "${STATUS}" != 404 ]; then
    # Show the unexpected response for diagnosis.
    cat "${OUTPUT_DIR}/12-delete-supervisor-zone-zone-after.json" >&2
    # Explain why deletion is not yet confirmed.
    echo "Zone absence not confirmed (HTTP ${STATUS}); inspect vCenter before retrying." >&2
    exit 1
fi

# Close the vCenter API session.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" -X DELETE https://${VCENTER}/api/session

# Report verified zone deletion.
echo "Zone ${ZONE_ID} deleted; absence verified (HTTP 404)."

# Write the terminal report and retain the operation exit status.
} 2>&1 | tee "${REPORT_FILE}"
