#!/usr/bin/env bash
#-------------------+-----------------------------------------------------------------------+
# Script Name       | 14-create-vpc-connectivity-profile.sh                                 |
# Updated           | 2026-12-03                                                            |
# Version           | 1.13                                                                  |
# VCF Version       | 9.1.1                                                                 |
# Description       | Create the centralized VPC connectivity profile through NSX REST.     |
#-------------------+-----------------------------------------------------------------------+

#-------------------+-----------------------------------------------------------------------+
# Requirement       | Details                                                               |
#-------------------+-----------------------------------------------------------------------+
# Runtime           | Bash 3.2+; jq 1.6+; curl 7.76+ for --fail-with-body; tee.             |
# Access            | NSX HTTPS 443; permission to manage VPC connectivity profiles.        |
# Prerequisites     | Scripts 11 and 13: named IP blocks and centralized transit gateway.   |
# Profile           | Configured profile name in the discovered project.                    |
# External block    | Existing external block resolved by its configured name.              |
# Private TGW block | Existing private TGW block resolved by its configured name.           |
# Scope             | Create/update this named profile; VPC attachment is a separate step.  |
# Reruns            | Resolves the existing profile ID by name before PATCH.                |
# TLS               | curl -k accepts the lab certificate.                                  |
# Payload files     | Script-named TXT/JSON files directly in output-YYYY-MM-DD/.           |
#-------------------+-----------------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'
CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=120

PROFILE_NAME=mgmt-vpc-centralized
EXTERNAL_BLOCK_NAME=mgmt-vpc-external
PRIVATE_BLOCK_NAME=mgmt-vpc-private-trgw

NS_SERVICES_ENABLED=true
DEFAULT_OUTBOUND_NAT_ENABLED=true
DEFAULT_OUTBOUND_NAT_BLOCK_NAME=mgmt-vpc-external
EDGE_CLUSTER_NAME=mgmt-nsx-eg-cl01

# Empty names select the flagged default or sole scope; set a name to disambiguate.
#------------------------+----------------------------------------------+-------------------------+-------------+
# Variable               | Selects an existing NSX resource             | Selected display name   | Resource ID |
#------------------------+----------------------------------------------+-------------------------+-------------+
# ORG_NAME               | Organization.                                | default                 | default     |
# PROJECT_NAME           | Project within the selected organization.    | Default                 | default     |
# SITE_NAME              | Site.                                        | default                 | default     |
# ENFORCEMENT_POINT_NAME | Enforcement point within the selected site.  | default                 | default     |
# TRANSIT_GATEWAY_NAME   | Centralized TGW; exact name and ID required below.                       |
#------------------------+----------------------------------------------+-------------------------+-------------+
# Set a display name to select a specific existing resource.
# Empty scope selectors select the unique default or sole resource; the TGW never falls back.
# Missing or ambiguous selections stop the script.
ORG_NAME=''
PROJECT_NAME=''
SITE_NAME=''
ENFORCEMENT_POINT_NAME=''
TRANSIT_GATEWAY_NAME='Centralized TGW'
TRANSIT_GATEWAY_ID=mgmt-vpc-centralized-tgw

# Keep saved request payloads private, including Edge and BGP credentials.
umask 077

# Locate this script so output does not depend on the current working directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Timestamp this run using local time.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Save all output directly in the shared daily directory.
OUTPUT_DIR=${SCRIPT_DIR}/output-${RUN_TIMESTAMP:0:10}

# Create the private output directory.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Use the current script name for the same-day terminal report.
REPORT_FILE=${OUTPUT_DIR}/14-create-vpc-connectivity-profile.txt

# Capture standard output and errors while preserving the script exit status.
{

# Select the manifest used by script 15.
MANIFEST_FILE=${OUTPUT_DIR}/14-create-vpc-connectivity-profile-payloads.json

# Record targets and mark this capture incomplete until all requests succeed.
MANIFEST=$(jq -n --arg script "14-create-vpc-connectivity-profile.sh" --arg created "${RUN_TIMESTAMP}" --arg nsx_manager "${NSX_MANAGER}" \
    '{schema_version: 1, script: $script, created: $created, complete: false,
      targets: {nsx_manager: $nsx_manager}, context: {}, requests: []}')

# Save the initial manifest before any infrastructure request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Resolve scopes in parent-first order; never assume their API IDs.
for SCOPE in ORG PROJECT SITE ENFORCEMENT_POINT TRANSIT_GATEWAY; do
    # Select the collection beneath the already resolved parent.
    case ${SCOPE} in
        ORG) COLLECTION_PATH=/orgs; SELECTOR=${ORG_NAME} ;;
        PROJECT) COLLECTION_PATH=${ORG_PATH}/projects; SELECTOR=${PROJECT_NAME} ;;
        SITE) COLLECTION_PATH=/infra/sites; SELECTOR=${SITE_NAME} ;;
        ENFORCEMENT_POINT) COLLECTION_PATH=${SITE_PATH}/enforcement-points; SELECTOR=${ENFORCEMENT_POINT_NAME} ;;
        TRANSIT_GATEWAY) COLLECTION_PATH=${PROJECT_PATH}/transit-gateways; SELECTOR=${TRANSIT_GATEWAY_NAME} ;;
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

    # Require the exact custom TGW; other scopes retain default/sole selection.
    SCOPE_PATH=$(jq -er --arg name "${SELECTOR}" --arg scope "${SCOPE}" --arg parent "${COLLECTION_PATH}/" \
        --arg id "${TRANSIT_GATEWAY_ID}" --argjson create false '
        if $scope == "TRANSIT_GATEWAY" then
            if $id == "default" or $name == "Default Transit Gateway" or $name == "" or
                ($id | test("^[A-Za-z0-9_.-]+$") | not)
            then error("Configure a non-default transit gateway name and ID") else . end |
            map(select(.id == $id or .display_name == $name)) |
            if length == 0 and $create then $parent + $id
            elif length == 1 and .[0].id == $id and .[0].display_name == $name and
                .[0].is_default != true and .[0].path == ($parent + $id)
            then .[0].path
            else error("Missing or conflicting centralized transit gateway name/ID") end
        else
        if $name != "" then map(select(.display_name == $name))
        elif any(.[]; .is_default == true or .default == true)
        then map(select(.is_default == true or .default == true)) else . end |
        if length != 1 then error("Set " + $scope + "_NAME: expected exactly one scope")
        else .[0].path | select(type == "string" and startswith($parent) and length > ($parent | length)) end end' \
        <<< "${SCOPE_ITEMS}")

    # Keep the returned API path for dependent queries and payloads.
    case ${SCOPE} in
        ORG) ORG_PATH=${SCOPE_PATH} ;;
        PROJECT) PROJECT_PATH=${SCOPE_PATH} ;;
        SITE) SITE_PATH=${SCOPE_PATH} ;;
        ENFORCEMENT_POINT) ENFORCEMENT_POINT_PATH=${SCOPE_PATH} ;;
        TRANSIT_GATEWAY) TRANSIT_GATEWAY_PATH=${SCOPE_PATH} ;;
    esac
done

# Collect all pages before resolving names to resource references.
INVENTORY='[]'

# Read each required inventory collection.
for INVENTORY_PATH in /policy/api/v1/infra/ip-blocks \
    /policy/api/v1${ENFORCEMENT_POINT_PATH}/edge-clusters \
    /policy/api/v1${PROJECT_PATH}/vpc-connectivity-profiles; do
    # Start at the first page.
    CURSOR=''

    # Follow the server cursor until the collection is complete.
    while :; do
        # Read one inventory page.
        PAGE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}${INVENTORY_PATH} \
            --data-urlencode "cursor=${CURSOR}")

        # Append active resources and reject malformed responses.
        INVENTORY=$(jq -en --argjson inventory "${INVENTORY}" --argjson page "${PAGE}" '
            if ($page.results | type) != "array" then error("Missing inventory results")
            else $inventory + [$page.results[] | select(.marked_for_delete != true)] end')

        # Read the next page cursor.
        NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

        # Finish when no next page remains.
        [ -n "${NEXT_CURSOR}" ] || break

        # Stop if pagination does not advance.
        [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

        # Advance to the next page.
        CURSOR=${NEXT_CURSOR}
    done
done

# Resolve EXTERNAL_BLOCK_NAME to exactly one existing resource path.
EXTERNAL_BLOCK_PATH=$(jq -er --arg name "${EXTERNAL_BLOCK_NAME}" --arg parent "/infra/ip-blocks/" '
    [.[] | select(.resource_type == "IpAddressBlock" and .display_name == $name)] |
    if length != 1 then error("Expected exactly one IpAddressBlock: " + $name)
    else .[0].path | select(type == "string" and startswith($parent) and length > ($parent | length)) end' \
    <<< "${INVENTORY}")

# Resolve PRIVATE_BLOCK_NAME to exactly one existing resource path.
PRIVATE_BLOCK_PATH=$(jq -er --arg name "${PRIVATE_BLOCK_NAME}" --arg parent "/infra/ip-blocks/" '
    [.[] | select(.resource_type == "IpAddressBlock" and .display_name == $name)] |
    if length != 1 then error("Expected exactly one IpAddressBlock: " + $name)
    else .[0].path | select(type == "string" and startswith($parent) and length > ($parent | length)) end' \
    <<< "${INVENTORY}")

# Resolve DEFAULT_OUTBOUND_NAT_BLOCK_NAME to exactly one existing resource path.
DEFAULT_OUTBOUND_NAT_BLOCK_PATH=$(jq -er --arg name "${DEFAULT_OUTBOUND_NAT_BLOCK_NAME}" --arg parent "/infra/ip-blocks/" '
    [.[] | select(.resource_type == "IpAddressBlock" and .display_name == $name)] |
    if length != 1 then error("Expected exactly one IpAddressBlock: " + $name)
    else .[0].path | select(type == "string" and startswith($parent) and length > ($parent | length)) end' \
    <<< "${INVENTORY}")

# Resolve EDGE_CLUSTER_NAME to exactly one existing resource path.
EDGE_CLUSTER_PATH=$(jq -er --arg name "${EDGE_CLUSTER_NAME}" --arg parent "${ENFORCEMENT_POINT_PATH}/edge-clusters/" '
    [.[] | select(.resource_type == "PolicyEdgeCluster" and .display_name == $name)] |
    if length != 1 then error("Expected exactly one PolicyEdgeCluster: " + $name)
    else .[0].path | select(type == "string" and startswith($parent) and length > ($parent | length)) end' \
    <<< "${INVENTORY}")

# Reuse the existing VpcConnectivityProfile ID; use an API-safe name only for a new object.
PROFILE_ID=$(jq -er --arg name "${PROFILE_NAME}" '
    [.[] | select(.resource_type == "VpcConnectivityProfile")] as $objects |
    [$objects[] | select(.display_name == $name)] |
    if length == 1 then .[0].id | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous VpcConnectivityProfile: " + $name)
    elif any($objects[]; .id == $name) then error("ID belongs to a differently named object: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$")) then $name
    else error("New object name must use letters, digits, dot, underscore or hyphen") end' \
    <<< "${INVENTORY}")

# Build the centralized profile using the existing transit gateway and IP blocks.
PAYLOAD=$(jq -n --arg id ${PROFILE_ID} --arg name "${PROFILE_NAME}" \
    --arg tgw ${TRANSIT_GATEWAY_PATH} --arg external ${EXTERNAL_BLOCK_PATH} \
    --arg private ${PRIVATE_BLOCK_PATH} --arg cluster ${EDGE_CLUSTER_PATH} \
    --argjson services ${NS_SERVICES_ENABLED} --argjson snat ${DEFAULT_OUTBOUND_NAT_ENABLED} \
    --arg snat_block ${DEFAULT_OUTBOUND_NAT_BLOCK_PATH} \
    '{resource_type: "VpcConnectivityProfile", id: $id, display_name: $name,
      transit_gateway_path: $tgw, external_ip_blocks: [$external],
      private_tgw_ip_blocks: [$private],
      service_gateway: {enable: $services, edge_cluster_paths: [$cluster],
        nat_config: {enable_default_snat: $snat, auto_snat_ip_block: $snat_block}}}')

# Display the profile configuration before submitting it.
jq '.' <<< "${PAYLOAD}"

# Create or update the named profile and display the HTTP result.
# Save the exact PAYLOAD request before submitting it.
PAYLOAD_FILE=${OUTPUT_DIR}/14-create-vpc-connectivity-profile-payload.json

# Write the configuration payload as JSON.
jq . <<< "${PAYLOAD}" > "${PAYLOAD_FILE}"

# Record the request target and payload filename for script 15.
MANIFEST=$(jq --arg name "14 PAYLOAD" --arg file "14-create-vpc-connectivity-profile-payload.json" \
    --arg service "nsx" --arg request_path "${PROJECT_PATH}/vpc-connectivity-profiles/${PROFILE_ID}" --arg path "${PROJECT_PATH}/vpc-connectivity-profiles/${PROFILE_ID}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Persist the manifest before the request, including failed attempts.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1${PROJECT_PATH}/vpc-connectivity-profiles/${PROFILE_ID} \
    -H 'Content-Type: application/json' -H 'nsx-enable-partial-patch: true' \
    --data-binary @"${PAYLOAD_FILE}" --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Read the saved profile separately so a failed request cannot be hidden by jq.
PROFILE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" \
    https://${NSX_MANAGER}/policy/api/v1${PROJECT_PATH}/vpc-connectivity-profiles/${PROFILE_ID})

# Display the saved profile and its connectivity references.
jq '{id, display_name, path, transit_gateway_path, external_ip_blocks, private_tgw_ip_blocks, service_gateway}' \
    <<< "${PROFILE}"

# Report API acceptance without claiming a VPC has been attached.
echo 'VPC connectivity profile accepted and read back. Run script 15 to check the configuration.'

# Mark the payload set complete only after the script's API and task checks succeed.
MANIFEST=$(jq '.complete = true' <<< "${MANIFEST}")

# Save the completed manifest for the read-only audit.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Print the saved payload manifest location.
printf 'Saved payload manifest: %s\n' "${MANIFEST_FILE}"

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
