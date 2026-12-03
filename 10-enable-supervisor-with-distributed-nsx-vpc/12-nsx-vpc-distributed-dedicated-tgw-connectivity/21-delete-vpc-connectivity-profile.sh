#!/usr/bin/env bash
#-------------+------------------------------------------------------------------+
# Script Name | 21-delete-vpc-connectivity-profile.sh                            |
# Updated     | 2026-12-03                                                       |
# Version     | 1.8                                                              |
# VCF Version | 9.1.1                                                            |
# Description | Delete the dedicated connectivity profile created by script 15.  |
#-------------+------------------------------------------------------------------+

#-------------+------------------------------------------------------------------+
# Requirement | Details                                                          |
#-------------+------------------------------------------------------------------+
# Runtime     | Bash 3.2+, curl 7.76+ and jq 1.6+; tee.                          |
# Inputs      | Local NSX credentials; profile and gateway names from script 15. |
# Access      | NSX HTTPS; profile, gateway and VPC read access; profile delete. |
# Usage       | ./21-delete-vpc-connectivity-profile.sh                          |
# Removal     | Delete only the named profile; refuse VPC dependencies.          |
# Retained    | Transit gateway, attachment, IP blocks and VNA cluster.          |
# TLS         | curl -k accepts the lab appliance certificate.                   |
# Output      | Script-named TXT/JSON files directly in output-YYYY-MM-DD/.      |
#-------------+------------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'

CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=60
PROJECT_NAME=Default
PROFILE_NAME=distributed-tgw-connectivity-profile
TRANSIT_GATEWAY_NAME='Distributed TGW'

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
REPORT_FILE=${OUTPUT_DIR}/21-delete-vpc-connectivity-profile.txt

# Capture standard output and errors while preserving the script exit status.
{
# Discover the profile and required resources in order.
KINDS=(orgs projects vpc-connectivity-profiles transit-gateways vpcs)

# Collect complete inventories in dependency order.
for KIND in "${KINDS[@]}"; do
    # Select each collection using discovered parent references.
    case ${KIND} in
        orgs) COLLECTION=/orgs ;;
        projects) COLLECTION=${ORG_PATH}/projects ;;
        *) COLLECTION=${PROJECT_PATH}/${KIND} ;;
    esac

    # Initialize inventory pagination.
    INVENTORY='[]'
    CURSOR=''

    # Follow the server cursor until all results are collected.
    while :; do
        # Add a cursor only when the server provides one.
        QUERY=()
        if [ -n "${CURSOR}" ]; then
            # Select the next inventory page.
            QUERY=(--data-urlencode "cursor=${CURSOR}")
        fi

        # Read one page.
        PAGE=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${COLLECTION} "${QUERY[@]}")

        # Append results and reject malformed inventory.
        INVENTORY=$(jq -en --argjson rows "${INVENTORY}" --argjson page "${PAGE}" '
            if ($page.results | type) == "array" then $rows + $page.results
            else error("Missing inventory results") end')

        # Read the next cursor.
        NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

        # Finish after the last page.
        [ -n "${NEXT_CURSOR}" ] || break

        # Stop if pagination does not advance.
        [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

        # Advance the cursor.
        CURSOR=${NEXT_CURSOR}
    done

    # Resolve unique active resources.
    case ${KIND} in
        orgs)
            # Require the single visible organization.
            ORG_PATH=$(jq -er '[.[] | select(.marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")
            ;;
        projects)
            # Resolve the Default project by name and default flag.
            PROJECT_PATH=$(jq -er --arg name ${PROJECT_NAME} '[.[] | select(.display_name == $name and .default == true and .marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")
            ;;
        vpc-connectivity-profiles)
            # Match script 15 by exact name and reject ambiguous or default profiles.
            PROFILE=$(jq -ec --arg name ${PROFILE_NAME} '
                [.[] | select(.display_name == $name)] |
                if length > 1 then error("Ambiguous connectivity profile: " + $name)
                elif length == 1 and .[0].is_default == true then error("Refusing to delete a system default profile")
                else .[0] // {} end' <<< "${INVENTORY}")

            # Finish successfully if the named profile is already absent.
            if [ "${PROFILE}" = '{}' ]; then
                # Report the absent profile.
                echo "Connectivity profile ${PROFILE_NAME} is already absent."
                exit 0
            fi

            # Require a profile path within the selected project.
            PROFILE_PATH=$(jq -er --arg parent "${PROJECT_PATH}/vpc-connectivity-profiles/" '
                select(.resource_type == "VpcConnectivityProfile") |
                .path | select(type == "string" and startswith($parent))' <<< "${PROFILE}")
            ;;
        transit-gateways)
            # Resolve the same dedicated gateway selected by script 15.
            TGW_PATH=$(jq -er --arg name "${TRANSIT_GATEWAY_NAME}" '
                [.[] | select(.display_name == $name and .is_default != true and .marked_for_delete != true)] |
                if length == 1 then .[0].path | select(type == "string" and startswith("/"))
                else error("Missing or ambiguous transit gateway: " + $name) end' <<< "${INVENTORY}")

            # Stop if the named profile belongs to another gateway.
            jq -e --arg tgw ${TGW_PATH} '.transit_gateway_path == $tgw' <<< "${PROFILE}" >/dev/null
            ;;
        vpcs)
            # Retain VPC paths for attachment checks.
            VPC_PATHS=$(jq -er '[.[] | .path | if type == "string" and startswith("/") then . else error("Invalid VPC path") end] | join("\n")' <<< "${INVENTORY}")
            ;;
    esac
done

# Visit each VPC in the selected project.
for VPC_PATH in ${VPC_PATHS}; do
    # Start attachment pagination.
    CURSOR=''

    # Check all attachment pages.
    while :; do
        # Select the next page when present.
        QUERY=()
        if [ -n "${CURSOR}" ]; then
            # Add the supplied cursor.
            QUERY=(--data-urlencode "cursor=${CURSOR}")
        fi

        # Read VPC attachments.
        PAGE=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${VPC_PATH}/attachments "${QUERY[@]}")

        # Stop if the profile is in use or attachment data is incomplete.
        jq -e --arg profile ${PROFILE_PATH} '
            if (.results | type) != "array" then error("Missing attachments")
            elif any(.results[]; .vpc_connectivity_profile == $profile or .vpc_connectivity_profile == null)
            then error("Profile has VPC dependencies or incomplete attachments")
            else true end' <<< "${PAGE}" >/dev/null

        # Read the next cursor.
        NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

        # Finish after the last page.
        [ -n "${NEXT_CURSOR}" ] || break

        # Stop if pagination does not advance.
        [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

        # Advance the cursor.
        CURSOR=${NEXT_CURSOR}
    done
done

# Save the current profile immediately before deletion.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${PROFILE_PATH} \
    -o "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-profile-before.json"

# Recheck the exact identity and gateway association before deletion.
jq -e --arg name ${PROFILE_NAME} --arg path ${PROFILE_PATH} --arg tgw ${TGW_PATH} '
    .resource_type == "VpcConnectivityProfile" and .display_name == $name
    and .path == $path and .is_default != true and .transit_gateway_path == $tgw' \
    "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-profile-before.json" >/dev/null

# Record the exact delete method and target without inventing a request body.
jq -n --arg path ${PROFILE_PATH} --arg manager ${NSX_MANAGER} '
    {method:"DELETE", path:$path, url:("https://"+$manager+"/policy/api/v1"+$path)}' \
    > "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-profile-delete-request.json"

# Delete the dedicated profile unless deletion is already pending.
if ! jq -e '.marked_for_delete == true' "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-profile-before.json" >/dev/null; then
    # Remove only the profile created by script 15.
    curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X DELETE https://${NSX_MANAGER}/policy/api/v1${PROFILE_PATH} \
        -o "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-profile-delete-response.json"
fi

# Read the profile once to distinguish removal from pending deletion or HTTP errors.
HTTP_STATUS=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${PROFILE_PATH} \
    -o "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-profile-after.json" --write-out '%{http_code}')

# Report removal only when NSX returns Not Found.
case ${HTTP_STATUS} in
    404)
        # Confirm the dedicated profile is absent.
        echo "Removed connectivity profile ${PROFILE_NAME}."
        ;;
    200)
        # Show the remaining profile and return nonzero until deletion completes.
        jq '{display_name, path, marked_for_delete}' "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-profile-after.json"
        echo "Connectivity profile ${PROFILE_NAME} is still present; rerun script 21 to verify removal."
        exit 1
        ;;
    *)
        # Preserve the response and report the failed verification.
        echo "Profile removal verification failed: HTTP ${HTTP_STATUS}." >&2
        exit 1
        ;;
esac

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
