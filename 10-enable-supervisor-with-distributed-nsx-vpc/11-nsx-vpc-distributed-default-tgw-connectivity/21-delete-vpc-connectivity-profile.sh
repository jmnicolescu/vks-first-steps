#!/usr/bin/env bash
#---------------+------------------------------------------------------------+
# Script Name   | 21-delete-vpc-connectivity-profile.sh                      |
# Updated       | 2026-12-03                                                 |
# Version       | 1.6                                                        |
# VCF Version   | 9.1.1                                                      |
# Description   | Remove configuration from the default VPC profile.         |
#---------------+------------------------------------------------------------+

#---------------+------------------------------------------------------------+
# Requirement   | Details                                                    |
#---------------+------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS or Linux.                               |
# Tools         | curl and jq 1.6+, and tee.                                 |
# Inputs        | Local NSX credentials and exact resource names below.      |
# Access        | NSX HTTPS and connectivity profile read/write privileges.  |
# Usage         | ./21-delete-vpc-connectivity-profile.sh                    |
# Removal       | Retains default profile and TGW; refuses VPC dependencies. |
# TLS           | curl -k accepts the lab appliance certificate.             |
# Output        | Script-named TXT and JSON directly in output-YYYY-MM-DD/.  |
#---------------+------------------------------------------------------------+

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
PROFILE_NAME=default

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
KINDS=(orgs projects vpc-connectivity-profiles vpcs)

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
            # Resolve the existing system default profile.
            PROFILE_PATH=$(jq -er --arg name ${PROFILE_NAME} '[.[] | select(.display_name == $name and .is_default == true and .marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")
            ;;
        vpcs)
            # Retain VPC paths for attachment checks.
            VPC_PATHS=$(jq -er '[.[] | .path] | join("\n")' <<< "${INVENTORY}")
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

# Save the current profile and revision before preparing a replacement.
curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${PROFILE_PATH} \
    -o "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-before.json"

# Keep writable profile fields, nested settings and the concurrency revision.
jq '{resource_type, id, display_name, _revision, transit_gateway_path, external_ip_blocks,
     private_tgw_ip_blocks, service_gateway} +
    (if has("description") then {description} else {} end) +
    (if has("tags") then {tags} else {} end)' "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-before.json" \
    > "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-payload.json"

# Retain the required transit gateway and default profile while disabling services.
PAYLOAD=$(jq '
    .external_ip_blocks = [] | .private_tgw_ip_blocks = [] |
    .service_gateway.enable = false | .service_gateway.edge_cluster_paths = [] |
    .service_gateway.nat_config.enable_default_snat = false |
    del(.service_gateway.nat_config.auto_snat_ip_block)' "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-payload.json")

# Save the exact request before submission.
jq . <<< "${PAYLOAD}" > "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-payload.json"

# Apply only when the selected configuration differs.
if ! jq -e --argjson wanted "${PAYLOAD}" '
    .transit_gateway_path == $wanted.transit_gateway_path and
    (.external_ip_blocks // []) == $wanted.external_ip_blocks and
    (.private_tgw_ip_blocks // []) == $wanted.private_tgw_ip_blocks and
    .service_gateway == $wanted.service_gateway' "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-before.json" >/dev/null; then
    # Replace the existing profile with its current revision and saved payload.
    curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X PUT https://${NSX_MANAGER}/policy/api/v1${PROFILE_PATH} \
        -H 'Content-Type: application/json' --data-binary @"${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-payload.json" >/dev/null
fi

# Read back the saved configuration.
curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${PROFILE_PATH} \
    -o "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-after.json"

# Verify the requested fields and display the profile.
jq -e --argjson wanted "${PAYLOAD}" '
    if .is_default == true and .transit_gateway_path == $wanted.transit_gateway_path
       and (.external_ip_blocks // []) == $wanted.external_ip_blocks
       and (.private_tgw_ip_blocks // []) == $wanted.private_tgw_ip_blocks
       and .service_gateway.enable == $wanted.service_gateway.enable
       and (.service_gateway.edge_cluster_paths // []) == $wanted.service_gateway.edge_cluster_paths
       and .service_gateway.nat_config.enable_default_snat == $wanted.service_gateway.nat_config.enable_default_snat
       and ((.service_gateway.nat_config.auto_snat_ip_block // "") == ($wanted.service_gateway.nat_config.auto_snat_ip_block // ""))
    then {display_name, transit_gateway_path, external_ip_blocks, private_tgw_ip_blocks, service_gateway}
    else error("Saved profile does not match the requested configuration") end' "${OUTPUT_DIR}/21-delete-vpc-connectivity-profile-after.json"

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
