#!/usr/bin/env bash
#---------------+------------------------------------------------------------------+
# Script Name   | 11-create-vpc-ip-blocks.sh                                       |
# Updated       | 2026-12-03                                                       |
# Version       | 1.11                                                             |
# VCF Version   | 9.1.1                                                            |
# Description   | Create the external and private transit gateway IP blocks.       |
#---------------+------------------------------------------------------------------+

#---------------+------------------------------------------------------------------+
# Requirement   | Details                                                          |
#---------------+------------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS or Linux.                                     |
# Tools         | curl 7.76+ and jq 1.6+; tee.                                     |
# Target        | Configured NSX Manager.                                          |
# Access        | HTTPS TCP 443 to the configured NSX Manager.                     |
# Permissions   | NSX account with policy_ipam create/update privileges.           |
# Configuration | Keep configured credentials, block names and new CIDRs.          |
# TLS           | curl -k accepts the lab appliance certificate.                   |
# Effect        | Resolves existing block IDs by name; creates only missing names. |
# Output        | Script-named TXT and JSON directly in output-YYYY-MM-DD/.        |
#---------------+------------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'

CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=120

EXTERNAL_BLOCK_NAME=mgmt-vpc-external
EXTERNAL_BLOCK_CIDR=10.55.16.0/20
PRIVATE_BLOCK_NAME=mgmt-vpc-private-trgw
PRIVATE_BLOCK_CIDR=172.21.0.0/16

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
REPORT_FILE=${OUTPUT_DIR}/11-create-vpc-ip-blocks.txt

# Capture standard output and errors while preserving the script exit status.
{

# Select the manifest used by script 15.
MANIFEST_FILE=${OUTPUT_DIR}/11-create-vpc-ip-blocks-payloads.json

# Record targets and mark this capture incomplete until all requests succeed.
MANIFEST=$(jq -n --arg script "11-create-vpc-ip-blocks.sh" --arg created "${RUN_TIMESTAMP}" --arg nsx_manager "${NSX_MANAGER}" \
    '{schema_version: 1, script: $script, created: $created, complete: false,
      targets: {nsx_manager: $nsx_manager}, context: {}, requests: []}')

# Save the initial manifest before any infrastructure request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Collect all pages before resolving names to resource references.
INVENTORY='[]'

# Read each required inventory collection.
for INVENTORY_PATH in /policy/api/v1/infra/ip-blocks; do
    # Start at the first page.
    CURSOR=''

    # Follow the server cursor until the collection is complete.
    while :; do
        # Read one inventory page.
        PAGE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}${INVENTORY_PATH} \
            --data-urlencode "cursor=${CURSOR}")

        # Append active resources and reject malformed responses.
        INVENTORY=$(jq -en --argjson inventory "${INVENTORY}" --argjson page "${PAGE}" '
            if ($page.results | type) != "array" then error("Missing inventory results")
            else $inventory + [$page.results[] | select(.marked_for_delete != true)] end')

        # Read the next page cursor.
        NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

        # Finish when no next page remains.
        [ -n "${NEXT_CURSOR}" ] || break

        # Stop if pagination does not advance.
        [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

        # Advance to the next page.
        CURSOR=${NEXT_CURSOR}
    done
done

# Reuse the existing IpAddressBlock ID; use an API-safe name only for a new object.
EXTERNAL_BLOCK_ID=$(jq -er --arg name "${EXTERNAL_BLOCK_NAME}" '
    [.[] | select(.resource_type == "IpAddressBlock")] as $objects |
    [$objects[] | select(.display_name == $name)] |
    if length == 1 then .[0].id | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous IpAddressBlock: " + $name)
    elif any($objects[]; .id == $name) then error("ID belongs to a differently named object: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$")) then $name
    else error("New object name must use letters, digits, dot, underscore or hyphen") end' \
    <<< "${INVENTORY}")

# Reuse the existing IpAddressBlock ID; use an API-safe name only for a new object.
PRIVATE_BLOCK_ID=$(jq -er --arg name "${PRIVATE_BLOCK_NAME}" '
    [.[] | select(.resource_type == "IpAddressBlock")] as $objects |
    [$objects[] | select(.display_name == $name)] |
    if length == 1 then .[0].id | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous IpAddressBlock: " + $name)
    elif any($objects[]; .id == $name) then error("ID belongs to a differently named object: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$")) then $name
    else error("New object name must use letters, digits, dot, underscore or hyphen") end' \
    <<< "${INVENTORY}")

# Build the external IP address block payload.
EXTERNAL_PAYLOAD=$(jq -n --arg name "${EXTERNAL_BLOCK_NAME}" --arg cidr ${EXTERNAL_BLOCK_CIDR} \
    '{resource_type: "IpAddressBlock", display_name: $name, visibility: "EXTERNAL", cidrs: [$cidr]}')

# Display the external IP address block payload.
jq . <<< "${EXTERNAL_PAYLOAD}"

# Create or update the external IP address block.
# Save the exact EXTERNAL_PAYLOAD request before submitting it.
EXTERNAL_PAYLOAD_FILE=${OUTPUT_DIR}/11-create-vpc-ip-blocks-external-payload.json

# Write the configuration payload as JSON.
jq . <<< "${EXTERNAL_PAYLOAD}" > "${EXTERNAL_PAYLOAD_FILE}"

# Record the request target and payload filename for script 15.
MANIFEST=$(jq --arg name "11 EXTERNAL_PAYLOAD" --arg file "11-create-vpc-ip-blocks-external-payload.json" \
    --arg service "nsx" --arg request_path "/infra/ip-blocks/${EXTERNAL_BLOCK_ID}" --arg path "/infra/ip-blocks/${EXTERNAL_BLOCK_ID}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Persist the manifest before the request, including failed attempts.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Submit the saved configuration payload.
curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1/infra/ip-blocks/${EXTERNAL_BLOCK_ID} \
    -H 'Content-Type: application/json' --data-binary @"${EXTERNAL_PAYLOAD_FILE}"

# Build the private transit gateway IP address block payload.
PRIVATE_PAYLOAD=$(jq -n --arg name "${PRIVATE_BLOCK_NAME}" --arg cidr ${PRIVATE_BLOCK_CIDR} \
    '{resource_type: "IpAddressBlock", display_name: $name, visibility: "PRIVATE", cidrs: [$cidr]}')

# Display the private transit gateway IP address block payload.
jq . <<< "${PRIVATE_PAYLOAD}"

# Create or update the private transit gateway IP address block.
# Save the exact PRIVATE_PAYLOAD request before submitting it.
PRIVATE_PAYLOAD_FILE=${OUTPUT_DIR}/11-create-vpc-ip-blocks-private-payload.json

# Write the configuration payload as JSON.
jq . <<< "${PRIVATE_PAYLOAD}" > "${PRIVATE_PAYLOAD_FILE}"

# Record the request target and payload filename for script 15.
MANIFEST=$(jq --arg name "11 PRIVATE_PAYLOAD" --arg file "11-create-vpc-ip-blocks-private-payload.json" \
    --arg service "nsx" --arg request_path "/infra/ip-blocks/${PRIVATE_BLOCK_ID}" --arg path "/infra/ip-blocks/${PRIVATE_BLOCK_ID}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Persist the manifest before the request, including failed attempts.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Submit the saved configuration payload.
curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1/infra/ip-blocks/${PRIVATE_BLOCK_ID} \
    -H 'Content-Type: application/json' --data-binary @"${PRIVATE_PAYLOAD_FILE}"

# Report acceptance of both IP address block requests.
echo 'NSX accepted both IP address block requests.'

# Mark the payload set complete only after the script's API and task checks succeed.
MANIFEST=$(jq '.complete = true' <<< "${MANIFEST}")

# Save the completed manifest for the read-only audit.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Print the saved payload manifest location.
printf 'Saved payload manifest: %s\n' "${MANIFEST_FILE}"

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
