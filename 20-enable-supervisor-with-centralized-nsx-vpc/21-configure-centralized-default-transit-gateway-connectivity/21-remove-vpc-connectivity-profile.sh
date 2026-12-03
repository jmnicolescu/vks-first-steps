#!/usr/bin/env bash
#--------------+--------------------------------------------------------------------+
# Script Name  | 21-remove-vpc-connectivity-profile.sh                              |
# Updated      | 2026-12-03                                                         |
# Version      | 1.10                                                               |
# VCF Version  | 9.1.1                                                              |
# Description  | Remove the named profile and its lab IP-block references.          |
#--------------+--------------------------------------------------------------------+

#--------------+--------------------------------------------------------------------+
# Requirement  | Details                                                            |
#--------------+--------------------------------------------------------------------+
# Runtime      | Bash 3.2+; curl 7.76+; jq 1.6+; sleep; tee.                        |
# Order        | Run 21, 22, 23, then 24. These scripts delete lab resources.       |
# Access       | NSX Policy read/write/delete privileges in the selected project.   |
# Prerequisite | No VPCs in the selected project; remove dependent objects first.   |
# Preserve     | Keep the system default profile and its transit gateway reference. |
# Scope        | Remove PROFILE_NAME; subtract only the two selected block paths.   |
# TLS          | curl -k accepts the lab certificate.                               |
# Output       | Script-named TXT and JSON directly in output-YYYY-MM-DD/.          |
#--------------+--------------------------------------------------------------------+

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

# Use the same resource selectors as scripts 11, 13 and 14.
PROFILE_NAME=mgmt-vpc-centralized
EXTERNAL_BLOCK_NAME=mgmt-vpc-external
PRIVATE_BLOCK_NAME=mgmt-vpc-private-trgw

# Empty scope names select the flagged default or sole object.
#------------------+------------------------------------------------------------------+-----------------------+-------------+
# Variable         | Selects an existing NSX resource                                 | Selected display name | Resource ID |
#------------------+------------------------------------------------------------------+-----------------------+-------------+
# ORG_NAME         | Organization.                                                    | default               | default     |
# PROJECT_NAME     | Project within the selected organization.                        | Default               | default     |
# VPC_PROFILE_NAME | Retained profile whose selected IP-block references are removed. | default               | default     |
#------------------+------------------------------------------------------------------+-----------------------+-------------+
# Set a display name to select a specific existing resource.
# Empty selects the unique flagged default, or the sole resource if none is flagged.
# Missing or ambiguous selections stop the script.
ORG_NAME=''
PROJECT_NAME=''
VPC_PROFILE_NAME=''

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
REPORT_FILE=${OUTPUT_DIR}/21-remove-vpc-connectivity-profile.txt

# Capture standard output and errors while preserving the script exit status.
{

# Resolve scopes in parent-first order; never assume their API IDs.
for SCOPE in ORG PROJECT VPC_PROFILE; do
    # Select the collection beneath the already resolved parent.
    case ${SCOPE} in
        ORG) COLLECTION_PATH=/orgs; SELECTOR=${ORG_NAME} ;;
        PROJECT) COLLECTION_PATH=${ORG_PATH}/projects; SELECTOR=${PROJECT_NAME} ;;
        VPC_PROFILE) COLLECTION_PATH=${PROJECT_PATH}/vpc-connectivity-profiles; SELECTOR=${VPC_PROFILE_NAME} ;;
    esac

    # Start this scope's paginated inventory.
    SCOPE_ITEMS='[]'
    CURSOR=''

    # Read all pages before selecting a scope.
    while :; do
        # Retrieve one scope page.
        PAGE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${COLLECTION_PATH} \
            --data-urlencode "cursor=${CURSOR}")

        # Append active scope objects.
        SCOPE_ITEMS=$(jq -en --argjson items "${SCOPE_ITEMS}" --argjson page "${PAGE}" '
            if ($page.results | type) != "array" then error("Missing scope results")
            else $items + [$page.results[] | select(.marked_for_delete != true)] end')

        # Read the next page cursor.
        NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

        # Finish when the scope list is complete.
        [ -n "${NEXT_CURSOR}" ] || break

        # Reject a cursor that does not advance.
        [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

        # Advance the cursor.
        CURSOR=${NEXT_CURSOR}
    done

    # Select the named scope, or the flagged default/sole scope when no name is set.
    SCOPE_PATH=$(jq -er --arg name "${SELECTOR}" --arg scope "${SCOPE}" --arg parent "${COLLECTION_PATH}/" '
        if $name != "" then map(select(.display_name == $name))
        elif any(.[]; .is_default == true or .default == true)
        then map(select(.is_default == true or .default == true)) else . end |
        if length != 1 then error("Set " + $scope + "_NAME: expected exactly one scope")
        else .[0].path | select(type == "string" and startswith($parent) and length > ($parent | length)) end' \
        <<< "${SCOPE_ITEMS}")

    # Keep the returned API path for dependent queries and payloads.
    case ${SCOPE} in
        ORG) ORG_PATH=${SCOPE_PATH} ;;
        PROJECT) PROJECT_PATH=${SCOPE_PATH} ;;
        VPC_PROFILE) VPC_PROFILE_PATH=${SCOPE_PATH} ;;
    esac
done

# Start the resource inventory for name-based lookup.
INVENTORY='[]'

# Read every page of each collection before resolving resource names.
for INVENTORY_PATH in /policy/api/v1${PROJECT_PATH}/vpc-connectivity-profiles /policy/api/v1/infra/ip-blocks; do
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

# Resolve PROFILE_NAME; retain its configured creation ID only when already absent.
PROFILE_PATH=$(jq -er --arg name "${PROFILE_NAME}" --arg parent "${PROJECT_PATH}/vpc-connectivity-profiles" --arg type "VpcConnectivityProfile" '
    . as $inventory | [.[] | select(.resource_type == $type and .display_name == $name and (.path | startswith($parent + "/")))] |
    if length == 1 then .[0].path | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous resource name: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$") | not) then error("Absent resource needs an API-safe configured name")
    elif any($inventory[]; .path == ($parent + "/" + $name)) then error("Configured ID belongs to a different resource: " + $name)
    else $parent + "/" + $name end' <<< "${INVENTORY}")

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

# Preserve the selected default profile and remove only the named profile.
DEFAULT_PROFILE_PATH=${VPC_PROFILE_PATH}
DELETE_PATHS=${PROFILE_PATH}

# Reject a selector that would delete the preserved default profile.
[ "${PROFILE_PATH}" != "${DEFAULT_PROFILE_PATH}" ]

# Read VPCs in this project before changing shared connectivity.
VPCS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" \
    https://${NSX_MANAGER}/policy/api/v1${PROJECT_PATH}/vpcs)

# Stop if VPCs exist or discovery is incomplete; remove their consumers first.
jq -e '(.results | type) == "array" and (.results | length) == 0 and
    ((.result_count // 0) == 0) and ((.cursor // "") == "")' <<< "${VPCS}" > /dev/null

# Save the resolved DELETE targets; these operations have no JSON request body.
jq -Rn '[inputs | select(length > 0) | {method:"DELETE",path:.}]' \
    <<< "${DELETE_PATHS}" > "${OUTPUT_DIR}/21-remove-vpc-connectivity-profile-delete-targets.json"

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

# Read the system default profile modified by script 13.
DEFAULT_PROFILE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" \
    https://${NSX_MANAGER}/policy/api/v1${DEFAULT_PROFILE_PATH})

# Remove only the lab IP-block references, preserving all other default settings.
PAYLOAD=$(jq --arg external ${EXTERNAL_BLOCK_PATH} --arg private ${PRIVATE_BLOCK_PATH} \
    '{resource_type:"VpcConnectivityProfile",
      external_ip_blocks:((.external_ip_blocks // []) - [$external]),
      private_tgw_ip_blocks:((.private_tgw_ip_blocks // []) - [$private])}' <<< "${DEFAULT_PROFILE}")

# Display the bounded default-profile update.
jq . <<< "${PAYLOAD}"

# Save the default-profile payload immediately before submission.
PAYLOAD_FILE=${OUTPUT_DIR}/21-remove-vpc-connectivity-profile-default-profile-payload.json

# Write the exact submitted JSON payload.
jq . <<< "${PAYLOAD}" > "${PAYLOAD_FILE}"

# Apply only these two array changes to the system default profile.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1${DEFAULT_PROFILE_PATH} \
    -H 'Content-Type: application/json' -H 'nsx-enable-partial-patch: true' \
    --data-binary @"${PAYLOAD_FILE}" --write-out '\nHTTP %{http_code}\n'

# Read back the preserved default profile.
DEFAULT_PROFILE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" \
    https://${NSX_MANAGER}/policy/api/v1${DEFAULT_PROFILE_PATH})

# Verify both lab block references were removed.
jq -e --arg external ${EXTERNAL_BLOCK_PATH} --arg private ${PRIVATE_BLOCK_PATH} \
    '((.external_ip_blocks // []) | index($external)) == null and
     ((.private_tgw_ip_blocks // []) | index($private)) == null' <<< "${DEFAULT_PROFILE}" > /dev/null

# Report the completed profile cleanup.
echo 'Named profile removed; lab block references cleared from the preserved default profile.'

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
