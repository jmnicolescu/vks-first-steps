#!/usr/bin/env bash
#---------------+--------------------------------------------------------------+
# Script Name   | 11-add-external-connection.sh                                |
# Updated       | 2026-12-03                                                   |
# Version       | 1.9                                                          |
# VCF Version   | 9.1.1                                                        |
# Description   | Create the VLAN connection and attach it to the default TGW. |
#---------------+--------------------------------------------------------------+

#---------------+--------------------------------------------------------------+
# Requirement   | Details                                                      |
#---------------+--------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS or Linux.                                 |
# Tools         | curl 7.76+, jq 1.6+, uuidgen, and tee.                       |
# Access        | HTTPS TCP 443 to NSX Manager; NSX policy write privileges.   |
# Configuration | Local NSX credentials and VLAN connection settings below.    |
# TLS           | curl -k accepts the lab appliance certificate.               |
# Effect        | Create missing connection and TGW attachment; verify both.   |
# Output        | Script-named TXT and JSON directly in output-YYYY-MM-DD/.    |
#---------------+--------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'

CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=120

CONNECTION_NAME='distributed-vlan-connection-208'
VLAN_ID=208
GATEWAY_CIDR=192.168.208.1/24
SUBNET_EXTENSION_CONNECTION=DISABLED

PROJECT_NAME=Default
TRANSIT_GATEWAY_NAME='Default Transit Gateway'

# Protect saved output files.
umask 077

# Locate the script independently of the working directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Select the local date for all output from this run.
DATE=$(date +%Y-%m-%d)

# Save all output directly in the shared daily directory.
OUTPUT_DIR=${SCRIPT_DIR}/output-${DATE}

# Create the private output directory.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Use the current script name for the same-day terminal report.
REPORT_FILE=${OUTPUT_DIR}/11-add-external-connection.txt

# Capture standard output and errors while preserving the script exit status.
{
# Resolve the default project and gateway before creating resources.
for KIND in orgs projects transit-gateways attachments; do
    # Select the collection below the discovered parent.
    case ${KIND} in
        orgs) COLLECTION=/orgs ;;
        projects) COLLECTION=${ORG_PATH}/projects ;;
        transit-gateways) COLLECTION=${PROJECT_PATH}/transit-gateways ;;
        attachments) COLLECTION=${TGW_PATH}/attachments ;;
    esac

    # Start complete inventory collection.
    ITEMS='[]'
    CURSOR=''

    # Read all pages before resolving a resource.
    while :; do
        # Read the next inventory page.
        PAGE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${COLLECTION} \
            --data-urlencode "cursor=${CURSOR}")

        # Append resources and reject malformed responses.
        ITEMS=$(jq -en --argjson items "${ITEMS}" --argjson page "${PAGE}" '
            if ($page.results|type)=="array" then $items+$page.results else error("Missing inventory results") end')

        # Read the next page cursor.
        NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

        # Finish after the last page.
        [ -n "${NEXT_CURSOR}" ] || break

        # Stop if pagination does not advance.
        [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

        # Advance to the next page.
        CURSOR=${NEXT_CURSOR}
    done

    # Resolve exact names and retain gateway attachments.
    case ${KIND} in
        orgs)
            # Require one active organization.
            ORG_PATH=$(jq -er '[.[]|select(.marked_for_delete!=true)]|select(length==1)|.[0].path' <<< "${ITEMS}")
            ;;
        projects)
            # Resolve the Default project.
            PROJECT_PATH=$(jq -er --arg name "${PROJECT_NAME}" '
                [.[]|select(.display_name==$name and .default==true and .marked_for_delete!=true)]|
                select(length==1)|.[0].path' <<< "${ITEMS}")
            ;;
        transit-gateways)
            # Resolve the Default Transit Gateway.
            TGW_PATH=$(jq -er --arg name "${TRANSIT_GATEWAY_NAME}" '
                [.[]|select(.display_name==$name and .is_default==true and .marked_for_delete!=true)]|
                select(length==1)|.[0].path' <<< "${ITEMS}")
            ;;
        attachments)
            # Retain existing attachments for exact connection-path matching.
            ATTACHMENTS=${ITEMS}
            ;;
    esac
done

# Collect active connections across all inventory pages.
INVENTORY='[]'
CURSOR=''

# Follow the inventory cursor until all connections have been read.
while :; do
    # Read the next page of distributed VLAN connections.
    PAGE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1/infra/distributed-vlan-connections \
        --data-urlencode "cursor=${CURSOR}")

    # Append active resources and reject malformed inventory.
    INVENTORY=$(jq -en --argjson inventory "${INVENTORY}" --argjson page "${PAGE}" '
        if ($page.results | type) != "array" then error("Missing inventory results")
        else $inventory + [$page.results[] | select(.marked_for_delete != true)] end')

    # Read the next cursor.
    NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

    # Finish after the last page.
    [ -n "${NEXT_CURSOR}" ] || break

    # Stop if pagination does not advance.
    [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

    # Advance to the next page.
    CURSOR=${NEXT_CURSOR}
done

# Find the exact name and reject duplicate names.
CONNECTION=$(jq -ec --arg name "${CONNECTION_NAME}" '
    [.[] | select(.display_name == $name)] |
    if length > 1 then error("Ambiguous distributed VLAN connection: " + $name)
    elif length == 1 then .[0] else {} end' <<< "${INVENTORY}")

# Create the connection only when the exact name is absent.
if [ "${CONNECTION}" = '{}' ]; then
    # Generate an API-safe ID for the new connection.
    CONNECTION_ID=$(uuidgen)

    # Build the requested distributed VLAN connection.
    PAYLOAD=$(jq -n --arg name "${CONNECTION_NAME}" --argjson vlan ${VLAN_ID} \
        --arg gateway ${GATEWAY_CIDR} --arg mode ${SUBNET_EXTENSION_CONNECTION} '
        {resource_type: "DistributedVlanConnection", display_name: $name,
         vlan_id: $vlan, gateway_addresses: [$gateway],
         subnet_extension_connection: $mode, associated_ip_block_paths: []}')

    # Create the missing connection.
    curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
        https://${NSX_MANAGER}/policy/api/v1/infra/distributed-vlan-connections/${CONNECTION_ID} \
        -H 'Content-Type: application/json' --data "${PAYLOAD}"

    # Read back the saved configuration.
    CONNECTION=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" \
        https://${NSX_MANAGER}/policy/api/v1/infra/distributed-vlan-connections/${CONNECTION_ID})
fi

# Verify the requested settings and show the configured connection.
jq -e --arg name "${CONNECTION_NAME}" --argjson vlan ${VLAN_ID} \
    --arg gateway ${GATEWAY_CIDR} --arg mode ${SUBNET_EXTENSION_CONNECTION} '
    if .resource_type == "DistributedVlanConnection" and .display_name == $name
       and .vlan_id == $vlan and .gateway_addresses == [$gateway]
       and (.subnet_extension_connection // "DISABLED") == $mode
    then {display_name, resource_type, vlan_id, gateway_addresses, subnet_extension_connection, path}
    else error("Existing connection does not match the requested settings; no existing configuration was changed")
    end' <<< "${CONNECTION}"

# Read the configured connection path returned by NSX.
CONNECTION_PATH=$(jq -er '.path | select(type=="string" and startswith("/infra/distributed-vlan-connections/"))' <<< "${CONNECTION}")

# Find an existing attachment referencing this exact connection.
ATTACHMENT=$(jq -ec --arg connection ${CONNECTION_PATH} '
    [.[]|select(.connection_path==$connection)] |
    if length>1 then error("Ambiguous transit gateway attachment")
    elif length==1 and .[0].marked_for_delete==true then error("Attachment deletion is pending")
    else .[0] // {} end' <<< "${ATTACHMENTS}")

# Create an attachment only when the selected connection is not attached.
if [ "${ATTACHMENT}" = '{}' ]; then
    # Generate an API-safe ID for the new attachment.
    ATTACHMENT_ID=$(uuidgen)

    # Build the attachment under the discovered default gateway.
    jq -n --arg name "${CONNECTION_NAME}" --arg connection ${CONNECTION_PATH} '
        {resource_type:"TransitGatewayAttachment",display_name:$name,connection_path:$connection}' \
        > "${OUTPUT_DIR}/11-add-external-connection-attachment-payload.json"

    # Attach this external connection to the Default Transit Gateway.
    curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X PUT \
        https://${NSX_MANAGER}/policy/api/v1${TGW_PATH}/attachments/${ATTACHMENT_ID} \
        -H 'Content-Type: application/json' --data-binary @"${OUTPUT_DIR}/11-add-external-connection-attachment-payload.json" >/dev/null

    # Select the newly created attachment path.
    ATTACHMENT_PATH=${TGW_PATH}/attachments/${ATTACHMENT_ID}
else
    # Reuse the path of the existing matching attachment.
    ATTACHMENT_PATH=$(jq -er '.path' <<< "${ATTACHMENT}")
fi

# Read back the attachment independently of the write response.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${ATTACHMENT_PATH} \
    -o "${OUTPUT_DIR}/11-add-external-connection-attachment-after.json"

# Verify the saved attachment points to the intended connection and gateway.
jq -e --arg connection ${CONNECTION_PATH} --arg parent "${TGW_PATH}/attachments/" '
    if .resource_type=="TransitGatewayAttachment" and .connection_path==$connection
       and (.path|startswith($parent)) and .marked_for_delete!=true
    then {display_name,path,connection_path}
    else error("Transit gateway attachment does not match the requested connection") end' \
    "${OUTPUT_DIR}/11-add-external-connection-attachment-after.json"

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
