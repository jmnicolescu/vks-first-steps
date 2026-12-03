#!/usr/bin/env bash
#-------------+---------------------------------------------------------------------+
# Script Name | 22-delete-distributed-transit-gateway.sh                            |
# Updated     | 2026-12-03                                                          |
# Version     | 1.9                                                                 |
# VCF Version | 9.1.1                                                               |
# Description | Delete Distributed TGW and its script 14 profile and attachment.    |
#-------------+---------------------------------------------------------------------+

#-------------+---------------------------------------------------------------------+
# Requirement | Details                                                             |
#-------------+---------------------------------------------------------------------+
# Runtime     | Bash 3.2+, curl 7.76+ and jq 1.6+; tee.                             |
# Inputs      | Local NSX credentials and exact resource names from script 14.      |
# Access      | NSX HTTPS; inventory read and profile/attachment/gateway delete.    |
# Order       | If using script 21, wait for profile deletion to finish.            |
# Removal     | Refuse VPC dependencies, other profiles and unexpected attachments. |
# Retained    | Distributed external connection, IP blocks, span and VNA cluster.   |
# TLS         | curl -k accepts the lab appliance certificate.                      |
# Output      | Script-named TXT/JSON files directly in output-YYYY-MM-DD/.         |
#-------------+---------------------------------------------------------------------+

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
SPAN_NAME='Default Span'
CONNECTION_NAME=distributed-vlan-connection-208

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
REPORT_FILE=${OUTPUT_DIR}/22-delete-distributed-transit-gateway.txt

# Capture standard output and errors while preserving the script exit status.
{
# Discover the profile and required resources in order.
KINDS=(orgs projects transit-gateways network-spans distributed-vlan-connections vpc-connectivity-profiles attachments centralized-configs vpcs)

# Collect complete inventories in dependency order.
for KIND in "${KINDS[@]}"; do
    # Select each collection using discovered parent references.
    case ${KIND} in
        orgs) COLLECTION=/orgs ;;
        projects) COLLECTION=${ORG_PATH}/projects ;;
        network-spans|distributed-vlan-connections) COLLECTION=/infra/${KIND} ;;
        attachments|centralized-configs) COLLECTION=${TGW_PATH}/${KIND} ;;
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
        transit-gateways)
            # Resolve only the dedicated gateway created by script 14.
            GATEWAY=$(jq -ec --arg name "${TRANSIT_GATEWAY_NAME}" '
                [.[] | select(.display_name == $name)] |
                if length > 1 then error("Ambiguous transit gateway: " + $name)
                elif length == 1 and .[0].is_default == true then error("Refusing to delete the default gateway")
                else .[0] // {} end' <<< "${INVENTORY}")

            # Finish successfully when the gateway is already absent.
            if [ "${GATEWAY}" = '{}' ]; then
                # Report the absent gateway.
                echo "Transit gateway ${TRANSIT_GATEWAY_NAME} is already absent."
                exit 0
            fi

            # Require the gateway path to belong to the selected project.
            TGW_PATH=$(jq -er --arg parent "${PROJECT_PATH}/transit-gateways/" '
                select(.resource_type == "TransitGateway") |
                .path | select(type == "string" and startswith($parent))' <<< "${GATEWAY}")
            ;;
        network-spans)
            # Resolve the Default Span selected by script 14.
            SPAN_PATH=$(jq -er --arg name "${SPAN_NAME}" '
                [.[] | select(.display_name == $name and .is_default == true and .marked_for_delete != true)] |
                select(length == 1) | .[0].path | select(type == "string" and startswith("/"))' <<< "${INVENTORY}")

            # Reject a gateway whose span differs from script 14.
            jq -e --arg span ${SPAN_PATH} '
                .span.type == "ClusterBasedSpan" and .span.span_path == $span' <<< "${GATEWAY}" >/dev/null
            ;;
        distributed-vlan-connections)
            # Retain matching connections for attachment validation without requiring an unused connection.
            CONNECTIONS=$(jq -c --arg name ${CONNECTION_NAME} '
                [.[] | select(.display_name == $name and .resource_type == "DistributedVlanConnection") ]' <<< "${INVENTORY}")
            ;;
        vpc-connectivity-profiles)
            # Select the exact connectivity profile name configured by scripts 14 and 15.
            PROFILE=$(jq -ec --arg tgw ${TGW_PATH} --arg name "${PROFILE_NAME}" '
                [.[] | select(.transit_gateway_path == $tgw)] |
                if length == 0 then {}
                elif length == 1 and .[0].display_name == $name
                     and .[0].is_default != true
                     and .[0].resource_type == "VpcConnectivityProfile" then .[0]
                else error("Other connectivity profiles reference this gateway; remove those profiles first") end' <<< "${INVENTORY}")

            # Retain the optional script 14 profile path for dependency checks.
            PROFILE_PATH=$(jq -er --arg parent "${PROJECT_PATH}/vpc-connectivity-profiles/" '
                if . == {} then "" else .path | select(type == "string" and startswith($parent)) end' <<< "${PROFILE}")
            ;;
        attachments)
            # Permit only the attachment to script 14's selected VLAN connection.
            ATTACHMENT=$(jq -ec --argjson connections "${CONNECTIONS}" --arg parent "${TGW_PATH}/attachments/" '
                if length == 0 then {}
                elif length == 1 and ($connections | length) == 1
                     and .[0].resource_type == "TransitGatewayAttachment"
                     and .[0].connection_path == $connections[0].path
                     and (.[0].path | startswith($parent)) then .[0]
                else error("Unexpected or ambiguous external connection attachments") end' <<< "${INVENTORY}")
            ;;
        centralized-configs)
            # Refuse to remove a gateway that has centralized configuration.
            jq -e 'if length == 0 then true else error("Gateway has centralized configuration") end' <<< "${INVENTORY}" >/dev/null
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
        jq -e --arg profile "${PROFILE_PATH}" '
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

# Build the ordered cleanup list from discovered objects.
TARGETS=$(jq -n --argjson profile "${PROFILE}" --argjson attachment "${ATTACHMENT}" --argjson gateway "${GATEWAY}" '
    [{kind:"profile",object:$profile},{kind:"attachment",object:$attachment},{kind:"gateway",object:$gateway}] |
    map(select(.object != {}))')

# Save the exact deletion plan before changing infrastructure.
jq '[.[] | {kind,method:"DELETE",path:.object.path}]' <<< "${TARGETS}" > "${OUTPUT_DIR}/22-delete-distributed-transit-gateway-delete-plan.json"

# Remove the script 14 profile and attachment before deleting the gateway.
while IFS= read -r TARGET; do
    # Select the resource kind and its discovered path.
    KIND=$(jq -r '.kind' <<< "${TARGET}")
    RESOURCE_PATH=$(jq -er '.object.path' <<< "${TARGET}")

    # Read the current object and capture its HTTP status.
    HTTP_STATUS=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${RESOURCE_PATH} \
        -o "${OUTPUT_DIR}/22-delete-distributed-transit-gateway-${KIND}-before.json" --write-out '%{http_code}')

    # Continue when another completed attempt already removed this resource.
    if [ "${HTTP_STATUS}" = 404 ]; then
        continue
    fi

    # Require a readable object before issuing deletion.
    [ "${HTTP_STATUS}" = 200 ]

    # Verify identity and relationships again immediately before deletion.
    jq -e --argjson expected "${TARGET}" '
        . as $current | $expected.object as $old |
        .path == $old.path and .resource_type == $old.resource_type and .display_name == $old.display_name
        and (if $expected.kind == "profile" then .is_default != true and .transit_gateway_path == $old.transit_gateway_path
             elif $expected.kind == "attachment" then .connection_path == $old.connection_path
             else .is_default != true and .span == $old.span end)' "${OUTPUT_DIR}/22-delete-distributed-transit-gateway-${KIND}-before.json" >/dev/null

    # Avoid resubmitting a resource already marked for deletion.
    if ! jq -e '.marked_for_delete == true' "${OUTPUT_DIR}/22-delete-distributed-transit-gateway-${KIND}-before.json" >/dev/null; then
        # Delete only the selected resource using its discovered path.
        curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -X DELETE https://${NSX_MANAGER}/policy/api/v1${RESOURCE_PATH} \
            -o "${OUTPUT_DIR}/22-delete-distributed-transit-gateway-${KIND}-delete-response.json"
    fi

    # Verify removal once before proceeding to the next dependent resource.
    HTTP_STATUS=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${RESOURCE_PATH} \
        -o "${OUTPUT_DIR}/22-delete-distributed-transit-gateway-${KIND}-after.json" --write-out '%{http_code}')

    # Report removal only for Not Found; stop on pending deletion or an HTTP error.
    case ${HTTP_STATUS} in
        404)
            # Show the removed resource.
            echo "Removed ${KIND}: ${RESOURCE_PATH}"
            ;;
        200)
            # Stop until this deletion finishes before deleting its parent.
            echo "${KIND} is still present; rerun script 22 to continue deletion."
            exit 1
            ;;
        *)
            # Report the failed removal verification.
            echo "Removal verification failed for ${KIND}: HTTP ${HTTP_STATUS}." >&2
            exit 1
            ;;
    esac
done < <(jq -c '.[]' <<< "${TARGETS}")

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
