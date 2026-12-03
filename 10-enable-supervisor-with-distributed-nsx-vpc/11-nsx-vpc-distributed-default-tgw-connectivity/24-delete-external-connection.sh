#!/usr/bin/env bash
#---------------+-----------------------------------------------------------------+
# Script Name   | 24-delete-external-connection.sh                                |
# Updated       | 2026-12-03                                                      |
# Version       | 1.7                                                             |
# VCF Version   | 9.1.1                                                           |
# Description   | Delete the distributed-vlan-connection-208 from script 11.      |
#---------------+-----------------------------------------------------------------+

#---------------+-----------------------------------------------------------------+
# Requirement   | Details                                                         |
#---------------+-----------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS or Linux.                                    |
# Tools         | curl 7.76+ and jq 1.6+, sleep, and tee.                         |
# Access        | NSX HTTPS and distributed VLAN connection delete privileges.    |
# Inputs        | Local credentials, exact name, VLAN and gateway from script 11. |
# Effect        | Remove matching TGW attachments, then the selected connection.  |
# Reruns        | Already absent succeeds; ambiguous or mismatched targets stop.  |
# TLS           | curl -k accepts the lab appliance certificate.                  |
# Output        | Script-named TXT and JSON directly in output-YYYY-MM-DD/.       |
#---------------+-----------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'

CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=60
DELETE_TIMEOUT=120
POLL_INTERVAL=5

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
REPORT_FILE=${OUTPUT_DIR}/24-delete-external-connection.txt

# Capture standard output and errors while preserving the script exit status.
{
# Collect connections across all inventory pages.
INVENTORY='[]'
CURSOR=''

# Follow the inventory cursor until all connections have been read.
while :; do
    # Read the next page of distributed VLAN connections.
    PAGE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1/infra/distributed-vlan-connections \
        --data-urlencode "cursor=${CURSOR}" --data-urlencode include_mark_for_delete_objects=true)

    # Append resources and reject malformed inventory.
    INVENTORY=$(jq -en --argjson inventory "${INVENTORY}" --argjson page "${PAGE}" '
        if ($page.results | type) != "array" then error("Missing inventory results")
        else $inventory + $page.results end')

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

# Finish when the exact named connection is already absent.
if [ "${CONNECTION}" = '{}' ]; then
    # Report the observed absence.
    echo "${CONNECTION_NAME} is already absent."
    exit 0
fi

# Require the exact type, VLAN and gateway configured by script 11.
CONNECTION_PATH=$(jq -er --arg name "${CONNECTION_NAME}" --argjson vlan ${VLAN_ID} \
    --arg gateway ${GATEWAY_CIDR} --arg mode ${SUBNET_EXTENSION_CONNECTION} '
    if .resource_type == "DistributedVlanConnection" and .display_name == $name
       and .vlan_id == $vlan and .gateway_addresses == [$gateway]
       and (.subnet_extension_connection // "DISABLED") == $mode
    then .path | select(type == "string" and startswith("/infra/distributed-vlan-connections/"))
    else error("Connection differs from script 11 settings; deletion stopped") end' <<< "${CONNECTION}")

# Save the configuration before deletion.
jq . <<< "${CONNECTION}" > "${OUTPUT_DIR}/24-delete-external-connection-connection-before.json"

# Save the exact deletion target.
jq -n --arg path ${CONNECTION_PATH} '{method:"DELETE",path:$path}' > "${OUTPUT_DIR}/24-delete-external-connection-delete-target.json"

# Discover organizations, projects, transit gateways and their attachments.
COLLECTIONS=(/orgs)
ATTACHMENTS='[]'
INDEX=0

# Follow returned parent paths without assuming resource IDs.
while [ ${INDEX} -lt ${#COLLECTIONS[@]} ]; do
    # Select the next inventory collection.
    COLLECTION=${COLLECTIONS[${INDEX}]}
    ITEMS='[]'
    CURSOR=''

    # Read every page before selecting matching attachments.
    while :; do
        # Include pagination only when the server supplied a cursor.
        QUERY=()
        if [ -n "${CURSOR}" ]; then
            # Select the next page.
            QUERY=(--data-urlencode "cursor=${CURSOR}")
        fi

        # Read a page of the current collection.
        PAGE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${COLLECTION} "${QUERY[@]}")

        # Append inventory and reject incomplete response structures.
        ITEMS=$(jq -en --argjson items "${ITEMS}" --argjson page "${PAGE}" '
            if ($page.results | type) == "array" then $items + $page.results
            else error("Missing attachment discovery results") end')

        # Read the next cursor.
        NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

        # Finish when all pages have been read.
        [ -n "${NEXT_CURSOR}" ] || break

        # Stop if pagination does not advance.
        [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

        # Advance the cursor.
        CURSOR=${NEXT_CURSOR}
    done

    # Retain only attachments referencing this exact connection.
    case ${COLLECTION} in
        */attachments)
            # Validate the returned target paths before storing matching attachments.
            ATTACHMENTS=$(jq -en --argjson saved "${ATTACHMENTS}" --argjson items "${ITEMS}" \
                --arg connection ${CONNECTION_PATH} --arg parent "${COLLECTION}/" '
                [$items[] | select(.connection_path == $connection)] as $matches |
                if all($matches[]; .resource_type == "TransitGatewayAttachment" and
                    (.path | type) == "string" and (.path | startswith($parent)))
                then $saved + $matches else error("Invalid attachment target") end')
            ;;
        *)
            # Require usable paths for every discovered parent.
            PATHS=$(jq -er 'if all(.[]; (.path | type) == "string" and (.path | startswith("/orgs/")))
                then [.[].path] | join("\n") else error("Missing parent path") end' <<< "${ITEMS}")

            # Queue the next level of inventory.
            for PARENT in ${PATHS}; do
                # Select children appropriate to this parent collection.
                case ${COLLECTION} in
                    /orgs) COLLECTIONS+=("${PARENT}/projects") ;;
                    */projects) COLLECTIONS+=("${PARENT}/transit-gateways") ;;
                    */transit-gateways) COLLECTIONS+=("${PARENT}/attachments") ;;
                esac
            done
            ;;
    esac

    # Advance to the next queued collection.
    INDEX=$((INDEX + 1))
done

# Save matching attachment configurations before removing them.
jq . <<< "${ATTACHMENTS}" > "${OUTPUT_DIR}/24-delete-external-connection-attachments-before.json"

# Save the ordered targets: matching attachments first, selected connection last.
jq --arg connection ${CONNECTION_PATH} '[.[].path] | unique | . + [$connection] |
    map({method:"DELETE",path:.})' <<< "${ATTACHMENTS}" > "${OUTPUT_DIR}/24-delete-external-connection-delete-targets.json"

# Read the exact deletion order.
TARGETS=$(jq -r '.[].path' "${OUTPUT_DIR}/24-delete-external-connection-delete-targets.json")

# Delete attachments before their external connection.
for TARGET in ${TARGETS}; do
    # Display the exact deletion target.
    echo "DELETE ${TARGET}"

    # Delete this attachment or connection; stop on remaining dependencies.
    RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X DELETE https://${NSX_MANAGER}/policy/api/v1${TARGET} \
        --write-out '\n%{http_code}')

    # Read the HTTP result.
    HTTP_STATUS=${RESPONSE##*$'\n'}

    # Accept deletion or an already absent target; stop on dependency and permission errors.
    case ${HTTP_STATUS} in
        200|204|404) ;;
        *) printf '%s\n' "${RESPONSE}" >&2; exit 1 ;;
    esac

    # Bound the wait for API-confirmed disappearance.
    DEADLINE=$((SECONDS + DELETE_TIMEOUT))

    # Observe deletion without resubmitting the request.
    while :; do
        # Read the current target state.
        RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${TARGET} \
            --write-out '\n%{http_code}')

        # Extract the HTTP result.
        HTTP_STATUS=${RESPONSE##*$'\n'}

        # Finish only when NSX reports the target absent.
        [ "${HTTP_STATUS}" != 404 ] || break

        # Stop on an unexpected status or expired deadline.
        if [ "${HTTP_STATUS}" != 200 ] || [ ${SECONDS} -ge ${DEADLINE} ]; then
            # Report the incomplete deletion.
            printf 'Deletion not confirmed for %s:\n%s\n' "${TARGET}" "${RESPONSE}" >&2
            exit 1
        fi

        # Allow asynchronous deletion to progress.
        sleep ${POLL_INTERVAL}
    done

done

# Save confirmed absence.
jq -n --arg path ${CONNECTION_PATH} '{path:$path,http_status:404,absent:true}' > "${OUTPUT_DIR}/24-delete-external-connection-result.json"

# Report confirmed deletion.
echo "${CONNECTION_NAME} is absent from NSX."

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
