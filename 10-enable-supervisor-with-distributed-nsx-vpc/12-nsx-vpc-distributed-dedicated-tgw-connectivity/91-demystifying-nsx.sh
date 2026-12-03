#!/usr/bin/env bash
#-------------+---------------------------------------------------------------------------+
# Script Name | 91-demystifying-nsx.sh                                                    |
# Updated     | 2026-11-24                                                                |
# Version     | 1.3                                                                       |
# VCF Version | 9.1.1                                                                     |
# Description | Query NSX and report objects selected by deployment scripts 11-15.        |
#-------------+---------------------------------------------------------------------------+

#-------------+---------------------------------------------------------------------------+
# Requirement | Details                                                                   |
#-------------+---------------------------------------------------------------------------+
# Runtime     | Bash 3.2+, curl, jq 1.6+, awk and tee on macOS or Linux.                  |
# Inputs      | Sibling scripts 11-15 with literal configuration assignments.             |
# Access      | NSX HTTPS Policy API inventory read access and local report write access. |
# TLS         | Uses the deployment scripts' lab certificate setting (curl -k).           |
# Output      | output-YYYY-MM-DD/91-demystifying-nsx.txt                                 |
#-------------+---------------------------------------------------------------------------+

# Stop on command or pipeline failure.
set -e -o pipefail

# Locate the deployment scripts and dated output directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Use the local report date.
DATE=$(date +%Y-%m-%d)
OUTPUT_DIR=${SCRIPT_DIR}/output-${DATE}
REPORT_FILE=${OUTPUT_DIR}/91-demystifying-nsx.txt

CONNECTION_SCRIPT=11-add-external-connection.sh
BLOCKS_SCRIPT=12-add-vpc-ip-blocks.sh
APPLIANCE_SCRIPT=13-add-vna-cluster.sh
GATEWAY_SCRIPT=14-add-distributed-transit-gateway.sh
PROFILE_SCRIPT=15-add-vpc-connectivity-profile.sh

# Read literal deployment inputs without running the deployment scripts.
setting() {
    local value
    value=$(awk -v key="$2" 'index($0, key "=") == 1 {
        print substr($0, length(key) + 2)
        exit
    }' "${SCRIPT_DIR}/$1") || return
    case "${value}" in
        \"*\") value=${value:1:${#value}-2} ;;
        \'*\') value=${value:1:${#value}-2} ;;
    esac
    printf '%s\n' "${value:?Missing $2 in $1}"
}

# Read the NSX connection settings from the gateway script.
NSX_MANAGER=$(setting ${GATEWAY_SCRIPT} NSX_MANAGER)
NSX_USER=$(setting ${GATEWAY_SCRIPT} NSX_USER)
NSX_PASS=$(setting ${GATEWAY_SCRIPT} NSX_PASS)
CONNECT_TIMEOUT=$(setting ${GATEWAY_SCRIPT} CONNECT_TIMEOUT)
REQUEST_TIMEOUT=$(setting ${GATEWAY_SCRIPT} REQUEST_TIMEOUT)

# Read the object selectors from the scripts that configure them.
CONNECTION_NAME=$(setting ${CONNECTION_SCRIPT} CONNECTION_NAME)
EXTERNAL_BLOCK_NAME=$(setting ${BLOCKS_SCRIPT} EXTERNAL_BLOCK_NAME)
PRIVATE_BLOCK_NAME=$(setting ${BLOCKS_SCRIPT} PRIVATE_BLOCK_NAME)
VNA_CLUSTER_NAME=$(setting ${APPLIANCE_SCRIPT} VNA_CLUSTER_NAME)
VNA_NODE_HOSTNAMES=$(setting ${APPLIANCE_SCRIPT} VNA_NODE_HOSTNAMES)
PROJECT_NAME=$(setting ${GATEWAY_SCRIPT} PROJECT_NAME)
TRANSIT_GATEWAY_NAME=$(setting ${GATEWAY_SCRIPT} TRANSIT_GATEWAY_NAME)
GATEWAY_PROFILE_NAME=$(setting ${GATEWAY_SCRIPT} PROFILE_NAME)
VPC_PROFILE_NAME=$(setting ${PROFILE_SCRIPT} PROFILE_NAME)

# Read a Policy API resource or collection page.
nsx_get() {
    local path="$1"
    shift
    curl -fkSs --connect-timeout "${CONNECT_TIMEOUT}" --max-time "${REQUEST_TIMEOUT}" \
        -u "${NSX_USER}:${NSX_PASS}" --get "https://${NSX_MANAGER}/policy/api/v1${path}" "$@"
}

# Read all active objects in a collection, following the NSX cursor.
nsx_list() {
    local path="$1" cursor='' next page
    local -a query=()
    while :; do
        page=$(nsx_get "${path}" "${query[@]}") || return
        jq -c '.results | if type == "array" then .[] else error("Missing NSX results array") end' \
            <<< "${page}" || return
        next=$(jq -r '.cursor // empty' <<< "${page}") || return
        [ -n "${next}" ] || break
        if [ "${next}" = "${cursor}" ]; then
            printf 'NSX returned the same cursor for %s\n' "${path}" >&2
            return 1
        fi
        cursor=${next}
        query=(--data-urlencode "cursor=${cursor}")
    done | jq -sc 'map(select(.marked_for_delete != true))'
}

# Select one object by its configured name or API relationship.
nsx_match() {
    jq -ce --arg key "$1" --arg value "$2" '
        map(select(.[$key] == $value))
        | if length == 1 then .[0]
          else error("Expected one NSX object for \($key)=\($value), found \(length)") end'
}

# Resolve the project and the dedicated transit gateway.
ORG_PATH=$(nsx_list /orgs | jq -er '
    if length == 1 then .[0].path else error("Expected one NSX organization") end')
PROJECT_PATH=$(nsx_list "${ORG_PATH}/projects" | nsx_match display_name "${PROJECT_NAME}" | jq -er '.path')
GATEWAY=$(nsx_list "${PROJECT_PATH}/transit-gateways" \
    | jq -c 'map(select(.is_default != true))' | nsx_match display_name "${TRANSIT_GATEWAY_NAME}")
GATEWAY_PATH=$(jq -er '.path' <<< "${GATEWAY}")
SPAN_PATH=$(jq -er '.span.span_path' <<< "${GATEWAY}")
SPAN=$(nsx_get "${SPAN_PATH}")

# Read the connection and resolve its attachment by connection path.
CONNECTION=$(nsx_list /infra/distributed-vlan-connections | nsx_match display_name "${CONNECTION_NAME}")
CONNECTION_PATH=$(jq -er '.path' <<< "${CONNECTION}")
ATTACHMENT=$(nsx_list "${GATEWAY_PATH}/attachments" | nsx_match connection_path "${CONNECTION_PATH}")

# Read the configured external and private address blocks.
BLOCKS=$(nsx_list /infra/ip-blocks)
EXTERNAL_BLOCK=$(nsx_match display_name "${EXTERNAL_BLOCK_NAME}" <<< "${BLOCKS}")
PRIVATE_BLOCK=$(nsx_match display_name "${PRIVATE_BLOCK_NAME}" <<< "${BLOCKS}")

# Resolve the VNA cluster location.
SITE_PATH=$(nsx_list /infra/sites | jq -er '
    if length == 1 then .[0].path else error("Expected one NSX site") end')
LOCATION=$(nsx_list "${SITE_PATH}/enforcement-points" | jq -er '
    if length == 1 then .[0].path else error("Expected one NSX enforcement point") end')

# Read the configured VNA cluster and its configured member appliances.
CLUSTER=$(nsx_list "${LOCATION}/virtual-network-appliance-clusters" \
    | nsx_match display_name "${VNA_CLUSTER_NAME}")
CLUSTER_PATH=$(jq -er '.path' <<< "${CLUSTER}")
CLUSTER_ID=$(jq -er '.id' <<< "${CLUSTER}")
CLUSTER_ZONE_PATH=$(jq -er '.advanced_configuration.overlay_transport_zone_path' <<< "${CLUSTER}")
APPLIANCES=$(nsx_list "${CLUSTER_PATH}/virtual-network-appliances" | jq -ce \
    --argjson hostnames "${VNA_NODE_HOSTNAMES}" '
    . as $inventory | $hostnames | map(. as $host
    | [$inventory[] | select(.hostname == $host)]
    | if length == 1 then .[0] else error("Expected one VNA for \($host)") end)')

# Read each distinct configured profile attached to the selected gateway.
PROFILES=$(nsx_list "${PROJECT_PATH}/vpc-connectivity-profiles" | jq -ce \
    --arg gateway "${GATEWAY_PATH}" --arg first "${GATEWAY_PROFILE_NAME}" --arg second "${VPC_PROFILE_NAME}" '
    map(select(.transit_gateway_path == $gateway and .is_default != true)) as $inventory
    | [$first, $second] | unique | map(. as $name
    | [$inventory[] | select(.display_name == $name)]
    | if length == 1 then .[0] else error("Expected one gateway profile for \($name)") end)')

# Find only the overlay segment for the configured VNA cluster.
SEGMENTS=$(nsx_list /infra/segments | jq -ce \
    --arg cluster "${CLUSTER_ID}" --arg zone "${CLUSTER_ZONE_PATH}" '
    map(select(.id == "vna-seg-for-\($cluster)" and .transport_zone_path == $zone))')

# Read the cluster's overlay transport zone.
ZONE=$(nsx_get "${CLUSTER_ZONE_PATH}")

# Format one table from the live NSX results.
REPORT=$(jq -nr \
    --argjson connection "${CONNECTION}" --argjson external "${EXTERNAL_BLOCK}" \
    --argjson private "${PRIVATE_BLOCK}" --argjson cluster "${CLUSTER}" \
    --argjson appliances "${APPLIANCES}" --argjson gateway "${GATEWAY}" \
    --argjson span "${SPAN}" --argjson attachment "${ATTACHMENT}" \
    --argjson profiles "${PROFILES}" --arg first "${GATEWAY_PROFILE_NAME}" \
    --arg second "${VPC_PROFILE_NAME}" --argjson segments "${SEGMENTS}" --argjson zone "${ZONE}" '
    def title_case: ascii_downcase | . as $lower | ($lower[0:1] | ascii_upcase) + $lower[1:];
    def name_for($object): if . == $object.path then $object.display_name else . end;
    def block($object):
        ["IP Address Block", $object.display_name,
            "\($object.visibility | title_case), \($object.cidrs | join(", "))", "12"];
    def profile_blocks:
        if .external_ip_blocks == [$external.path] and .private_tgw_ip_blocks == [$private.path]
        then ["Both IP blocks"]
        else [(.external_ip_blocks[]? | name_for($external)),
              (.private_tgw_ip_blocks[]? | name_for($private))]
        end;
    def table:
        . as $rows
        | [42, 50, 56, 8] as $minimum
        | [range(0; ($minimum | length)) as $col
           | [$minimum[$col], ($rows[][$col] | length)] | max] as $widths
        | ($widths | map("-" * (. + 2)) | join("+") | "+\(.)+") as $border
        | $border, ($rows[]
            | ([to_entries[] | .key as $col | .value as $value
                | $value + ((" " * ($widths[$col] - ($value | length))) // "")]
                | join(" | ") | "| \(.) |"),
              $border);
    "## NSX Objects Created", "",
    ([
        ["NSX Object", "Name", "Details", "Script"],
        ["External Connection", $connection.display_name,
            "Distributed VLAN \($connection.vlan_id), gateway \($connection.gateway_addresses | join(", "))", "11"],
        block($external),
        block($private),
        ["Virtual Network Appliance Cluster (VNAC)", $cluster.display_name,
            "\($cluster.service_type | gsub("_"; " ") | sub("SERVICES"; "Services")), \($zone.display_name)", "13"],
        ($appliances[] | ["Virtual Network Appliance (VNA)", .display_name, "Member of \($cluster.display_name)", "13"]),
        ["Transit Gateway", $gateway.display_name, "Dedicated distributed gateway, \($span.display_name)", "14"],
        ["Transit Gateway Attachment", $attachment.display_name,
            "Attaches the external connection to \($gateway.display_name)", "14"],
        ($profiles[] | [
            "VPC Connectivity Profile", .display_name,
            ((profile_blocks + [
              (.service_gateway.edge_cluster_paths[]? | name_for($cluster)),
              (if .service_gateway.nat_config.enable_default_snat then "default outbound NAT enabled"
               else "default outbound NAT disabled" end)]) | join(", ")),
            (if $first == $second then "14, 15" elif .display_name == $first then "14" else "15" end)]),
        ($segments[] | ["Segment", .display_name, $zone.display_name, ($zone.transport_zone_type | title_case)])
    ] | table)')

# Create the daily output directory.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Print the inventory and save the same text to the report.
printf '%s\n' "${REPORT}" | tee "${REPORT_FILE}"
