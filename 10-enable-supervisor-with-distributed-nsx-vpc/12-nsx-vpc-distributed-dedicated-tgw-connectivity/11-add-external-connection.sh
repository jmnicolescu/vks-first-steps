#!/usr/bin/env bash
#---------------+------------------------------------------------------------+
# Script Name   | 11-add-external-connection.sh                              |
# Updated       | 2026-12-03                                                 |
# Version       | 1.13                                                       |
# VCF Version   | 9.1.1                                                      |
# Description   | Create and verify the Distributed External Connection.     |
#---------------+------------------------------------------------------------+

#---------------+------------------------------------------------------------+
# Requirement   | Details                                                    |
#---------------+------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS or Linux.                               |
# Tools         | curl 7.76+, jq 1.6+ and uuidgen; tee.                      |
# Access        | HTTPS TCP 443 to NSX Manager; NSX policy write privileges. |
# Configuration | Lab credentials and connection settings below.             |
# TLS           | curl -k accepts the lab appliance certificate.             |
# Effect        | Create the missing connection and verify its settings.     |
# Output        | Terminal report and connection JSON in output-YYYY-MM-DD/. |
#---------------+------------------------------------------------------------+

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
CONNECTION_FILE=${OUTPUT_DIR}/11-add-external-connection.json

# Capture standard output and errors while preserving the script exit status.
{
# Clear the previous capture before reading NSX.
: > "${CONNECTION_FILE}"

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

# Verify the requested settings and save the connection as JSON.
jq -e --arg name "${CONNECTION_NAME}" --argjson vlan ${VLAN_ID} \
    --arg gateway ${GATEWAY_CIDR} --arg mode ${SUBNET_EXTENSION_CONNECTION} '
    if .resource_type == "DistributedVlanConnection" and .display_name == $name
       and .vlan_id == $vlan and .gateway_addresses == [$gateway]
       and (.subnet_extension_connection // "DISABLED") == $mode
       and (.path | type == "string" and startswith("/infra/distributed-vlan-connections/"))
    then {display_name, resource_type, vlan_id, gateway_addresses, subnet_extension_connection, path}
    else error("Existing connection does not match the requested settings; no existing configuration was changed")
    end' <<< "${CONNECTION}" | tee "${CONNECTION_FILE}"

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
