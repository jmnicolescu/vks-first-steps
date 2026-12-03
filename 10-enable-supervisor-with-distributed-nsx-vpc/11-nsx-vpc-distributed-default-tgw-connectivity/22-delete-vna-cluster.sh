#!/usr/bin/env bash
#---------------+----------------------------------------------------------------+
# Script Name   | 22-delete-vna-cluster.sh                                       |
# Updated       | 2026-12-03                                                     |
# Version       | 1.6                                                            |
# VCF Version   | 9.1.1                                                          |
# Description   | Remove the VNA appliances and cluster configured by script 13. |
#---------------+----------------------------------------------------------------+

#---------------+----------------------------------------------------------------+
# Requirement   | Details                                                        |
#---------------+----------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS or Linux.                                   |
# Tools         | curl and jq 1.6+, sleep, and tee.                              |
# Access        | NSX HTTPS; inventory, allocation and VNA deletion privileges.  |
# Order         | Run script 21 to detach connectivity references first.         |
# Inputs        | Local credentials, cluster name, node hostnames and IPs.       |
# Effect        | Delete configured appliances, then the empty VNA cluster.      |
# Checks        | Reject references, allocated services and unexpected nodes.    |
# Wait          | Up to DELETE_TIMEOUT seconds per target; no forced deletion.   |
# TLS           | curl -k accepts the lab appliance certificate.                 |
# Output        | Script-named TXT and JSON directly in output-YYYY-MM-DD/.      |
#---------------+----------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'

CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=60
DELETE_TIMEOUT=300
POLL_INTERVAL=5

VNA_CLUSTER_NAME=vna-cl01
VNA_NODE_HOSTNAMES='["mgmt-nsx-vna01.platformlab.vcf","mgmt-nsx-vna02.platformlab.vcf"]'
VNA_MANAGEMENT_IPS='["192.168.200.47","192.168.200.48"]'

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
REPORT_FILE=${OUTPUT_DIR}/22-delete-vna-cluster.txt

# Capture standard output and errors while preserving the script exit status.
{
# Start parent-first discovery of clusters and all visible project references.
COLLECTIONS=(/infra/sites /orgs)
CLUSTERS='[]'
REFERENCES='[]'
INDEX=0

# Discover child collections without assuming any environment IDs.
while [ ${INDEX} -lt ${#COLLECTIONS[@]} ]; do
    # Select the next collection.
    COLLECTION=${COLLECTIONS[${INDEX}]}

    # Start inventory pagination.
    ITEMS='[]'
    CURSOR=''

    # Read every page before selecting targets or checking dependencies.
    while :; do
        # Include a cursor only when supplied by the server.
        QUERY=()
        # Include deleting clusters when resolving the cleanup target.
        case ${COLLECTION} in
            */virtual-network-appliance-clusters) QUERY=(--data-urlencode include_mark_for_delete_objects=true) ;;
        esac
        if [ -n "${CURSOR}" ]; then
            # Select the next page.
            QUERY+=(--data-urlencode "cursor=${CURSOR}")
        fi

        # Read this inventory page.
        PAGE=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${COLLECTION} "${QUERY[@]}")

        # Append results and reject malformed inventory.
        ITEMS=$(jq -en --argjson rows "${ITEMS}" --argjson page "${PAGE}" '
            if ($page.results|type)=="array" then $rows+$page.results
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

    # Queue child inventories or retain their resources.
    case ${COLLECTION} in
        /infra/sites|*/enforcement-points|/orgs|*/projects)
            # Read returned paths for child discovery.
            PATHS=$(jq -er '[.[] | .path | select(type=="string" and startswith("/"))] | join("\n")' <<< "${ITEMS}")

            # Add each parent's relevant child collections.
            for PARENT in ${PATHS}; do
                # Select the child collection appropriate to this parent.
                case ${COLLECTION} in
                    /infra/sites) COLLECTIONS+=("${PARENT}/enforcement-points") ;;
                    */enforcement-points) COLLECTIONS+=("${PARENT}/virtual-network-appliance-clusters") ;;
                    /orgs) COLLECTIONS+=("${PARENT}/projects") ;;
                    */projects) COLLECTIONS+=("${PARENT}/vpc-connectivity-profiles" "${PARENT}/vpcs") ;;
                esac
            done
            ;;
        */virtual-network-appliance-clusters)
            # Retain clusters across all discovered enforcement points.
            CLUSTERS=$(jq -n --argjson a "${CLUSTERS}" --argjson b "${ITEMS}" '$a+$b')
            ;;
        *)
            # Retain all project profiles and VPCs for dependency checks.
            REFERENCES=$(jq -n --argjson a "${REFERENCES}" --argjson b "${ITEMS}" '$a+$b')
            ;;
    esac

    # Advance to the next collection.
    INDEX=$((INDEX + 1))
done

# Resolve the exact VNA cluster name and reject ambiguity.
CLUSTER=$(jq -ec --arg name ${VNA_CLUSTER_NAME} '
    [.[] | select(.display_name==$name)] |
    if length>1 then error("Ambiguous VNA cluster name") else .[0] // {} end' <<< "${CLUSTERS}")

# Finish without deletion when the cluster is already absent.
if [ "${CLUSTER}" = '{}' ]; then
    # Report the observed inventory.
    echo "VNA cluster ${VNA_CLUSTER_NAME} is already absent."
    exit 0
fi

# Require the VPC Services cluster type and a usable returned path.
CLUSTER_PATH=$(jq -er 'select(.resource_type=="VirtualNetworkApplianceCluster" and .service_type=="VPC_SERVICES") |
    .path | select(type=="string" and startswith("/infra/sites/"))' <<< "${CLUSTER}")

# Stop while a profile or VPC still references the VNA cluster.
jq -e --arg path ${CLUSTER_PATH} '
    if any(.[]; any(.. | strings; .==$path))
    then error("VNA cluster is still referenced; remove connectivity configuration first")
    else true end' <<< "${REFERENCES}" >/dev/null

# Save the cluster configuration before deletion.
jq . <<< "${CLUSTER}" > "${OUTPUT_DIR}/22-delete-vna-cluster-cluster-before.json"

# Read the remaining appliances, including any pending deletion.
NODES=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${CLUSTER_PATH}/virtual-network-appliances \
    --data-urlencode include_mark_for_delete_objects=true)

# Require complete inventory and only the configured node identities.
jq -e --argjson hosts "${VNA_NODE_HOSTNAMES}" --argjson ips "${VNA_MANAGEMENT_IPS}" --arg parent "${CLUSTER_PATH}/virtual-network-appliances/" '
    if (.results|type)!="array" or (.cursor//"")!="" then error("Incomplete node inventory")
    elif ([.results[].hostname]|length)!=( [.results[].hostname]|unique|length) then error("Duplicate node hostname")
    elif all(.results[]; .hostname as $h | ($hosts|index($h)) as $i |
        $i!=null and (.path|startswith($parent)) and
        [.management_interface.ip_assignment_specs[].management_port_subnets[].ip_addresses[]]==[$ips[$i]])
    then true else error("Unexpected appliance identity; deletion stopped") end' <<< "${NODES}" >/dev/null

# Save the appliance inventory.
jq . <<< "${NODES}" > "${OUTPUT_DIR}/22-delete-vna-cluster-nodes-before.json"

# Read allocated services before deleting appliances.
ALLOCATION=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${CLUSTER_PATH}/allocation/status)

# Refuse deletion while networking services remain allocated.
jq -e '
    if (.members|type)!="array" or .member_count!=(.members|length) then error("Incomplete allocation status")
    elif all(.members[]; (.allocated_services//[]|length)==0) then true
    else error("VNA cluster still has allocated services") end' <<< "${ALLOCATION}" >/dev/null

# Save the exact deletion order: appliances first, cluster last.
jq --arg cluster ${CLUSTER_PATH} '[.results[].path] + [$cluster]' <<< "${NODES}" > "${OUTPUT_DIR}/22-delete-vna-cluster-delete-targets.json"

# Read the ordered deletion targets.
TARGETS=$(jq -r '.[]' "${OUTPUT_DIR}/22-delete-vna-cluster-delete-targets.json")

# Delete each target and verify disappearance before proceeding.
for TARGET in ${TARGETS}; do
    # Require empty appliance and member lists before deleting the cluster.
    if [ "${TARGET}" = "${CLUSTER_PATH}" ]; then
        # Recheck remaining appliances.
        REMAINING=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${CLUSTER_PATH}/virtual-network-appliances \
            --data-urlencode include_mark_for_delete_objects=true)

        # Stop if appliance removal is incomplete.
        jq -e '(.results|type)=="array" and (.results|length)==0 and (.cursor//"")==""' <<< "${REMAINING}" >/dev/null
    fi

    # Display the exact deletion target.
    echo "DELETE ${TARGET}"

    # Submit a normal deletion without forcing removal.
    RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X DELETE https://${NSX_MANAGER}/policy/api/v1${TARGET} \
        --write-out '\n%{http_code}')

    # Read the HTTP status.
    HTTP_STATUS=${RESPONSE##*$'\n'}

    # Accept deletion or an already absent target.
    case ${HTTP_STATUS} in
        200|204|404) ;;
        *) printf '%s\n' "${RESPONSE}" >&2; exit 1 ;;
    esac

    # Bound the wait for this target's disappearance.
    DEADLINE=$((SECONDS + DELETE_TIMEOUT))

    # Wait for API-confirmed absence without resubmitting deletion.
    while :; do
        # Read current target state.
        RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${TARGET} \
            --write-out '\n%{http_code}')

        # Extract the HTTP result.
        HTTP_STATUS=${RESPONSE##*$'\n'}

        # Continue only after confirmed absence.
        [ "${HTTP_STATUS}" != 404 ] || break

        # Stop on an API error or expired deadline.
        if [ "${HTTP_STATUS}" != 200 ] || [ ${SECONDS} -ge ${DEADLINE} ]; then
            # Report the incomplete deletion.
            printf 'Removal not confirmed for %s:\n%s\n' "${TARGET}" "${RESPONSE}" >&2
            exit 1
        fi

        # Allow asynchronous deletion to progress.
        sleep ${POLL_INTERVAL}
    done
done

# Report confirmed removal from NSX inventory.
echo "VNA cluster ${VNA_CLUSTER_NAME} and its appliance objects are absent from NSX."

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
