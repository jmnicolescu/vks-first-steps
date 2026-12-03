#!/usr/bin/env bash
#-------------+----------------------------------------------------------------------------------+
# Script Name | 11-create-supervisor-zone.sh                                                     |
# Updated     | 2026-12-03                                                                       |
# Version     | 1.8                                                                              |
# VCF Version | 9.1.1                                                                            |
# Description | Create or reuse the zone and associate its configured cluster.                   |
#-------------+----------------------------------------------------------------------------------+

#-------------+----------------------------------------------------------------------------------+
# Requirement | Details                                                                          |
#-------------+----------------------------------------------------------------------------------+
# Runtime     | Bash 3.2+, curl 7.76+, jq 1.6+ and tee; macOS or Linux.                          |
# Access      | vCenter HTTPS 443; System.Read, Zone.Manage and Zone.ObjectAttachable.           |
# Placement   | platformlab-cl01 in platformlab-dc01; zone lab-zone-01.                          |
# Scope       | Zone and cluster association only; does not enable Supervisor.                   |
# TLS         | Accepts the lab certificate with curl -k.                                        |
# Output      | Script-named TXT and JSON files directly in output-YYYY-MM-DD/.                  |
#-------------+----------------------------------------------------------------------------------+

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
ZONE_DESCRIPTION='Management lab Supervisor zone'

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
REPORT_FILE=${OUTPUT_DIR}/11-create-supervisor-zone.txt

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

# Resolve an existing zone, allowing creation only when there is no match.
ZONE_ID=$(jq -er --arg zone "${ZONE_NAME}" '
    [.items[] | select(.zone == $zone)] |
    if length == 0 then "" elif length == 1 then .[0].zone
    else error("Expected at most one zone named " + $zone) end' <<< "${ZONES}")

# Create only a missing zone; preserve an existing zone.
if [ -z "${ZONE_ID}" ]; then
    # Build the requested new zone configuration.
    ZONE_PAYLOAD=$(jq -n --arg zone ${ZONE_NAME} --arg description "${ZONE_DESCRIPTION}" \
        '{zone: $zone, description: $description}')

    # Display the zone creation payload.
    jq . <<< "${ZONE_PAYLOAD}"

    # Save the zone creation payload submitted below.
    jq . <<< "${ZONE_PAYLOAD}" > "${OUTPUT_DIR}/11-create-supervisor-zone-zone-payload.json"

    # Create the missing zone and display the response body if the request fails.
    ZONE_RESULT=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${TOKEN}" -H 'Content-Type: application/json' -X POST \
        https://${VCENTER}/api/vcenter/consumption-domains/zones \
        --data-binary @"${OUTPUT_DIR}/11-create-supervisor-zone-zone-payload.json") || {
        # Print the API error body captured by command substitution and stop.
        printf '%s\n' "${ZONE_RESULT}" >&2
        exit 1
    }

    # Use the zone identifier returned by vCenter for the association.
    ZONE_ID=$(jq -er 'select(type == "string" and length > 0)' <<< "${ZONE_RESULT}")
else
    # Show which existing zone will be checked for reuse.
    echo "Reusing zone: ${ZONE_ID}"
fi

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

# Attach only an empty zone; retain the matching existing association.
if [ "$(jq length <<< "${ZONE_CLUSTERS}")" -eq 0 ]; then
    # Build the cluster association request.
    ASSOCIATION_PAYLOAD=$(jq -n --arg cluster ${CLUSTER_ID} '[$cluster]')

    # Display the association payload.
    jq . <<< "${ASSOCIATION_PAYLOAD}"

    # Save the cluster association payload submitted below.
    jq . <<< "${ASSOCIATION_PAYLOAD}" > "${OUTPUT_DIR}/11-create-supervisor-zone-association-payload.json"

    # Attach the management cluster to the empty zone.
    ASSOCIATION=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${TOKEN}" -H 'Content-Type: application/json' -X POST \
        "https://${VCENTER}/api/vcenter/consumption-domains/zones/cluster/${ZONE_URL_ID}/associations?action=add" \
        --data-binary @"${OUTPUT_DIR}/11-create-supervisor-zone-association-payload.json") || {
        # Print the API error body captured by command substitution and stop.
        printf '%s\n' "${ASSOCIATION}" >&2
        exit 1
    }

    # Require successful association before verifying zone membership.
    jq -e 'select(.success == true)' <<< "${ASSOCIATION}"
else
    # Confirm the existing association selected for the association.
    echo "Zone ${ZONE_ID} is already attached to cluster ${CLUSTER_ID}."
fi

# Read back the zone membership after creation or reuse.
ZONE_CLUSTERS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" \
    https://${VCENTER}/api/vcenter/consumption-domains/zones/cluster/${ZONE_URL_ID}/associations)

# Require exactly the selected cluster before reporting completion.
jq -e --arg cluster "${CLUSTER_ID}" 'select(. == [$cluster])' <<< "${ZONE_CLUSTERS}"

# Close the vCenter API session.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" -X DELETE https://${VCENTER}/api/session

# Report verified zone membership.
echo "Zone ${ZONE_ID} is associated with cluster ${CLUSTER_NAME} (${CLUSTER_ID})."

# Write the terminal report and retain the operation exit status.
} 2>&1 | tee "${REPORT_FILE}"
