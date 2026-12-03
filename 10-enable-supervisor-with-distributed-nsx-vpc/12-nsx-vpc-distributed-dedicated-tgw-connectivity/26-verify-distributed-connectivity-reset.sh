#!/usr/bin/env bash
#-------------+----------------------------------------------------------------+
# Script Name | 26-verify-distributed-connectivity-reset.sh                    |
# Updated     | 2026-12-03                                                     |
# Version     | 1.9                                                            |
# VCF Version | 9.1.1                                                          |
# Description | Verify resource deletions recorded by cleanup scripts 21-25.   |
#-------------+----------------------------------------------------------------+

#-------------+----------------------------------------------------------------+
# Requirement | Details                                                        |
#-------------+----------------------------------------------------------------+
# Runtime     | Bash 3.2+, curl 7.76+, jq 1.6+ and tee.                        |
# Inputs      | Saved delete plans from 21-25 and VNA evidence from 23 or 13. |
# Selection   | Explicit evidence paths; defaults use the current local date.  |
# Access      | NSX inventory read and vCenter VM inventory/session access.    |
# Scope       | Read-only verification; vCenter session login/logout only.     |
# Checks      | Profiles, gateway, attachments, VNA, IP blocks and connection. |
# Evidence    | Missing or invalid evidence is reported as an error.            |
# Output      | Script-named TXT/JSON files directly in output-YYYY-MM-DD/.    |
# TLS         | curl -k accepts the configured appliance certificates.         |
#-------------+----------------------------------------------------------------+

# Stop on unexpected local command failures.
set -e

# Return failure if verification or report writing fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'
CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=60

VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'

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
REPORT_FILE=${OUTPUT_DIR}/26-verify-distributed-connectivity-reset.txt

# Capture standard output and errors while preserving the script exit status.
{
# Timestamp this run for report metadata.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Select saved evidence from the distributed cleanup scripts.
DELETE_TARGETS_21_FILE=${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-profile-delete-request.json
DELETE_TARGETS_22_FILE=${OUTPUT_DIR}/22-delete-distributed-transit-gateway-delete-plan.json
DELETE_TARGETS_23_FILE=${OUTPUT_DIR}/23-delete-vna-cluster-delete-targets.json
NODES_BEFORE_FILE=${OUTPUT_DIR}/23-delete-vna-cluster-nodes-before.json
VNA_STATUS_FILE=${OUTPUT_DIR}/13-add-vna-cluster-cluster-status.json
DELETE_TARGETS_24_FILE=${OUTPUT_DIR}/24-delete-vpc-ip-blocks-delete-targets.json
DELETE_TARGETS_25_FILE=${OUTPUT_DIR}/25-delete-external-connection-delete-targets.json

# Initialize evidence before loading inputs so an interrupted run cannot retain old results.
printf '[]\n' > "${OUTPUT_DIR}/26-verify-distributed-connectivity-reset-checks.json"

# Start a fresh result stream.
: > "${OUTPUT_DIR}/26-verify-distributed-connectivity-reset-results.jsonl"

# Mark this report incomplete until the audit finishes.
printf '{"complete":false}\n' > "${OUTPUT_DIR}/26-verify-distributed-connectivity-reset-summary.json"

# Identify the report and its start time.
printf 'Report: %s\nStarted: %s\n' "${REPORT_FILE}" "${RUN_TIMESTAMP}"

# Initialize independent checks and input errors.
CHECKS='[]'
INPUT_ERRORS=0

# When script 23 has no capture, recover the exact VNA paths and VM names from script 13's status.
VNA_STATUS=null
if [ ! -e "${DELETE_TARGETS_23_FILE}" ] || [ ! -e "${NODES_BEFORE_FILE}" ]; then
    # Require named, distinct appliances with paths under one recorded cluster.
    VNA_STATUS=$(jq -ce '
        def valid_member:
            (.display_name | type == "string" and length > 0)
            and (.appliance_path | type == "string" and
                test("^/infra/sites/[A-Za-z0-9_.-]+/enforcement-points/[A-Za-z0-9_.-]+/virtual-network-appliance-clusters/[A-Za-z0-9_.-]+/virtual-network-appliances/[A-Za-z0-9_.-]+$")
                and (contains("..") | not));
        .member_status as $members |
        if ($members | type) != "array" or ($members | length) == 0
           or (all($members[]; valid_member) | not)
        then error("Incomplete VNA appliance status") else . end |
        [$members[].appliance_path | split("/") | .[0:-2] | join("/")] | unique |
        if length != 1 or ([$members[].appliance_path] | unique | length) != ($members | length)
           or ([$members[].display_name] | unique | length) != ($members | length)
        then error("VNA appliance identities are inconsistent")
        else {targets:([$members[].appliance_path] + .), nodes:{results:[$members[] | {display_name}]}} end
        ' "${VNA_STATUS_FILE}" 2>/dev/null) || VNA_STATUS=null
fi

# Load the exact deletion requests from all five cleanup scripts.
for SCRIPT_NUMBER in 21 22 23 24 25; do
    # Select each producer's current output format.
    case ${SCRIPT_NUMBER} in
        21) TARGETS_FILE=${DELETE_TARGETS_21_FILE} ;;
        22) TARGETS_FILE=${DELETE_TARGETS_22_FILE} ;;
        23) TARGETS_FILE=${DELETE_TARGETS_23_FILE} ;;
        24) TARGETS_FILE=${DELETE_TARGETS_24_FILE} ;;
        25) TARGETS_FILE=${DELETE_TARGETS_25_FILE} ;;
    esac

    # Prefer script 23's saved targets and fall back to the validated deployment paths when absent.
    TARGET_INPUT=("${TARGETS_FILE}")
    SAVED_TARGETS=''
    if [ "${SCRIPT_NUMBER}" = 23 ] && [ ! -e "${TARGETS_FILE}" ] && [ "${VNA_STATUS}" != null ]; then
        TARGETS_FILE=${VNA_STATUS_FILE}
        TARGET_INPUT=()
        SAVED_TARGETS=$(jq -c '.targets' <<< "${VNA_STATUS}")
    fi

    # Normalize the single request, gateway plan, VNA path list and other target lists.
    if TARGETS=$(jq -e --arg script ${SCRIPT_NUMBER} '
        if $script == "21" and type == "object" then [.] else . end |
        if type != "array" or length == 0 then error("Missing cleanup targets") else . end |
        map(if $script == "23" and type == "string" then {method:"DELETE",path:.} else . end) |
        if all(.[]; .method == "DELETE" and (.path | type) == "string"
          and (.path | test("^/(infra|orgs)/.+"))
          and (.path | test("[[:space:]?#]|[.][.]|//") | not))
        then . else error("Invalid deletion target") end' "${TARGET_INPUT[@]}" <<< "${SAVED_TARGETS}"); then
        # Append absence checks while retaining the producer and evidence filename.
        CHECKS=$(jq -n --argjson checks "${CHECKS}" --argjson targets "${TARGETS}" \
            --arg script ${SCRIPT_NUMBER} --arg source "${TARGETS_FILE}" '
            $checks + [$targets[] | {script:$script,source_file:$source,target_path:.path,
              read_path:.path,name:.path,service:"nsx",mode:"absent"}]')
    else
        # Record missing or invalid evidence and continue checking the other scripts.
        jq -cn --arg script ${SCRIPT_NUMBER} --arg source "${TARGETS_FILE}" '
            {script:$script,source_file:$source,target_path:$source,service:"local",mode:"input",
             status:"ERROR",http_status:"",note:"Missing or invalid cleanup target file"}' \
            >> "${OUTPUT_DIR}/26-verify-distributed-connectivity-reset-results.jsonl"

        # Include the evidence error in the final summary.
        INPUT_ERRORS=$((INPUT_ERRORS + 1))

        # Identify the file that needs a successful cleanup capture.
        printf 'ERROR  [%s] Missing or invalid cleanup targets: %s\n' "${SCRIPT_NUMBER}" "${TARGETS_FILE}"
    fi
done

# Prefer script 23's saved appliance identities and use script 13's VM names when absent.
NODE_INPUT=("${NODES_BEFORE_FILE}")
SAVED_NODES=''
if [ ! -e "${NODES_BEFORE_FILE}" ] && [ "${VNA_STATUS}" != null ]; then
    NODES_BEFORE_FILE=${VNA_STATUS_FILE}
    NODE_INPUT=()
    SAVED_NODES=$(jq -c '.nodes' <<< "${VNA_STATUS}")
fi

# Load saved appliance identities for independent vCenter VM absence checks.
if NODES=$(jq -e '
    if (.results | type) == "array" and (.cursor // "") == ""
       and all(.results[]; (.display_name | type) == "string" and (.display_name | length) > 0
                           and ((.hostname // .display_name) | type == "string" and length > 0))
    then . else error("Incomplete appliance identity inventory") end' "${NODE_INPUT[@]}" <<< "${SAVED_NODES}"); then
    # Add one VM lookup per saved appliance name.
    CHECKS=$(jq -n --argjson checks "${CHECKS}" --argjson nodes "${NODES}" --arg source "${NODES_BEFORE_FILE}" '
        $checks + [$nodes.results[] |
          {script:"23",source_file:$source,target_path:(.hostname // .display_name),
           name:("VNA VM "+.display_name),service:"vcenter",mode:"vm",
           read_path:("/api/vcenter/vm?names="+(.display_name|@uri))}]')
else
    # Preserve an appliance evidence error without skipping the NSX checks.
    jq -cn --arg source "${NODES_BEFORE_FILE}" '
        {script:"23",source_file:$source,target_path:$source,service:"local",mode:"input",
         status:"ERROR",http_status:"",note:"Missing or invalid appliance identity inventory"}' \
        >> "${OUTPUT_DIR}/26-verify-distributed-connectivity-reset-results.jsonl"

    # Include the appliance evidence error in the totals.
    INPUT_ERRORS=$((INPUT_ERRORS + 1))

    # Identify the missing or invalid appliance evidence.
    printf 'ERROR  [23] Missing or invalid appliance inventory: %s\n' "${NODES_BEFORE_FILE}"
fi

# Save the source paths and exact target entries used for this verification.
jq . <<< "${CHECKS}" > "${OUTPUT_DIR}/26-verify-distributed-connectivity-reset-checks.json"

# Initialize the result totals and optional vCenter inspection session.
PASS_COUNT=0
FAIL_COUNT=0
ERROR_COUNT=${INPUT_ERRORS}
SESSION_ID=''
LOGIN_STATUS=000

# Open a vCenter inspection session only when the saved targets include appliance names.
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

    # Read vCenter VM inventory using the saved appliance name.
    if [ "${SERVICE}" = vcenter ]; then
        # Query only after a successful inspection login.
        if { [ "${LOGIN_STATUS}" = 200 ] || [ "${LOGIN_STATUS}" = 201 ]; } && [ -n "${SESSION_ID}" ]; then
            # Read the recorded VM name.
            RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
                -H "vmware-api-session-id: ${SESSION_ID}" \
                https://${VCENTER}${API_PATH} \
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

    # Check VNA VM inventory separately from NSX resource absence.
    if [ "${SERVICE}" = vcenter ]; then
        # Only a valid empty VM result confirms no VM with the recorded name remains.
        if [ "${HTTP_STATUS}" = 200 ] && jq -e 'type=="array"' <<< "${BODY}" >/dev/null 2>&1; then
            STATUS=FAIL
            NOTE='A VM with the recorded appliance name remains.'
            if jq -e 'length==0' <<< "${BODY}" >/dev/null; then
                STATUS=PASS
                NOTE='No VM with the recorded appliance name remains.'
            fi
        fi
    elif [ "${HTTP_STATUS}" = 200 ] && jq -e 'type=="object"' <<< "${BODY}" >/dev/null 2>&1; then
        STATUS=FAIL
        NOTE='The recorded resource still exists.'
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

            # Verify a recorded ancestor when its deletion prevents child enumeration.
            if { [ "${PAGE_STATUS}" = 404 ] && jq -e '.error_code == 600' <<< "${PAGE_BODY}" >/dev/null 2>&1; } ||
               { [ "${PAGE_STATUS}" = 400 ] && jq -e '.error_code == 500012' <<< "${PAGE_BODY}" >/dev/null 2>&1; }; then
                # Read an invalid parent only for NSX's specific invalid-parent error.
                INVALID_PARENT=$(jq -r 'try (.error_message | capture("path=\\[(?<path>[^]]+)\\]") | .path) catch ""' <<< "${PAGE_BODY}")

                # Select a strict saved ancestor; never treat a missing collection alone as proof.
                ANCESTOR=$(jq -r --arg invalid "${INVALID_PARENT}" --arg target "${INVENTORY_TARGET}" --arg http ${PAGE_STATUS} '
                    [.[] | select(.service == "nsx" and .mode == "absent") | .read_path as $path |
                      select(($target | startswith($path + "/")) and
                        ($http == "404" or ($invalid != "" and ($target | startswith($invalid + "/")) and
                          ($invalid == $path or ($invalid | startswith($path + "/")))))) | .read_path] |
                    unique | sort_by(length) | last // empty' <<< "${CHECKS}")

                # Check the ancestor's collection, including deletion-pending objects.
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
    jq -c . <<< "${RESULT}" >> "${OUTPUT_DIR}/26-verify-distributed-connectivity-reset-results.jsonl"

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
        jq -cn '{script:"26",service:"vcenter",mode:"session",status:"ERROR",
            target_path:"/api/session",note:"vCenter session logout failed"}' \
            >> "${OUTPUT_DIR}/26-verify-distributed-connectivity-reset-results.jsonl"
        echo 'ERROR  vCenter session logout failed.' 
    fi
fi

# Save result totals alongside the per-target evidence.
jq -n --argjson pass "${PASS_COUNT}" --argjson fail "${FAIL_COUNT}" --argjson error "${ERROR_COUNT}" \
    '{complete:true,pass:$pass,fail:$fail,error:$error,verified:($fail == 0 and $error == 0)}' > "${OUTPUT_DIR}/26-verify-distributed-connectivity-reset-summary.json"

# Report the verification totals and evidence location.
printf 'Summary: PASS=%s FAIL=%s ERROR=%s\nOutput: %s\n' "${PASS_COUNT}" "${FAIL_COUNT}" "${ERROR_COUNT}" "${OUTPUT_DIR}"

# Print the saved report location.
printf 'Saved report: %s\n' "${REPORT_FILE}"

# Return nonzero if any recorded resource remains or a check could not be completed.
[ "${FAIL_COUNT}" -eq 0 ] && [ "${ERROR_COUNT}" -eq 0 ]

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
