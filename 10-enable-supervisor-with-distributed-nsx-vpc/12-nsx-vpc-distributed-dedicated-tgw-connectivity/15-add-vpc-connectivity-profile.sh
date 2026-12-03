#!/usr/bin/env bash
#--------------+-------------------------------------------------------------------+
# Script Name  | 15-add-vpc-connectivity-profile.sh                                |
# Updated      | 2026-12-03                                                        |
# Version      | 2.16                                                              |
# VCF Version  | 9.1.1                                                             |
# Description  | Add or update the dedicated distributed TGW connectivity profile. |
#--------------+-------------------------------------------------------------------+

#--------------+-------------------------------------------------------------------+
# Requirement  | Details                                                           |
#--------------+-------------------------------------------------------------------+
# Runtime      | Bash 3.2+, curl 7.76+, jq 1.6+ and uuidgen; tee.                  |
# Inputs       | Local NSX credentials and exact resource names below.             |
# Access       | NSX HTTPS and connectivity profile read/write privileges.         |
# Dependencies | Distributed TGW, both IP blocks and vna-cl01 must exist.         |
# Usage        | ./15-add-vpc-connectivity-profile.sh                              |
# TLS          | curl -k accepts the lab appliance certificate.                    |
# Output       | Script-named TXT/JSON files directly in output-YYYY-MM-DD/.       |
#--------------+-------------------------------------------------------------------+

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
EXTERNAL_BLOCK_NAME=mgmt-vpc-external
PRIVATE_BLOCK_NAME=mgmt-vpc-private-trgw
VNA_CLUSTER_NAME=vna-cl01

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
REPORT_FILE=${OUTPUT_DIR}/15-add-vpc-connectivity-profile.txt

# Capture standard output and errors while preserving the script exit status.
{
# Discover the profile and required resources in order.
KINDS=(orgs projects vpc-connectivity-profiles transit-gateways ip-blocks sites enforcement-points virtual-network-appliance-clusters)

# Collect complete inventories in dependency order.
for KIND in "${KINDS[@]}"; do
    # Select each collection using discovered parent references.
    case ${KIND} in
        orgs) COLLECTION=/orgs ;;
        projects) COLLECTION=${ORG_PATH}/projects ;;
        ip-blocks|sites) COLLECTION=/infra/${KIND} ;;
        enforcement-points) COLLECTION=${SITE_PATH}/enforcement-points ;;
        virtual-network-appliance-clusters) COLLECTION=${LOCATION}/${KIND} ;;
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
            # Retain the named profile and reject ambiguous or deleting resources.
            PROFILE=$(jq -ec --arg name ${PROFILE_NAME} '
                [.[] | select(.display_name == $name)] |
                if length > 1 then error("Ambiguous connectivity profile: " + $name)
                elif length == 1 and (.[0].marked_for_delete == true or .[0].is_default == true)
                then error("Named profile is deleting or is a system default")
                else .[0] // {} end' <<< "${INVENTORY}")
            ;;
        transit-gateways)
            # Resolve the dedicated transit gateway by name.
            TGW_PATH=$(jq -er --arg name "${TRANSIT_GATEWAY_NAME}" '[.[] | select(.display_name == $name and .is_default != true and .marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")
            ;;
        ip-blocks)
            # Resolve the external address block.
            EXTERNAL_PATH=$(jq -er --arg name ${EXTERNAL_BLOCK_NAME} '[.[] | select(.display_name == $name and .visibility == "EXTERNAL" and .marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")

            # Resolve the private transit gateway block.
            PRIVATE_PATH=$(jq -er --arg name ${PRIVATE_BLOCK_NAME} '[.[] | select(.display_name == $name and .visibility == "PRIVATE" and .marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")
            ;;
        sites)
            # Require one active site.
            SITE_PATH=$(jq -er '[.[] | select(.marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")
            ;;
        enforcement-points)
            # Require one active enforcement point.
            LOCATION=$(jq -er '[.[] | select(.marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")
            ;;
        virtual-network-appliance-clusters)
            # Resolve one active VPC Services cluster by exact name.
            VNA_PATH=$(jq -er --arg name "${VNA_CLUSTER_NAME}" '
                [.[] | select(.service_type == "VPC_SERVICES" and .marked_for_delete != true)] as $clusters |
                [$clusters[] | select(.display_name == $name)] as $matches |
                if ($matches | length) == 0 then
                    error("VPC Services cluster \($name) not found. Available clusters: \($clusters | map(.display_name) | sort | join(", ") | if . == "" then "none" else . end)")
                elif ($matches | length) != 1 then error("Ambiguous VPC Services cluster: " + $name)
                elif ($matches[0].path | type) != "string" then error("Missing path for VPC Services cluster: " + $name)
                elif ($matches[0].path | startswith("/") | not) then error("Invalid path for VPC Services cluster: " + $name)
                else $matches[0].path end' <<< "${INVENTORY}")
            ;;
    esac
done

# Select a new profile path or read the current named profile.
if [ "${PROFILE}" = '{}' ]; then
    # Generate an API-safe ID for the new profile.
    PROFILE_ID=$(uuidgen)

    # Place the new profile in the discovered project.
    PROFILE_PATH=${PROJECT_PATH}/vpc-connectivity-profiles/${PROFILE_ID}

    # Initialize the new profile configuration.
    jq -n --arg name ${PROFILE_NAME} --arg tgw ${TGW_PATH} '
        {resource_type:"VpcConnectivityProfile", display_name:$name, transit_gateway_path:$tgw}' \
        > "${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-before.json"
else
    # Reuse the existing profile path.
    PROFILE_PATH=$(jq -er '.path | select(type == "string" and startswith("/"))' <<< "${PROFILE}")

    # Save the current profile and revision before preparing a replacement.
    curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${PROFILE_PATH} \
        -o "${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-before.json"

    # Require the profile to belong to the requested gateway before updating it.
    jq -e --arg tgw ${TGW_PATH} '
        .is_default != true and .marked_for_delete != true and .transit_gateway_path == $tgw' \
        "${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-before.json" >/dev/null
fi

# Keep writable profile fields, nested settings and the concurrency revision.
jq '{resource_type, id, display_name, _revision, transit_gateway_path, external_ip_blocks,
     private_tgw_ip_blocks, service_gateway} +
    (if has("description") then {description} else {} end) +
    (if has("tags") then {tags} else {} end) |
    with_entries(select(.value != null))' "${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-before.json" \
    > "${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-payload.json"

# Preserve other service settings while attaching the requested resources.
PAYLOAD=$(jq --arg tgw ${TGW_PATH} --arg external ${EXTERNAL_PATH} --arg private ${PRIVATE_PATH} --arg vna ${VNA_PATH} '
    .transit_gateway_path = $tgw | .external_ip_blocks = [$external] | .private_tgw_ip_blocks = [$private] |
    .service_gateway.enable = true | .service_gateway.edge_cluster_paths = [$vna] |
    .service_gateway.nat_config.enable_default_snat = true |
    .service_gateway.nat_config.auto_snat_ip_block = $external' "${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-payload.json")

# Save the exact request before submission.
jq . <<< "${PAYLOAD}" > "${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-payload.json"

# Apply only when the selected configuration differs.
if ! jq -e --argjson wanted "${PAYLOAD}" '
    .transit_gateway_path == $wanted.transit_gateway_path and
    (.external_ip_blocks // []) == $wanted.external_ip_blocks and
    (.private_tgw_ip_blocks // []) == $wanted.private_tgw_ip_blocks and
    .service_gateway == $wanted.service_gateway' "${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-before.json" >/dev/null; then
    # Create or replace the named profile using the saved payload and any current revision.
    curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X PUT https://${NSX_MANAGER}/policy/api/v1${PROFILE_PATH} \
        -H 'Content-Type: application/json' --data-binary @"${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-payload.json" >/dev/null
fi

# Read back the saved configuration.
curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${PROFILE_PATH} \
    -o "${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-after.json"

# Verify the requested fields and display the profile.
jq -e --argjson wanted "${PAYLOAD}" '
    if .resource_type == "VpcConnectivityProfile" and .display_name == $wanted.display_name
       and .is_default != true and .marked_for_delete != true and .transit_gateway_path == $wanted.transit_gateway_path
       and (.external_ip_blocks // []) == $wanted.external_ip_blocks
       and (.private_tgw_ip_blocks // []) == $wanted.private_tgw_ip_blocks
       and .service_gateway.enable == $wanted.service_gateway.enable
       and (.service_gateway.edge_cluster_paths // []) == $wanted.service_gateway.edge_cluster_paths
       and .service_gateway.nat_config.enable_default_snat == $wanted.service_gateway.nat_config.enable_default_snat
       and ((.service_gateway.nat_config.auto_snat_ip_block // "") == ($wanted.service_gateway.nat_config.auto_snat_ip_block // ""))
    then {display_name, transit_gateway_path, external_ip_blocks, private_tgw_ip_blocks, service_gateway}
    else error("Saved profile does not match the requested configuration") end' "${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-after.json"

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
