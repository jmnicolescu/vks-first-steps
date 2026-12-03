#!/usr/bin/env bash
#---------------+------------------------------------------------------------------+
# Script Name   | 14-add-distributed-transit-gateway.sh                            |
# Updated       | 2026-12-03                                                       |
# Version       | 1.9                                                              |
# VCF Version   | 9.1.1                                                            |
# Description   | Add Distributed TGW with external connectivity and VPC services. |
#---------------+------------------------------------------------------------------+

#---------------+------------------------------------------------------------------+
# Requirement   | Details                                                          |
#---------------+------------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS or Linux.                                     |
# Tools         | curl 7.76+, jq 1.6+ and uuidgen; tee.                            |
# Access        | NSX Manager HTTPS; policy read/write privileges.                 |
# Inputs        | Existing connection, IP blocks and VNA from scripts 11-13.       |
# Configuration | Local credentials and exact resource names below.                |
# TLS           | curl -k accepts the lab appliance certificate.                   |
# Effect        | Create gateway, attachment and dedicated connectivity profile.   |
# Output        | Script-named TXT/JSON files directly in output-YYYY-MM-DD/.      |
#---------------+------------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'

CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=120

PROJECT_NAME=Default
TRANSIT_GATEWAY_NAME='Distributed TGW'
SPAN_NAME='Default Span'
CONNECTION_NAME=distributed-vlan-connection-208
EXTERNAL_BLOCK_NAME=mgmt-vpc-external
PRIVATE_BLOCK_NAME=mgmt-vpc-private-trgw
VNA_CLUSTER_NAME=vna-cl01
PROFILE_NAME=distributed-tgw-connectivity-profile
DEFAULT_OUTBOUND_NAT=true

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
REPORT_FILE=${OUTPUT_DIR}/14-add-distributed-transit-gateway.txt

# Capture standard output and errors while preserving the script exit status.
{
# Resolve dependencies and existing resources before creating configuration.
for KIND in orgs projects network-spans distributed-vlan-connections ip-blocks sites enforcement-points virtual-network-appliance-clusters transit-gateways vpc-connectivity-profiles; do
    # Select the collection below its discovered parent.
    case ${KIND} in
        orgs) COLLECTION=/orgs ;;
        projects) COLLECTION=${ORG_PATH}/projects ;;
        network-spans|distributed-vlan-connections|ip-blocks|sites) COLLECTION=/infra/${KIND} ;;
        enforcement-points) COLLECTION=${SITE_PATH}/enforcement-points ;;
        virtual-network-appliance-clusters) COLLECTION=${LOCATION}/${KIND} ;;
        *) COLLECTION=${PROJECT_PATH}/${KIND} ;;
    esac

    # Initialize complete inventory collection.
    INVENTORY='[]'
    CURSOR=''

    # Follow all inventory pages before matching names.
    while :; do
        # Read the next inventory page.
        PAGE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${COLLECTION} \
            --data-urlencode "cursor=${CURSOR}")

        # Append resources and reject malformed responses.
        INVENTORY=$(jq -en --argjson rows "${INVENTORY}" --argjson page "${PAGE}" '
            if ($page.results | type) == "array" then $rows + $page.results
            else error("Missing inventory results") end')

        # Read the next cursor.
        NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

        # Finish after the last page.
        [ -n "${NEXT_CURSOR}" ] || break

        # Stop if pagination does not advance.
        [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

        # Advance to the next page.
        CURSOR=${NEXT_CURSOR}
    done

    # Resolve exact resource names and require unique active dependencies.
    case ${KIND} in
        orgs)
            # Resolve the unique org path.
            ORG_PATH=$(jq -er '
                [.[] | select(.marked_for_delete != true and .marked_for_delete != true)] |
                if length == 1 then .[0].path | select(type == "string" and startswith("/"))
                else error("Missing or ambiguous orgs") end' <<< "${INVENTORY}")
            ;;
        projects)
            # Resolve the unique project path.
            PROJECT_PATH=$(jq -er --arg name "${PROJECT_NAME}" '
                [.[] | select(.display_name == $name and .default == true and .marked_for_delete != true)] |
                if length == 1 then .[0].path | select(type == "string" and startswith("/"))
                else error("Missing or ambiguous projects") end' <<< "${INVENTORY}")
            ;;
        network-spans)
            # Resolve the unique span path.
            SPAN_PATH=$(jq -er --arg name "${SPAN_NAME}" '
                [.[] | select(.display_name == $name and .is_default == true and .marked_for_delete != true)] |
                if length == 1 then .[0].path | select(type == "string" and startswith("/"))
                else error("Missing or ambiguous network-spans") end' <<< "${INVENTORY}")
            ;;
        distributed-vlan-connections)
            # Resolve the unique connection path.
            CONNECTION_PATH=$(jq -er --arg name "${CONNECTION_NAME}" '
                [.[] | select(.display_name == $name and .resource_type == "DistributedVlanConnection" and .marked_for_delete != true)] |
                if length == 1 then .[0].path | select(type == "string" and startswith("/"))
                else error("Missing or ambiguous distributed-vlan-connections") end' <<< "${INVENTORY}")
            ;;
        ip-blocks)
            # Resolve the unique external path.
            EXTERNAL_PATH=$(jq -er --arg name "${EXTERNAL_BLOCK_NAME}" '
                [.[] | select(.display_name == $name and .visibility == "EXTERNAL" and .marked_for_delete != true)] |
                if length == 1 then .[0].path | select(type == "string" and startswith("/"))
                else error("Missing or ambiguous ip-blocks") end' <<< "${INVENTORY}")

            # Resolve the unique private path.
            PRIVATE_PATH=$(jq -er --arg name "${PRIVATE_BLOCK_NAME}" '
                [.[] | select(.display_name == $name and .visibility == "PRIVATE" and .marked_for_delete != true)] |
                if length == 1 then .[0].path | select(type == "string" and startswith("/"))
                else error("Missing or ambiguous ip-blocks") end' <<< "${INVENTORY}")
            ;;
        sites)
            # Resolve the unique site path.
            SITE_PATH=$(jq -er '
                [.[] | select(.marked_for_delete != true and .marked_for_delete != true)] |
                if length == 1 then .[0].path | select(type == "string" and startswith("/"))
                else error("Missing or ambiguous sites") end' <<< "${INVENTORY}")
            ;;
        enforcement-points)
            # Resolve the unique location.
            LOCATION=$(jq -er '
                [.[] | select(.marked_for_delete != true and .marked_for_delete != true)] |
                if length == 1 then .[0].path | select(type == "string" and startswith("/"))
                else error("Missing or ambiguous enforcement-points") end' <<< "${INVENTORY}")
            ;;
        virtual-network-appliance-clusters)
            # Resolve the unique vna path.
            VNA_PATH=$(jq -er --arg name "${VNA_CLUSTER_NAME}" '
                [.[] | select(.display_name == $name and .service_type == "VPC_SERVICES" and .marked_for_delete != true)] |
                if length == 1 then .[0].path | select(type == "string" and startswith("/"))
                else error("Missing or ambiguous virtual-network-appliance-clusters") end' <<< "${INVENTORY}")
            ;;
        transit-gateways|vpc-connectivity-profiles)
            # Select the desired gateway or dedicated profile name.
            NAME=${TRANSIT_GATEWAY_NAME}
            if [ ${KIND} = vpc-connectivity-profiles ]; then
                # Use the dedicated profile name for this collection.
                NAME=${PROFILE_NAME}
            fi

            # Retain a unique existing object; stop if deletion is pending.
            OBJECT=$(jq -ec --arg name "${NAME}" '
                [.[] | select(.display_name == $name)] |
                if length > 1 then error("Ambiguous resource: " + $name)
                elif length == 1 and .[0].marked_for_delete == true then error("Resource deletion is pending: " + $name)
                else .[0] // {} end' <<< "${INVENTORY}")

            # Retain the object for preflight and creation.
            case ${KIND} in
                transit-gateways) GATEWAY=${OBJECT} ;;
                vpc-connectivity-profiles) PROFILE=${OBJECT} ;;
            esac
            ;;
    esac
done

# Reuse the existing gateway path or generate a new gateway ID.
if [ "${GATEWAY}" = '{}' ]; then
    # Generate an API-safe ID for the new gateway.
    TGW_ID=$(uuidgen)

    # Place the new gateway in the discovered project.
    TGW_PATH=${PROJECT_PATH}/transit-gateways/${TGW_ID}
else
    # Require the existing gateway to have the requested span and be dedicated.
    TGW_PATH=$(jq -er --arg span ${SPAN_PATH} '
        select(.is_default != true and .span.type == "ClusterBasedSpan" and .span.span_path == $span) |
        .path | select(type == "string" and startswith("/"))' <<< "${GATEWAY}")
fi

# Build the gateway configuration using the discovered Default Span.
jq -n --arg name "${TRANSIT_GATEWAY_NAME}" --arg span ${SPAN_PATH} '
    {resource_type:"TransitGateway", display_name:$name,
     span:{type:"ClusterBasedSpan", span_path:$span}}' > "${OUTPUT_DIR}/14-add-distributed-transit-gateway-gateway-payload.json"

# Build the VPC IP allocation and outbound NAT configuration.
jq -n --arg name "${PROFILE_NAME}" --arg tgw ${TGW_PATH} \
    --arg external ${EXTERNAL_PATH} --arg private ${PRIVATE_PATH} --arg vna ${VNA_PATH} \
    --argjson snat ${DEFAULT_OUTBOUND_NAT} '
    {resource_type:"VpcConnectivityProfile", display_name:$name, transit_gateway_path:$tgw,
     external_ip_blocks:[$external], private_tgw_ip_blocks:[$private],
     service_gateway:{enable:true, edge_cluster_paths:[$vna],
       nat_config:{enable_default_snat:$snat, auto_snat_ip_block:$external}}}' \
    > "${OUTPUT_DIR}/14-add-distributed-transit-gateway-profile-payload.json"

# Verify an existing profile before creating any resources.
if [ "${PROFILE}" != '{}' ]; then
    # Require an existing dedicated profile to match all requested settings.
    jq -e --slurpfile wanted "${OUTPUT_DIR}/14-add-distributed-transit-gateway-profile-payload.json" '
        .is_default != true and contains($wanted[0])' <<< "${PROFILE}" >/dev/null
fi

# Initialize attachment discovery for a new gateway.
ATTACHMENTS='[]'

# Inspect the existing gateway before adding external connectivity.
if [ "${GATEWAY}" != '{}' ]; then
    # Read all attachments and centralized configurations for this gateway.
    for KIND in attachments centralized-configs; do
        # Initialize inventory pagination.
        INVENTORY='[]'
        CURSOR=''

        # Read every page of gateway child resources.
        while :; do
            # Read the next child-resource page.
            PAGE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
                -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${TGW_PATH}/${KIND} \
                --data-urlencode "cursor=${CURSOR}")

            # Append resources and reject malformed responses.
            INVENTORY=$(jq -en --argjson rows "${INVENTORY}" --argjson page "${PAGE}" '
                if ($page.results | type) == "array" then $rows + $page.results
                else error("Missing inventory results") end')

            # Read the next cursor.
            NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

            # Finish after the last page.
            [ -n "${NEXT_CURSOR}" ] || break

            # Stop if pagination does not advance.
            [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

            # Advance to the next page.
            CURSOR=${NEXT_CURSOR}
        done

        # Keep attachments and reject an existing centralized gateway.
        case ${KIND} in
            attachments) ATTACHMENTS=${INVENTORY} ;;
            centralized-configs) jq -e 'length == 0' <<< "${INVENTORY}" >/dev/null ;;
        esac
    done
fi

# Reuse only a single attachment to the requested external connection.
ATTACHMENT=$(jq -ec --arg connection ${CONNECTION_PATH} '
    if length == 0 then {}
    elif length == 1 and .[0].connection_path == $connection and .[0].marked_for_delete != true then .[0]
    else error("Existing gateway attachments do not match the requested external connection") end' <<< "${ATTACHMENTS}")

# Create the dedicated gateway only when absent.
if [ "${GATEWAY}" = '{}' ]; then
    # Submit the saved gateway payload.
    curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X PATCH https://${NSX_MANAGER}/policy/api/v1${TGW_PATH} \
        -H 'Content-Type: application/json' --data-binary @"${OUTPUT_DIR}/14-add-distributed-transit-gateway-gateway-payload.json"
fi

# Attach the existing Distributed VLAN Connection only when absent.
if [ "${ATTACHMENT}" = '{}' ]; then
    # Generate an API-safe ID for the attachment.
    ATTACHMENT_ID=$(uuidgen)

    # Place the attachment under the dedicated gateway.
    ATTACHMENT_PATH=${TGW_PATH}/attachments/${ATTACHMENT_ID}

    # Save the exact external-connection attachment request.
    jq -n --arg name "${CONNECTION_NAME}" --arg connection ${CONNECTION_PATH} '
        {resource_type:"TransitGatewayAttachment", display_name:$name, connection_path:$connection}' \
        > "${OUTPUT_DIR}/14-add-distributed-transit-gateway-attachment-payload.json"

    # Submit the saved attachment payload.
    curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X PATCH https://${NSX_MANAGER}/policy/api/v1${ATTACHMENT_PATH} \
        -H 'Content-Type: application/json' --data-binary @"${OUTPUT_DIR}/14-add-distributed-transit-gateway-attachment-payload.json"
else
    # Reuse the existing attachment path.
    ATTACHMENT_PATH=$(jq -er '.path | select(type == "string" and startswith("/"))' <<< "${ATTACHMENT}")
fi

# Create the dedicated connectivity profile only when absent.
if [ "${PROFILE}" = '{}' ]; then
    # Generate an API-safe ID for the profile.
    PROFILE_ID=$(uuidgen)

    # Place the profile in the same project as the gateway.
    PROFILE_PATH=${PROJECT_PATH}/vpc-connectivity-profiles/${PROFILE_ID}

    # Submit the saved profile payload.
    curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X PATCH https://${NSX_MANAGER}/policy/api/v1${PROFILE_PATH} \
        -H 'Content-Type: application/json' --data-binary @"${OUTPUT_DIR}/14-add-distributed-transit-gateway-profile-payload.json"
else
    # Reuse the matching dedicated profile path.
    PROFILE_PATH=$(jq -er '.path | select(type == "string" and startswith("/"))' <<< "${PROFILE}")
fi

# Read back the gateway, attachment and connectivity profile.
for KIND in gateway attachment profile; do
    # Select the saved resource path.
    case ${KIND} in
        gateway) RESOURCE_PATH=${TGW_PATH} ;;
        attachment) RESOURCE_PATH=${ATTACHMENT_PATH} ;;
        profile) RESOURCE_PATH=${PROFILE_PATH} ;;
    esac

    # Save the configured resource independently of the write response.
    curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${RESOURCE_PATH} \
        -o "${OUTPUT_DIR}/14-add-distributed-transit-gateway-${KIND}-after.json"
done

# Verify and display the dedicated gateway and selected span.
jq -e --slurpfile wanted "${OUTPUT_DIR}/14-add-distributed-transit-gateway-gateway-payload.json" '
    if .marked_for_delete != true and .is_default != true and contains($wanted[0])
    then {display_name, path, span} else error("Gateway configuration does not match") end' \
    "${OUTPUT_DIR}/14-add-distributed-transit-gateway-gateway-after.json"

# Verify and display the external connection attached to this gateway.
jq -e --arg connection ${CONNECTION_PATH} --arg parent "${TGW_PATH}/attachments/" '
    if .resource_type == "TransitGatewayAttachment" and .marked_for_delete != true
       and .connection_path == $connection and (.path | startswith($parent))
    then {display_name, path, connection_path} else error("Attachment configuration does not match") end' \
    "${OUTPUT_DIR}/14-add-distributed-transit-gateway-attachment-after.json"

# Verify and display the VPC IP blocks, VNA cluster and default outbound NAT.
jq -e --slurpfile wanted "${OUTPUT_DIR}/14-add-distributed-transit-gateway-profile-payload.json" '
    if .marked_for_delete != true and .is_default != true and contains($wanted[0])
    then {display_name, path, transit_gateway_path, external_ip_blocks, private_tgw_ip_blocks, service_gateway}
    else error("Connectivity profile configuration does not match") end' "${OUTPUT_DIR}/14-add-distributed-transit-gateway-profile-after.json"

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
