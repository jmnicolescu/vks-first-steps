#!/usr/bin/env bash
#--------------+--------------------------------------------------------------------------+
# Script Name  | 22-remove-edge-cluster.sh                                                |
# Updated      | 2026-12-03                                                               |
# Version      | 1.17                                                                     |
# VCF Version  | 9.1.1                                                                    |
# Description  | Remove the dedicated TGW and lab Edge routing and infrastructure.        |
#--------------+--------------------------------------------------------------------------+

#--------------+--------------------------------------------------------------------------+
# Requirement  | Details                                                                  |
#--------------+--------------------------------------------------------------------------+
# Runtime      | Bash 3.2+; curl 7.76+; jq 1.6+; sleep; tee.                              |
# Order        | Run 21, 22, 23, then 24. These scripts delete lab resources.             |
# Access       | NSX Policy delete privileges for the exact listed objects.               |
# Prerequisite | Run 21 first; no VPCs or other users of this Edge infrastructure.        |
# Preserve     | Default TGW, project, host TEP pool, transport zones and host networking.|
# Completion   | Wait for Policy absence; script 23 checks port groups have no VM users.  |
# Dependencies | NSX dependency errors stop cleanup; no force deletion is used.           |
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

# Use the same target names as script 13.
TIER0_NAME=T0-MGMT
UPLINK_SEGMENT_NAME=mgmt-nsx-eg-uplink-vlan206
UPLINK_VLAN=206
EDGE_CLUSTER_NAME=mgmt-nsx-eg-cl01
EDGE1_NAME=mgmt-nsx-eg01
EDGE2_NAME=mgmt-nsx-eg02
UPLINK_PROFILE_NAME=${EDGE_CLUSTER_NAME}-uplinks

# These child IDs match the resources created by script 13.
LOCALE_SERVICE_ID=default
CENTRALIZED_CONFIG_ID=default
EDGE1_INTERFACE_ID=edge1-uplink
EDGE2_INTERFACE_ID=edge2-uplink
BGP_NEIGHBOR_ID=upstream-vlan${UPLINK_VLAN}

# Select the target NSX scope by name.
#------------------------+----------------------------------------------+-------------------------+-------------+
# Variable               | Selects an existing NSX resource             | Selected display name   | Resource ID |
#------------------------+----------------------------------------------+-------------------------+-------------+
# ORG_NAME               | Organization.                                | default                 | default     |
# PROJECT_NAME           | Project within the selected organization.    | Default                 | default     |
# SITE_NAME              | Site.                                        | default                 | default     |
# ENFORCEMENT_POINT_NAME | Enforcement point within the selected site.  | default                 | default     |
# TRANSIT_GATEWAY_NAME   | Dedicated TGW to remove.                     | Centralized TGW         | See below   |
#------------------------+----------------------------------------------+-------------------------+-------------+
# Set a display name to select a specific existing resource.
# Empty scope selectors select the unique default or sole resource. The TGW uses the exact configured name and ID.
# Missing or ambiguous selections stop the script.

ORG_NAME=''
PROJECT_NAME=''
SITE_NAME=''
ENFORCEMENT_POINT_NAME=''
TRANSIT_GATEWAY_NAME='Centralized TGW'
TRANSIT_GATEWAY_ID=mgmt-vpc-centralized-tgw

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
REPORT_FILE=${OUTPUT_DIR}/22-remove-edge-cluster.txt

# Capture standard output and errors while preserving the script exit status.
{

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

    # Resolve the exact dedicated TGW or reconstruct its scoped path on a cleanup rerun.
    SCOPE_PATH=$(jq -er --arg name "${SELECTOR}" --arg scope "${SCOPE}" --arg parent "${COLLECTION_PATH}/" \
        --arg id "${TRANSIT_GATEWAY_ID}" '
        if $scope == "TRANSIT_GATEWAY" then
            if ($id | IN("default", ".", "..")) or $name == "Default Transit Gateway" or $name == "" or
                ($id | test("^[A-Za-z0-9_.-]+$") | not)
            then error("Configure a non-default transit gateway name and ID") else . end |
            map(select(.id == $id or .display_name == $name)) |
            if length == 0 then $parent + $id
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

# Start the resource inventory for name-based lookup.
INVENTORY='[]'

# Read every page of each collection before resolving resource names.
for INVENTORY_PATH in /policy/api/v1/infra/tier-0s /policy/api/v1/infra/segments \
    /policy/api/v1${ENFORCEMENT_POINT_PATH}/edge-clusters \
    /policy/api/v1${ENFORCEMENT_POINT_PATH}/edge-transport-nodes \
    /policy/api/v1/infra/host-switch-profiles /policy/api/v1/infra/gateway-connections; do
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

# Resolve TIER0_NAME; retain its configured creation ID only when already absent.
TIER0_PATH=$(jq -er --arg name "${TIER0_NAME}" --arg parent "/infra/tier-0s" --arg type "Tier0" '
    . as $inventory | [.[] | select(.resource_type == $type and .display_name == $name and (.path | startswith($parent + "/")))] |
    if length == 1 then .[0].path | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous resource name: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$") | not) then error("Absent resource needs an API-safe configured name")
    elif any($inventory[]; .path == ($parent + "/" + $name)) then error("Configured ID belongs to a different resource: " + $name)
    else $parent + "/" + $name end' <<< "${INVENTORY}")

# Resolve UPLINK_SEGMENT_NAME; retain its configured creation ID only when already absent.
UPLINK_SEGMENT_PATH=$(jq -er --arg name "${UPLINK_SEGMENT_NAME}" --arg parent "/infra/segments" --arg type "Segment" '
    . as $inventory | [.[] | select(.resource_type == $type and .display_name == $name and (.path | startswith($parent + "/")))] |
    if length == 1 then .[0].path | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous resource name: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$") | not) then error("Absent resource needs an API-safe configured name")
    elif any($inventory[]; .path == ($parent + "/" + $name)) then error("Configured ID belongs to a different resource: " + $name)
    else $parent + "/" + $name end' <<< "${INVENTORY}")

# Resolve EDGE_CLUSTER_NAME; retain its configured creation ID only when already absent.
EDGE_CLUSTER_PATH=$(jq -er --arg name "${EDGE_CLUSTER_NAME}" --arg parent "${ENFORCEMENT_POINT_PATH}/edge-clusters" --arg type "PolicyEdgeCluster" '
    . as $inventory | [.[] | select(.resource_type == $type and .display_name == $name and (.path | startswith($parent + "/")))] |
    if length == 1 then .[0].path | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous resource name: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$") | not) then error("Absent resource needs an API-safe configured name")
    elif any($inventory[]; .path == ($parent + "/" + $name)) then error("Configured ID belongs to a different resource: " + $name)
    else $parent + "/" + $name end' <<< "${INVENTORY}")

# Resolve EDGE1_NAME; retain its configured creation ID only when already absent.
EDGE1_PATH=$(jq -er --arg name "${EDGE1_NAME}" --arg parent "${ENFORCEMENT_POINT_PATH}/edge-transport-nodes" --arg type "PolicyEdgeTransportNode" '
    . as $inventory | [.[] | select(.resource_type == $type and .display_name == $name and (.path | startswith($parent + "/")))] |
    if length == 1 then .[0].path | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous resource name: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$") | not) then error("Absent resource needs an API-safe configured name")
    elif any($inventory[]; .path == ($parent + "/" + $name)) then error("Configured ID belongs to a different resource: " + $name)
    else $parent + "/" + $name end' <<< "${INVENTORY}")

# Resolve EDGE2_NAME; retain its configured creation ID only when already absent.
EDGE2_PATH=$(jq -er --arg name "${EDGE2_NAME}" --arg parent "${ENFORCEMENT_POINT_PATH}/edge-transport-nodes" --arg type "PolicyEdgeTransportNode" '
    . as $inventory | [.[] | select(.resource_type == $type and .display_name == $name and (.path | startswith($parent + "/")))] |
    if length == 1 then .[0].path | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous resource name: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$") | not) then error("Absent resource needs an API-safe configured name")
    elif any($inventory[]; .path == ($parent + "/" + $name)) then error("Configured ID belongs to a different resource: " + $name)
    else $parent + "/" + $name end' <<< "${INVENTORY}")

# Resolve UPLINK_PROFILE_NAME; retain its configured creation ID only when already absent.
UPLINK_PROFILE_PATH=$(jq -er --arg name "${UPLINK_PROFILE_NAME}" --arg parent "/infra/host-switch-profiles" --arg type "PolicyUplinkHostSwitchProfile" '
    . as $inventory | [.[] | select(.resource_type == $type and .display_name == $name and (.path | startswith($parent + "/")))] |
    if length == 1 then .[0].path | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous resource name: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$") | not) then error("Absent resource needs an API-safe configured name")
    elif any($inventory[]; .path == ($parent + "/" + $name)) then error("Configured ID belongs to a different resource: " + $name)
    else $parent + "/" + $name end' <<< "${INVENTORY}")

# Resolve TIER0_NAME; retain its configured creation ID only when already absent.
GATEWAY_CONNECTION_PATH=$(jq -er --arg name "${TIER0_NAME}" --arg parent "/infra/gateway-connections" --arg type "GatewayConnection" '
    . as $inventory | [.[] | select(.resource_type == $type and .display_name == $name and (.path | startswith($parent + "/")))] |
    if length == 1 then .[0].path | select(type == "string" and length > 0)
    elif length > 1 then error("Ambiguous resource name: " + $name)
    elif ($name | test("^[A-Za-z0-9_.-]+$") | not) then error("Absent resource needs an API-safe configured name")
    elif any($inventory[]; .path == ($parent + "/" + $name)) then error("Configured ID belongs to a different resource: " + $name)
    else $parent + "/" + $name end' <<< "${INVENTORY}")

# Build child paths from the selected parents and configured child identifiers.
LOCALE_SERVICE_PATH=${TIER0_PATH}/locale-services/${LOCALE_SERVICE_ID}
CENTRALIZED_PATH=${TRANSIT_GATEWAY_PATH}/centralized-configs/${CENTRALIZED_CONFIG_ID}
ATTACHMENT_PATH=${TRANSIT_GATEWAY_PATH}/attachments/${TIER0_NAME}
BGP_NEIGHBOR_PATH=${LOCALE_SERVICE_PATH}/bgp/neighbors/${BGP_NEIGHBOR_ID}
EDGE1_INTERFACE_PATH=${LOCALE_SERVICE_PATH}/interfaces/${EDGE1_INTERFACE_ID}
EDGE2_INTERFACE_PATH=${LOCALE_SERVICE_PATH}/interfaces/${EDGE2_INTERFACE_ID}

# Remove the TGW after its children and before removing the routing and Edge resources.
DELETE_PATHS="${ATTACHMENT_PATH}
${CENTRALIZED_PATH}
${TRANSIT_GATEWAY_PATH}
${GATEWAY_CONNECTION_PATH}
${BGP_NEIGHBOR_PATH}
${EDGE1_INTERFACE_PATH}
${EDGE2_INTERFACE_PATH}
${LOCALE_SERVICE_PATH}
${TIER0_PATH}
${UPLINK_SEGMENT_PATH}
${EDGE_CLUSTER_PATH}
${EDGE1_PATH}
${EDGE2_PATH}
${UPLINK_PROFILE_PATH}"

# Read VPCs in this project before changing shared connectivity.
VPCS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" \
    https://${NSX_MANAGER}/policy/api/v1${PROJECT_PATH}/vpcs)

# Stop if VPCs exist or discovery is incomplete; remove their consumers first.
jq -e '(.results | type) == "array" and (.results | length) == 0 and
    ((.result_count // 0) == 0) and ((.cursor // "") == "")' <<< "${VPCS}" > /dev/null

# Save the resolved DELETE targets; these operations have no JSON request body.
jq -Rn '[inputs | select(length > 0) | {method:"DELETE",path:.}]' \
    <<< "${DELETE_PATHS}" > "${OUTPUT_DIR}/22-remove-edge-cluster-delete-targets.json"

# Delete only the listed resources, allowing an already absent object on a rerun.
for RESOURCE_PATH in ${DELETE_PATHS}; do
    # Confirm whether the resource is already absent, including children of a deleted parent.
    RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" \
        "https://${NSX_MANAGER}/policy/api/v1${RESOURCE_PATH}" --write-out '\n%{http_code}')
    HTTP_STATUS=${RESPONSE##*$'\n'}

    # Skip absent resources and stop on unexpected read errors.
    if [ "${HTTP_STATUS}" = 404 ] && jq -e '.error_code == 600' <<< "${RESPONSE%$'\n'*}" >/dev/null; then
        echo "Already absent: ${RESOURCE_PATH}"
        continue
    elif [ "${HTTP_STATUS}" != 200 ]; then
        printf 'Cannot read %s:\n%s\n' "${RESOURCE_PATH}" "${RESPONSE}"
        exit 1
    fi

    # Confirm the gateway still matches the dedicated resource selected above.
    if [ "${RESOURCE_PATH}" = "${TRANSIT_GATEWAY_PATH}" ]; then
        jq -e --arg path "${TRANSIT_GATEWAY_PATH}" --arg name "${TRANSIT_GATEWAY_NAME}" \
            '.resource_type == "TransitGateway" and .path == $path and .display_name == $name and .is_default != true' \
            <<< "${RESPONSE%$'\n'*}" >/dev/null
    fi

    # Show the exact deletion target.
    echo "DELETE ${RESOURCE_PATH}"

    # Capture both the response body and HTTP result.
    RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X DELETE \
        https://${NSX_MANAGER}/policy/api/v1${RESOURCE_PATH} --write-out '\n%{http_code}')

    # Extract the HTTP result.
    HTTP_STATUS=${RESPONSE##*$'\n'}

    # Set a deadline for the known transient TGW-to-Edge realization dependency.
    RETRY_DEADLINE=$((SECONDS + DELETE_TIMEOUT))

    # Retry only dependencies from earlier deletion targets.
    while [ "${RESOURCE_PATH}" = "${EDGE_CLUSTER_PATH}" ] &&
        [ "${HTTP_STATUS}" = 400 ] &&
        jq -e --arg cluster "${EDGE_CLUSTER_PATH}" \
            --arg targets "${DELETE_PATHS}" '
            ($targets | split("\n") | map(select(length > 0))) as $targets |
            ($targets[0:($targets | index($cluster))]) as $allowed |
            .error_code == 10026 and
            (try (.error_message | capture("entity\\(s\\): path=\\[(?<refs>[^]]+)\\]") |
              .refs | split(",") | map(gsub("^ +| +$"; "")) |
              length > 0 and all(.[]; . as $ref | $allowed | index($ref) != null)) catch false)' \
            <<< "${RESPONSE%$'\n'*}" > /dev/null &&
        [ ${SECONDS} -lt ${RETRY_DEADLINE} ]; do
        # Explain why the deletion is waiting.
        echo 'Waiting for deleted routing resources and the TGW to release their Edge references.'

        # Allow NSX realization to remove the known dependency.
        sleep ${POLL_INTERVAL}

        # Retry the same idempotent cluster deletion without force.
        RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -X DELETE \
            https://${NSX_MANAGER}/policy/api/v1${RESOURCE_PATH} --write-out '\n%{http_code}')

        # Refresh the HTTP result.
        HTTP_STATUS=${RESPONSE##*$'\n'}
    done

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

        # Finish only when NSX confirms the resource is missing.
        if [ "${HTTP_STATUS}" = 404 ] && jq -e '.error_code == 600' <<< "${RESPONSE%$'\n'*}" >/dev/null; then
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

# Report Policy removal without claiming that vCenter VM teardown has finished.
echo 'Dedicated TGW and lab Edge Policy objects removed. Run 23 after Edge VM teardown completes.'

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
