#!/usr/bin/env bash
#---------------+----------------------------------------------------------------------------+
# Script Name   | 25-verify-distributed-connectivity-reset.sh                                |
# Updated       | 2026-12-03                                                                 |
# Version       | 1.6                                                                        |
# VCF Version   | 9.1.1                                                                      |
# Description   | Verify distributed cleanup scripts 21-24 and retained defaults.            |
#---------------+----------------------------------------------------------------------------+

#---------------+----------------------------------------------------------------------------+
# Requirement   | Details                                                                    |
#---------------+----------------------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS or Linux.                                               |
# Tools         | curl 7.76+ and jq 1.6+, and tee.                                           |
# Inputs        | Same-day cleanup evidence from scripts 21-24.                              |
# Selection     | Explicit local file variables select the cleanup evidence.                 |
# Access        | Read access to the configured NSX/vCenter targets over HTTPS.              |
# Scope         | Read-only reset/absence checks and vCenter login/logout.                   |
# Checks        | Typed absence responses; paginated NSX deletion-pending inventory.         |
# Targets       | Saved NSX paths and appliance VM names; no fixed resource IDs.             |
# Limits        | Source files have no appliance identity; configure the matching endpoints. |
# TLS           | curl -k accepts the configured appliance certificates.                     |
# Output        | Script-named TXT, JSON and JSONL directly in output-YYYY-MM-DD/.           |
#---------------+----------------------------------------------------------------------------+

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
REPORT_FILE=${OUTPUT_DIR}/25-verify-distributed-connectivity-reset.txt

# Capture standard output and errors while preserving the script exit status.
{
# Timestamp this run for report metadata.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Select today's saved evidence from cleanup scripts 21-24.
PROFILE_BEFORE_FILE=${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-before.json
DELETE_TARGETS_22_FILE=${OUTPUT_DIR}/22-delete-vna-cluster-delete-targets.json
NODES_BEFORE_FILE=${OUTPUT_DIR}/22-delete-vna-cluster-nodes-before.json
DELETE_TARGETS_23_FILE=${OUTPUT_DIR}/23-delete-vpc-ip-blocks-delete-targets.json
DELETE_TARGETS_24_FILE=${OUTPUT_DIR}/24-delete-external-connection-delete-targets.json

# Initialize evidence before loading inputs so an interrupted run cannot retain old results.
printf '[]\n' > "${OUTPUT_DIR}/25-verify-distributed-connectivity-reset-checks.json"

# Start a fresh result stream.
: > "${OUTPUT_DIR}/25-verify-distributed-connectivity-reset-results.jsonl"

# Mark this report incomplete until the audit finishes.
printf '{"complete":false}\n' > "${OUTPUT_DIR}/25-verify-distributed-connectivity-reset-summary.json"

# Identify the report and its start time.
printf 'Report: %s\nStarted: %s\n' "${REPORT_FILE}" "${RUN_TIMESTAMP}"

# Start the plan with the retained default profile reset check.
PROFILE_BEFORE=$(jq -e 'select(.is_default == true and (.path|type)=="string")' "${PROFILE_BEFORE_FILE}")

# Record the profile path and retained transit gateway.
CHECKS=$(jq -n --argjson profile "${PROFILE_BEFORE}" --arg source "${PROFILE_BEFORE_FILE}" '
    [{script:"21",source_file:$source,target_path:$profile.path,read_path:$profile.path,
      name:"Default profile reset",service:"nsx",mode:"profile",expected_tgw:$profile.transit_gateway_path}]')

# Load exact deletion targets saved by scripts 22-24.
for SCRIPT_NUMBER in 22 23 24; do
    # Select each producer's current output format.
    case ${SCRIPT_NUMBER} in
        22) TARGETS_FILE=${DELETE_TARGETS_22_FILE} ;;
        23) TARGETS_FILE=${DELETE_TARGETS_23_FILE} ;;
        24) TARGETS_FILE=${DELETE_TARGETS_24_FILE} ;;
    esac

    # Normalize and validate recorded targets without guessing IDs.
    TARGETS=$(jq -e --arg script ${SCRIPT_NUMBER} '
        if type!="array" or length==0 then error("Missing cleanup targets") else . end |
        map(if $script=="22" and type=="string" then {method:"DELETE",path:.} else . end) |
        if all(.[]; .method=="DELETE" and (.path|type)=="string"
          and (.path|test("^/(infra|orgs)/.+"))
          and (.path|test("[[:space:]?#]|[.][.]|//")|not))
        then . else error("Invalid deletion target") end' "${TARGETS_FILE}")

    # Append absence checks for each saved target.
    CHECKS=$(jq -n --argjson checks "${CHECKS}" --argjson targets "${TARGETS}" \
        --arg script ${SCRIPT_NUMBER} --arg source "${TARGETS_FILE}" '
        $checks + [$targets[] | {script:$script,source_file:$source,target_path:.path,
          read_path:.path,name:.path,service:"nsx",mode:"absent"}]')

    # Identify the saved target source.
    printf 'Script %s targets: %s\n' "${SCRIPT_NUMBER}" "${TARGETS_FILE}"
done

# Load the saved appliance names for a separate vCenter VM absence check.
NODES=$(jq -e 'select((.results|type)=="array" and (.results|length)>0)' "${NODES_BEFORE_FILE}")

# Add VM inventory checks using saved appliance display names.
CHECKS=$(jq -n --argjson checks "${CHECKS}" --argjson nodes "${NODES}" --arg source "${NODES_BEFORE_FILE}" '
    $checks + [$nodes.results[] |
      {script:"22",source_file:$source,target_path:.hostname,
       name:("VNA VM "+.display_name),service:"vcenter",mode:"vm",
       read_path:("/api/vcenter/vm?names="+(.display_name|@uri))}]')

# Save the source paths and exact target entries used for this verification.
jq . <<< "${CHECKS}" > "${OUTPUT_DIR}/25-verify-distributed-connectivity-reset-checks.json"

# Initialize the result totals and optional vCenter inspection session.
PASS_COUNT=0
FAIL_COUNT=0
ERROR_COUNT=0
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

    # Select profile reset or resource absence verification.
    MODE=$(jq -r '.mode' <<< "${CHECK}")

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

    # Verify retained defaults independently from deleted resources.
    if [ "${MODE}" = profile ]; then
        # Require a successful live profile read and compare reset settings.
        if [ "${HTTP_STATUS}" = 200 ]; then
            STATUS=FAIL
            NOTE='Default profile settings are not fully reset.'
            if jq -e --argjson check "${CHECK}" '
                .is_default==true and .marked_for_delete!=true
                and .transit_gateway_path==$check.expected_tgw
                and (.external_ip_blocks//[]|length)==0
                and (.private_tgw_ip_blocks//[]|length)==0
                and (.service_gateway.edge_cluster_paths//[]|length)==0
                and .service_gateway.enable==false
                and .service_gateway.nat_config.enable_default_snat==false
                and (.service_gateway.nat_config.auto_snat_ip_block//"")==""
                ' <<< "${BODY}" >/dev/null 2>&1; then
                STATUS=PASS
                NOTE='Default profile retained with references cleared and services disabled.'
            fi
        fi
    elif [ "${SERVICE}" = vcenter ]; then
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
                    [.[] | select(.service == "nsx" and .mode == "absent") | .read_path as $path |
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
    jq -c . <<< "${RESULT}" >> "${OUTPUT_DIR}/25-verify-distributed-connectivity-reset-results.jsonl"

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
    '{complete:true,pass:$pass,fail:$fail,error:$error,verified:($fail == 0 and $error == 0)}' > "${OUTPUT_DIR}/25-verify-distributed-connectivity-reset-summary.json"

# Report the verification totals and evidence location.
printf 'Summary: PASS=%s FAIL=%s ERROR=%s\nOutput: %s\n' "${PASS_COUNT}" "${FAIL_COUNT}" "${ERROR_COUNT}" "${OUTPUT_DIR}"

# Print the saved report location.
printf 'Saved report: %s\n' "${REPORT_FILE}"

# Return nonzero if any recorded resource remains or a check could not be completed.
[ "${FAIL_COUNT}" -eq 0 ] && [ "${ERROR_COUNT}" -eq 0 ]

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
