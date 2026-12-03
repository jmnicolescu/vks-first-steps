#!/usr/bin/env bash
#-------------+-----------------------------------------------------------------------------+
# Script Name | 25-verify-centralized-connectivity-reset.sh                                 |
# Updated     | 2026-12-03                                                                  |
# Version     | 1.16                                                                        |
# VCF Version | 9.1.1                                                                       |
# Description | Verify all deletion targets saved by cleanup scripts 21 through 24.         |
#-------------+-----------------------------------------------------------------------------+

#-------------+-----------------------------------------------------------------------------+
# Requirement | Details                                                                     |
#-------------+-----------------------------------------------------------------------------+
# Runtime     | Bash 3.2+; curl 7.76+; jq 1.6+; tee.                                        |
# Inputs      | Script-named deletion target JSON from scripts 21-24.                       |
# Selection   | Today's cleanup target lists; empty file settings select latest runs.       |
# Access      | Read access to the configured NSX/vCenter targets over HTTPS.               |
# Scope       | Read-only resource checks plus vCenter session login/logout.                |
# Checks      | Typed absence responses; paginated NSX deletion-pending inventory.          |
# Targets     | API paths and IDs come from saved cleanup entries, not embedded lab values. |
# Output      | Script-named TXT and JSON directly in output-YYYY-MM-DD/.                   |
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

# Select today's saved output directory.
OUTPUT_TODAY=output-${DATE}

# Read today's cleanup target lists.
DELETE_TARGETS_21_FILE=${SCRIPT_DIR}/${OUTPUT_TODAY}/21-remove-vpc-connectivity-profile-delete-targets.json
DELETE_TARGETS_22_FILE=${SCRIPT_DIR}/${OUTPUT_TODAY}/22-remove-edge-cluster-delete-targets.json
DELETE_TARGETS_23_FILE=${SCRIPT_DIR}/${OUTPUT_TODAY}/23-remove-edge-uplink-port-groups-delete-targets.json
DELETE_TARGETS_24_FILE=${SCRIPT_DIR}/${OUTPUT_TODAY}/24-remove-vpc-ip-blocks-delete-targets.json

# Keep reports and configuration evidence private.
umask 077

# Capture one local date for this report.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Save this script's files directly in the daily directory.
OUTPUT_DIR=${SCRIPT_DIR}/${OUTPUT_TODAY}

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
    # Select an explicitly configured file when present.
    case ${SCRIPT_NUMBER} in
        21) SOURCE_SCRIPT=21-remove-vpc-connectivity-profile; TARGETS_FILE=${DELETE_TARGETS_21_FILE} ;;
        22) SOURCE_SCRIPT=22-remove-edge-cluster; TARGETS_FILE=${DELETE_TARGETS_22_FILE} ;;
        23) SOURCE_SCRIPT=23-remove-edge-uplink-port-groups; TARGETS_FILE=${DELETE_TARGETS_23_FILE} ;;
        24) SOURCE_SCRIPT=24-remove-vpc-ip-blocks; TARGETS_FILE=${DELETE_TARGETS_24_FILE} ;;
    esac

    # Locate the latest attempt without silently falling back to an older completed run.
    if [ -z "${TARGETS_FILE}" ]; then
        # Find this producer's target lists in date order.
        TARGET_FILES=("${SCRIPT_DIR}"/output-????-??-??/${SOURCE_SCRIPT}-delete-targets.json)

        # Select the most recent daily target-list file.
        TARGETS_FILE=${TARGET_FILES[${#TARGET_FILES[@]}-1]}
    fi

    # Require the source file before performing an audit with incomplete expectations.
    if [ ! -r "${TARGETS_FILE}" ]; then
        # Identify the input that must be selected or restored.
        printf 'ERROR  Missing cleanup target list: %s; set DELETE_TARGETS_%s_FILE.\n' "${TARGETS_FILE}" "${SCRIPT_NUMBER}"
        # Do not certify deletion when the target list is unavailable.
        exit 1
    fi

    # Validate the operation records without assuming particular resource IDs or counts.
    TARGETS=$(jq -e --arg script "${SCRIPT_NUMBER}" '
        if type != "array" then error("Expected an array of deletion targets") else . end |
        if all(.[];
          (.path | type) == "string" and (.path | test("[[:space:]?#]|[.][.]|//") | not) and
          (if $script == "23" then .method == "POST" and
             (.path | test("^/DistributedVirtualPortgroup/[^/]+/Destroy_Task$"))
           else .method == "DELETE" and (.path | test("^/(infra|orgs)/.+")) end))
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
        NOTE='The recorded resource still exists.'
    elif [ "${SERVICE}" = vcenter ]; then
        # Accept only a typed missing-object fault, never a generic HTTP or permission error.
        if { [ "${HTTP_STATUS}" = 404 ] || [ "${HTTP_STATUS}" = 500 ]; } &&
            jq -e 'any(.. | objects; ._typeName? == "ManagedObjectNotFound")' <<< "${BODY}" >/dev/null 2>&1; then
            STATUS=PASS
            NOTE='vCenter confirms the recorded object is missing.'
        fi
    elif [ "${HTTP_STATUS}" = 404 ] && jq -e '.error_code == 600' <<< "${BODY}" >/dev/null 2>&1; then
        # Derive the parent collection from the saved resource path.
        COLLECTION_PATH=${API_PATH%/*}
        INVENTORY_TARGET=${API_PATH}
        CURSOR=''
        STATUS=PASS
        NOTE='Policy resource absent; checking deletion-pending inventory.'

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

            # A typed missing parent also confirms the child is absent from its collection.
            if [ "${PAGE_STATUS}" = 404 ] && jq -e '.error_code == 600' <<< "${PAGE_BODY}" >/dev/null 2>&1; then
                NOTE='Recorded resource and parent collection are absent.'
                break
            fi

            # NSX reports an invalid parent when a deleted ancestor prevents child enumeration.
            if [ "${PAGE_STATUS}" = 400 ] && jq -e '.error_code == 500012' <<< "${PAGE_BODY}" >/dev/null 2>&1; then
                # Extract the invalid parent named by NSX, without treating all HTTP 400 responses as absence.
                INVALID_PARENT=$(jq -r 'try (.error_message | capture("path=\\[(?<path>[^]]+)\\]") | .path) catch ""' <<< "${PAGE_BODY}")

                # Select only a strict ancestor recorded in these cleanup targets.
                ANCESTOR=$(jq -r --arg invalid "${INVALID_PARENT}" --arg target "${INVENTORY_TARGET}" '
                    [.[] | select(.service == "nsx") | .read_path as $path |
                      select($invalid != "" and ($target | startswith($invalid + "/")) and
                        ($invalid == $path or ($invalid | startswith($path + "/"))) and
                        ($target | startswith($path + "/"))) | .read_path] |
                    unique | sort_by(length) | last // empty' <<< "${CHECKS}")

                # Verify that saved ancestor is absent from its collection, including pending deletion.
                if [ -n "${ANCESTOR}" ]; then
                    INVENTORY_TARGET=${ANCESTOR}
                    COLLECTION_PATH=${ANCESTOR%/*}
                    CURSOR=''
                    continue
                fi
            fi

            # Reject unreadable or malformed inventory rather than reporting a false pass.
            if [ "${PAGE_STATUS}" != 200 ] || ! jq -e '(.results | type) == "array"' <<< "${PAGE_BODY}" >/dev/null 2>&1; then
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
                NOTE="Recorded resource absent; checked active and deletion-pending inventory for ${INVENTORY_TARGET}."
                break
            fi

            # Stop an incomplete inventory walk if the cursor does not advance.
            if [ "${NEXT_CURSOR}" = "${CURSOR}" ]; then
                STATUS=ERROR
                NOTE='Inventory pagination did not advance.'
                break
            fi

            # Advance to the next page.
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
    jq -r '"\(.status)  [\(.script)] \(.target_path) (HTTP \(.http_status))",
        (if .status == "PASS" then empty else "  " + .note end)' <<< "${RESULT}"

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

# Report the verification totals and evidence location.
printf 'Summary: PASS=%s FAIL=%s ERROR=%s\nOutput: %s\n' "${PASS_COUNT}" "${FAIL_COUNT}" "${ERROR_COUNT}" "${OUTPUT_DIR}"

# Limit the conclusion to the entries recorded by the selected cleanup runs.
echo 'Scope: saved deletion targets, NSX deletion-pending inventory and recorded vCenter objects; no historical baseline or packet tests.'

# Print the saved report location.
printf 'Saved report: %s\n' "${REPORT_FILE}"

# Return nonzero if any recorded resource remains or a check could not be completed.
[ "${FAIL_COUNT}" -eq 0 ] && [ "${ERROR_COUNT}" -eq 0 ]

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
