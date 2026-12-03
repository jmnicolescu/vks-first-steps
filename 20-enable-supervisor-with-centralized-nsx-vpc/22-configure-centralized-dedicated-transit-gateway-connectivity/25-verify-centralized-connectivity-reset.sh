#!/usr/bin/env bash
#-------------+-----------------------------------------------------------------------------+
# Script Name | 25-verify-centralized-connectivity-reset.sh                                 |
# Updated     | 2026-12-03                                                                  |
# Version     | 1.19                                                                        |
# VCF Version | 9.1.1                                                                       |
# Description | Verify cleanup targets and the dedicated transit gateway are absent.        |
#-------------+-----------------------------------------------------------------------------+

#-------------+-----------------------------------------------------------------------------+
# Requirement | Details                                                                     |
#-------------+-----------------------------------------------------------------------------+
# Runtime     | Bash 3.2+; curl 7.76+; jq 1.6+; tee.                                        |
# Inputs      | Script 21-24 delete-targets JSON in the selected dated output directory.    |
# Selection   | Set CLEANUP_DATE to verify a different day's cleanup target lists.          |
# Access      | Read access to the configured NSX/vCenter targets over HTTPS.               |
# Scope       | Read-only resource checks plus vCenter session login/logout.                |
# Checks      | Typed absence responses; paginated NSX deletion-pending inventory.          |
# Targets     | API paths and IDs come from saved cleanup entries, not embedded lab values. |
# Output      | Script-named TXT/JSON files directly in output-YYYY-MM-DD/.                 |
# Limits      | Source files have no appliance identity; configure the matching endpoints.  |
# TLS         | curl -k accepts the configured appliance certificates.                      |
#-------------+-----------------------------------------------------------------------------+

# Stop on unexpected local command failures.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'
CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=60

VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'
API_RELEASE=9.1.1.0

# Locate this script independently of the caller's working directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Capture today's local date.
DATE=$(date +%Y-%m-%d)

# Select the date of the cleanup captures to verify.
CLEANUP_DATE=${DATE}
CLEANUP_DIR=${SCRIPT_DIR}/output-${CLEANUP_DATE}

# Read the four cleanup target lists from the selected date.
DELETE_TARGETS_21_FILE=${CLEANUP_DIR}/21-remove-vpc-connectivity-profile-delete-targets.json
DELETE_TARGETS_22_FILE=${CLEANUP_DIR}/22-remove-edge-cluster-delete-targets.json
DELETE_TARGETS_23_FILE=${CLEANUP_DIR}/23-remove-edge-uplink-port-groups-delete-targets.json
DELETE_TARGETS_24_FILE=${CLEANUP_DIR}/24-remove-vpc-ip-blocks-delete-targets.json

# Keep reports and configuration evidence private.
umask 077

# Capture one local date for this report.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Save all output directly in the shared daily directory.
OUTPUT_DIR=${SCRIPT_DIR}/output-${DATE}

# Create the daily report directory when needed.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Select the report overwritten by each same-day run.
REPORT_FILE=${OUTPUT_DIR}/25-verify-centralized-connectivity-reset.txt

# Capture standard output and errors while preserving the script exit status.
{

# Initialize evidence before loading inputs so an interrupted run cannot retain old results.
printf '[]\n' > "${OUTPUT_DIR}/25-verify-centralized-connectivity-reset-checks.json"

# Start a fresh result stream.
: > "${OUTPUT_DIR}/25-verify-centralized-connectivity-reset-results.jsonl"

# Mark this report incomplete until the audit finishes.
printf '{"complete":false}\n' > "${OUTPUT_DIR}/25-verify-centralized-connectivity-reset-summary.json"

# Identify the report and its start time.
printf 'Report: %s\nStarted: %s\n' "${REPORT_FILE}" "${RUN_TIMESTAMP}"

# Start the verification plan without embedded resource identifiers.
CHECKS='[]'

# Load the target lists written by the four cleanup scripts.
for SCRIPT_NUMBER in 21 22 23 24; do
    # Select the target list for this cleanup script.
    case ${SCRIPT_NUMBER} in
        21) TARGETS_FILE=${DELETE_TARGETS_21_FILE} ;;
        22) TARGETS_FILE=${DELETE_TARGETS_22_FILE} ;;
        23) TARGETS_FILE=${DELETE_TARGETS_23_FILE} ;;
        24) TARGETS_FILE=${DELETE_TARGETS_24_FILE} ;;
    esac

    # Require the source file before performing an audit with incomplete expectations.
    if [ ! -r "${TARGETS_FILE}" ]; then
        # Identify the input that must be selected or restored.
        printf 'ERROR  Missing cleanup target list: %s; set DELETE_TARGETS_%s_FILE.\n' "${TARGETS_FILE}" "${SCRIPT_NUMBER}"
        # Do not certify deletion when the target list is unavailable.
        exit 1
    fi

    # Validate one list per file; only script 23 can record zero targets on a cleanup rerun.
    TARGETS=$(jq -es --arg script "${SCRIPT_NUMBER}" '
        if length != 1 or (.[0] | type) != "array" then error("Expected one deletion target array")
        else .[0] end |
        if $script != "23" and length == 0 then error("NSX deletion target list is empty") else . end |
        if (map(.path) | unique | length) != length then error("Duplicate deletion target paths") else . end |
        if all(.[];
          (.path | type) == "string" and (.path | test("[[:space:]?#]|[.][.]|/[.]/|//") | not) and
          (if $script == "23" then .method == "POST" and
             (.path | test("^/DistributedVirtualPortgroup/[A-Za-z0-9_-]+/Destroy_Task$"))
           else .method == "DELETE" and (.path | test("^/(infra|orgs)/[^/]+(/[^/]+)+$")) end))
        then . else error("Invalid cleanup operation or resource path") end' "${TARGETS_FILE}")

    # Convert each saved operation into a read-only absence check.
    CHECKS=$(jq -n --argjson checks "${CHECKS}" --argjson targets "${TARGETS}" \
        --arg script "${SCRIPT_NUMBER}" --arg source "${TARGETS_FILE}" '
        $checks + [$targets[] | {script:$script, source_file:$source, target_path:.path,
          name:(.name // .path),
          service:(if $script == "23" then "vcenter" else "nsx" end),
          read_path:(if $script == "23" then .path | sub("/Destroy_Task$"; "/config") else .path end)}]')

    # Show exactly which run and how many entries will be checked.
    printf 'Script %s target list: %s (%s entries)\n' "${SCRIPT_NUMBER}" "${TARGETS_FILE}" "$(jq length <<< "${TARGETS}")"

    # Include the parent TGW when an older script 22 capture lists only its children.
    if [ "${SCRIPT_NUMBER}" = 22 ]; then
        TGW_PATH=$(jq -er '
            [.[].path | capture("^(?<gateway>/orgs/[^/]+/projects/[^/]+/transit-gateways/[^/]+)(/(attachments|centralized-configs)/[^/]+)?$").gateway] |
            unique | if length == 1 and (.[0] | endswith("/default") | not) then .[0]
            else error("Expected one dedicated transit gateway in the script 22 targets") end' <<< "${TARGETS}")

        # Add the gateway only when its explicit deletion record is missing.
        CHECKS=$(jq --arg path "${TGW_PATH}" --arg source "${TARGETS_FILE}" '
            if any(.[]; .script == "22" and .read_path == $path) then .
            else . + [{script:"22", source_file:$source, target_path:$path,
                       name:$path, service:"nsx", read_path:$path}] end' <<< "${CHECKS}")
    fi
done

# Save the source paths and exact target entries used for this verification.
jq . <<< "${CHECKS}" > "${OUTPUT_DIR}/25-verify-centralized-connectivity-reset-checks.json"

# Initialize the result totals and optional vCenter inspection session.
PASS_COUNT=0
FAIL_COUNT=0
ERROR_COUNT=0
SESSION_ID=''
LOGIN_STATUS=000

# Open a vCenter inspection session only when the saved targets include port groups.
if jq -e 'any(.[]; .service == "vcenter")' <<< "${CHECKS}" >/dev/null; then
    # Retain authentication errors so the independent NSX checks can still run.
    LOGIN_RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${VC_USER}:${VC_PASS}" -X POST https://${VCENTER}/api/session \
        --write-out '\n%{http_code}' || printf '\n000')

    # Extract the authentication status.
    LOGIN_STATUS=${LOGIN_RESPONSE##*$'\n'}

    # Extract a valid session token without displaying it.
    SESSION_ID=$(jq -r 'if type == "string" then . else "" end' \
        <<< "${LOGIN_RESPONSE%$'\n'*}" 2>/dev/null || true)
fi

# Inspect every recorded target even when another check fails.
while IFS= read -r CHECK; do
    # Read the target's service and API path from the saved operation record.
    SERVICE=$(jq -r '.service' <<< "${CHECK}")
    API_PATH=$(jq -r '.read_path' <<< "${CHECK}")

    # Initialize this target as unverified.
    STATUS=ERROR
    NOTE='Deletion could not be verified.'

    # Read vCenter port-group configuration using the recorded managed-object ID.
    if [ "${SERVICE}" = vcenter ]; then
        # Query only after a successful inspection login.
        if { [ "${LOGIN_STATUS}" = 200 ] || [ "${LOGIN_STATUS}" = 201 ]; } && [ -n "${SESSION_ID}" ]; then
            # Read the recorded port-group reference without invoking Destroy_Task.
            RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
                -H "vmware-api-session-id: ${SESSION_ID}" \
                https://${VCENTER}/sdk/vim25/${API_RELEASE}${API_PATH} \
                --write-out '\n%{http_code}' || printf '\n000')
        else
            # Represent unavailable authentication without exposing credentials.
            RESPONSE=$(printf '{"error":"vCenter inspection session unavailable"}\n000')
        fi
    else
        # Read the exact NSX Policy path recorded by the cleanup script.
        RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${API_PATH} \
            --write-out '\n%{http_code}' || printf '\n000')
    fi

    # Separate the response and HTTP status.
    HTTP_STATUS=${RESPONSE##*$'\n'}
    BODY=${RESPONSE%$'\n'*}

    # An existing object, including deletion-pending state, is not confirmed deleted.
    if [ "${HTTP_STATUS}" = 200 ] && jq -e 'type == "object"' <<< "${BODY}" >/dev/null 2>&1; then
        STATUS=FAIL
        NOTE=$(jq -r 'if .marked_for_delete == true then "Resource is pending deletion."
            elif .display_name then "Resource still exists: " + .display_name
            else "The recorded resource still exists." end' <<< "${BODY}")
    elif [ "${SERVICE}" = vcenter ]; then
        # Accept only a typed missing-object fault, never a generic HTTP or permission error.
        PORTGROUP_ID=${API_PATH%/config}
        PORTGROUP_ID=${PORTGROUP_ID##*/}
        if { [ "${HTTP_STATUS}" = 404 ] || [ "${HTTP_STATUS}" = 500 ]; } &&
            jq -e --arg id "${PORTGROUP_ID}" 'any(.. | objects;
                ._typeName == "ManagedObjectNotFound" and
                .obj.type == "DistributedVirtualPortgroup" and .obj.value == $id)' \
                <<< "${BODY}" >/dev/null 2>&1; then
            STATUS=PASS
            NOTE='ManagedObjectNotFound for the recorded port group.'
        fi
    elif [ "${HTTP_STATUS}" = 404 ] && jq -e '.error_code == 600' <<< "${BODY}" >/dev/null 2>&1; then
        # Derive the parent collection from the saved resource path.
        COLLECTION_PATH=${API_PATH%/*}
        INVENTORY_TARGET=${API_PATH}
        CURSOR=''
        SEEN_CURSORS='[]'

        # Inspect every collection page, including objects marked for deletion.
        while :; do
            # Read the parent collection without filtering out pending deletions.
            PAGE_RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
                -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${COLLECTION_PATH} \
                --data-urlencode include_mark_for_delete_objects=true --data-urlencode "cursor=${CURSOR}" \
                --write-out '\n%{http_code}' || printf '\n000')

            # Extract this page's status and JSON body.
            PAGE_STATUS=${PAGE_RESPONSE##*$'\n'}
            PAGE_BODY=${PAGE_RESPONSE%$'\n'*}

            # A missing or invalid parent can prevent NSX from listing the child's collection.
            if { [ "${PAGE_STATUS}" = 404 ] && jq -e '.error_code == 600' <<< "${PAGE_BODY}" >/dev/null 2>&1; } ||
                { [ "${PAGE_STATUS}" = 400 ] && jq -e '.error_code == 500012' <<< "${PAGE_BODY}" >/dev/null 2>&1; }; then
                # Use the ancestor named by NSX, or verify a recorded parent when the collection returns 404.
                INVALID_PARENT=$(jq -r 'try (.error_message | capture("path=\\[(?<path>[^]]+)\\]") | .path) catch ""' <<< "${PAGE_BODY}")

                # Select only a strict ancestor recorded in these cleanup targets.
                ANCESTOR=$(jq -r --arg invalid "${INVALID_PARENT}" --arg target "${INVENTORY_TARGET}" --arg status "${PAGE_STATUS}" '
                    [.[] | select(.service == "nsx") | .read_path as $path |
                      select(($target | startswith($path + "/")) and
                        ($status == "404" or ($invalid != "" and ($target | startswith($invalid + "/")) and
                         ($invalid == $path or ($invalid | startswith($path + "/")))))) | .read_path] |
                    unique | sort_by(length) | last // empty' <<< "${CHECKS}")

                # Verify that saved ancestor is absent from its collection, including pending deletion.
                if [ -n "${ANCESTOR}" ]; then
                    INVENTORY_TARGET=${ANCESTOR}
                    COLLECTION_PATH=${ANCESTOR%/*}
                    CURSOR=''
                    SEEN_CURSORS='[]'
                    continue
                fi
            fi

            # Reject unreadable or malformed inventory rather than reporting a false pass.
            if [ "${PAGE_STATUS}" != 200 ] || ! jq -e '
                (.results | type) == "array" and all(.results[]; (.path | type) == "string" and .path != "") and
                (.cursor == null or (.cursor | type) == "string")' <<< "${PAGE_BODY}" >/dev/null 2>&1; then
                STATUS=ERROR
                NOTE="Cannot verify deletion-pending inventory (HTTP ${PAGE_STATUS})."
                break
            fi

            # A returned target means its deletion is not yet complete.
            if jq -e --arg path "${INVENTORY_TARGET}" 'any(.results[]; .path == $path)' <<< "${PAGE_BODY}" >/dev/null; then
                STATUS=FAIL
                NOTE="Resource or saved ancestor remains in active or deletion-pending inventory: ${INVENTORY_TARGET}"
                break
            fi

            # Follow the next inventory page when the API supplies a cursor.
            NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE_BODY}")

            # Finish only after all pages have been checked.
            if [ -z "${NEXT_CURSOR}" ]; then
                STATUS=PASS
                NOTE="Recorded resource absent; checked active and deletion-pending inventory for ${INVENTORY_TARGET}."
                break
            fi

            # Stop when any cursor is repeated within this collection.
            if jq -e --arg cursor "${NEXT_CURSOR}" 'index($cursor) != null' <<< "${SEEN_CURSORS}" >/dev/null; then
                STATUS=ERROR
                NOTE='Inventory pagination repeated a cursor.'
                break
            fi

            # Advance to the next page.
            SEEN_CURSORS=$(jq --arg cursor "${NEXT_CURSOR}" '. + [$cursor]' <<< "${SEEN_CURSORS}")
            CURSOR=${NEXT_CURSOR}
        done
    fi

    # Save a credential-free result for this target.
    RESULT=$(jq -n --argjson check "${CHECK}" --arg status "${STATUS}" \
        --arg http "${HTTP_STATUS}" --arg note "${NOTE}" \
        '$check + {status:$status,http_status:$http,note:$note}')

    # Append the target result to the run output.
    jq -c . <<< "${RESULT}" >> "${OUTPUT_DIR}/25-verify-centralized-connectivity-reset-results.jsonl"

    # Display the outcome and the reason for any incomplete verification.
    jq -r '"\(.status)  [\(.script)] \(.name) (HTTP \(.http_status))",
        (if .status != "PASS" or .service == "vcenter" then "  " + .note else empty end)' <<< "${RESULT}"

    # Count every saved operation entry.
    case ${STATUS} in
        PASS) PASS_COUNT=$((PASS_COUNT + 1)) ;;
        FAIL) FAIL_COUNT=$((FAIL_COUNT + 1)) ;;
        ERROR) ERROR_COUNT=$((ERROR_COUNT + 1)) ;;
    esac
done < <(jq -c '.[]' <<< "${CHECKS}")

# Close the inspection session without hiding target-check results.
if [ -n "${SESSION_ID}" ]; then
    # End the vCenter session; a failure makes this verification run incomplete.
    if ! curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${SESSION_ID}" -X DELETE https://${VCENTER}/api/session; then
        ERROR_COUNT=$((ERROR_COUNT + 1))
        echo 'ERROR  vCenter session logout failed.'
    fi
fi

# Save result totals alongside the per-target evidence.
jq -n --argjson pass "${PASS_COUNT}" --argjson fail "${FAIL_COUNT}" --argjson error "${ERROR_COUNT}" \
    '{complete:true,pass:$pass,fail:$fail,error:$error,verified:($fail == 0 and $error == 0)}' > "${OUTPUT_DIR}/25-verify-centralized-connectivity-reset-summary.json"

# Report the verification totals.
printf 'Summary: PASS=%s FAIL=%s ERROR=%s\n' "${PASS_COUNT}" "${FAIL_COUNT}" "${ERROR_COUNT}"

# Print the saved report location.
printf 'Saved report: %s\n' "${REPORT_FILE}"

# Return nonzero if any recorded resource remains or a check could not be completed.
[ "${FAIL_COUNT}" -eq 0 ] && [ "${ERROR_COUNT}" -eq 0 ]

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
