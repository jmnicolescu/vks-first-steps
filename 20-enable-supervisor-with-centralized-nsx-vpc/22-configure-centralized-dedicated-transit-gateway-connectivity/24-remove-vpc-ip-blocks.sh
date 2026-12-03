#!/usr/bin/env bash
#--------------+--------------------------------------------------------------------------+
# Script Name  | 24-remove-vpc-ip-blocks.sh                                               |
# Updated      | 2026-12-03                                                               |
# Version      | 1.9                                                                      |
# VCF Version  | 9.1.1                                                                    |
# Description  | Remove the two lab VPC IP blocks after connectivity cleanup.             |
#--------------+--------------------------------------------------------------------------+

#--------------+--------------------------------------------------------------------------+
# Requirement  | Details                                                                  |
#--------------+--------------------------------------------------------------------------+
# Runtime      | Bash 3.2+; curl 7.76+; jq 1.6+; sleep; tee.                              |
# Order        | Run 21, 22, 23, then 24. These scripts delete lab resources.             |
# Access       | NSX Policy IPAM delete privileges.                                       |
# Prerequisite | Run 21 through 23 first; blocks must have no remaining consumers.        |
# Scope        | mgmt-vpc-external and mgmt-vpc-private-trgw only.                        |
# Preserve     | The host TEP pool and all other IP blocks remain intact.                 |
# TLS          | curl -k accepts the lab certificate.                                     |
# Output       | Script-named TXT/JSON files directly in output-YYYY-MM-DD/.              |
#--------------+--------------------------------------------------------------------------+

# Stop on a failed command.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'
CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=120
DELETE_TIMEOUT=600
POLL_INTERVAL=5

# Use the same IP-block names as script 11.
EXTERNAL_BLOCK_NAME=mgmt-vpc-external
PRIVATE_BLOCK_NAME=mgmt-vpc-private-trgw

# Keep cleanup artifacts private.
umask 077

# Locate the script directory for consistent output placement.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Capture one local timestamp for the daily output directory.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Save all output directly in the shared daily directory.
OUTPUT_DIR=${SCRIPT_DIR}/output-${RUN_TIMESTAMP:0:10}

# Create the private output directory.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Use the current script name for the same-day terminal report.
REPORT_FILE=${OUTPUT_DIR}/24-remove-vpc-ip-blocks.txt

# Capture standard output and errors while preserving the script exit status.
{

# Start the resource inventory for name-based lookup.
INVENTORY='[]'

# Read every page of each collection before resolving resource names.
for INVENTORY_PATH in /policy/api/v1/infra/ip-blocks; do
    # Start with the first page.
    CURSOR=''

    # Follow the server's opaque pagination cursor.
    while :; do
        # Retrieve one inventory page without changing NSX resources.
        PAGE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}${INVENTORY_PATH} \
            --data-urlencode "cursor=${CURSOR}" --data-urlencode include_mark_for_delete_objects=true)

        # Append active objects and reject malformed inventory responses.
        INVENTORY=$(jq -en --argjson inventory "${INVENTORY}" --argjson page "${PAGE}" '
            if ($page.results | type) != "array" then error("Missing inventory results")
            else $inventory + $page.results end')

        # Extract the next cursor, stopping when the collection is complete.
        NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

        # Finish this collection when no further page exists.
        [ -n "${NEXT_CURSOR}" ] || break

        # Stop if the server repeats its cursor instead of advancing.
        [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

        # Advance to the next inventory page.
        CURSOR=${NEXT_CURSOR}
    done
done

# Resolve EXTERNAL_BLOCK_NAME; retain its configured creation ID only when already absent.
EXTERNAL_BLOCK_PATH=$(jq -er --arg name "${EXTERNAL_BLOCK_NAME}" --arg parent "/infra/ip-blocks" --arg type "IpAddressBlock" '
    . as $inventory | [.[] | select(.resource_type == $type and .display_name == $name and (.path | startswith($parent + "/")))] |
    if length == 1 then .[0].path | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous resource name: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$") | not) then error("Absent resource needs an API-safe configured name")
    elif any($inventory[]; .path == ($parent + "/" + $name)) then error("Configured ID belongs to a different resource: " + $name)
    else $parent + "/" + $name end' <<< "${INVENTORY}")

# Resolve PRIVATE_BLOCK_NAME; retain its configured creation ID only when already absent.
PRIVATE_BLOCK_PATH=$(jq -er --arg name "${PRIVATE_BLOCK_NAME}" --arg parent "/infra/ip-blocks" --arg type "IpAddressBlock" '
    . as $inventory | [.[] | select(.resource_type == $type and .display_name == $name and (.path | startswith($parent + "/")))] |
    if length == 1 then .[0].path | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous resource name: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$") | not) then error("Absent resource needs an API-safe configured name")
    elif any($inventory[]; .path == ($parent + "/" + $name)) then error("Configured ID belongs to a different resource: " + $name)
    else $parent + "/" + $name end' <<< "${INVENTORY}")

# Remove only the two selected block paths.
DELETE_PATHS="${EXTERNAL_BLOCK_PATH}
${PRIVATE_BLOCK_PATH}"

# Save the resolved DELETE targets; these operations have no JSON request body.
jq -Rn '[inputs | select(length > 0) | {method:"DELETE",path:.}]' \
    <<< "${DELETE_PATHS}" > "${OUTPUT_DIR}/24-remove-vpc-ip-blocks-delete-targets.json"

# Delete only the listed resources, allowing an already absent object on a rerun.
for RESOURCE_PATH in ${DELETE_PATHS}; do
    # Show the exact deletion target.
    echo "DELETE ${RESOURCE_PATH}"

    # Capture both the response body and HTTP result.
    RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X DELETE \
        https://${NSX_MANAGER}/policy/api/v1${RESOURCE_PATH} --write-out '\n%{http_code}')

    # Extract the HTTP result.
    HTTP_STATUS=${RESPONSE##*$'\n'}

    # Display the response without accepting dependency or permission errors.
    printf '%s\n' "${RESPONSE}"

    # Accept successful deletion or an already absent resource.
    case ${HTTP_STATUS} in
        200|204|404) ;;
        *) exit 1 ;;
    esac

    # Set a bounded deadline for disappearance from the Policy API.
    DEADLINE=$((SECONDS + DELETE_TIMEOUT))

    # Wait for the resource to disappear before removing its dependencies.
    while :; do
        # Read the resource without treating authentication failures as absence.
        RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" \
            https://${NSX_MANAGER}/policy/api/v1${RESOURCE_PATH} --write-out '\n%{http_code}')

        # Extract the read-back result.
        HTTP_STATUS=${RESPONSE##*$'\n'}

        # Finish only when the API reports the resource missing.
        if [ "${HTTP_STATUS}" = 404 ]; then
            # Proceed to the next dependency.
            break
        fi

        # Stop on an unexpected status or an expired deletion deadline.
        if [ "${HTTP_STATUS}" != 200 ] || [ ${SECONDS} -ge ${DEADLINE} ]; then
            # Show the reason for stopping before later deletions.
            printf 'Deletion not confirmed for %s:\n%s\n' "${RESOURCE_PATH}" "${RESPONSE}"
            # Preserve later resources for diagnosis.
            exit 1
        fi

        # Allow the asynchronous NSX deletion to progress.
        sleep ${POLL_INTERVAL}
    done
done

# Report confirmed absence of the two lab blocks.
echo 'Both lab VPC IP blocks are absent from the Policy API.'

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
