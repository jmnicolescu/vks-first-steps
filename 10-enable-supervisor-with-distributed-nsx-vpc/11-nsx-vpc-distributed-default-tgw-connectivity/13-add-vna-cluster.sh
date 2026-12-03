#!/usr/bin/env bash
#---------------+----------------------------------------------------------------+
# Script Name   | 13-add-vna-cluster.sh                                          |
# Updated       | 2026-12-03                                                     |
# Version       | 2.10                                                           |
# VCF Version   | 9.1.1                                                          |
# Description   | Create missing VNA resources and inspect current health.       |
#---------------+----------------------------------------------------------------+

#---------------+----------------------------------------------------------------+
# Requirement   | Details                                                        |
#---------------+----------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS or Linux.                                   |
# Tools         | curl and jq 1.6+, uuidgen, and tee.                            |
# Inputs        | Local connection, placement and appliance variables below.     |
# Access        | HTTPS to vCenter and NSX; inventory and VNA write access.      |
# Placement     | Prepared vSphere cluster, datastore and management port group. |
# TLS           | curl -k accepts the lab appliance certificates.                |
# Effect        | Create missing resources; reject differing existing settings.  |
# Output        | Script-named TXT and JSON directly in output-YYYY-MM-DD/.      |
#---------------+----------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'

CONNECT_TIMEOUT="10"
REQUEST_TIMEOUT="60"

VNA_HA_PROFILE_NAME="default-vna-cluster-high-availability-profile"

VNA_CLUSTER_NAME=vna-cl01
VNA_FORM_FACTOR=LARGE
VNA_NODE_HOSTNAMES='["mgmt-nsx-vna01.platformlab.vcf","mgmt-nsx-vna02.platformlab.vcf"]'
VNA_MANAGEMENT_IPS='["192.168.200.47","192.168.200.48"]'
VNA_VSPHERE_CLUSTER_NAME=platformlab-cl01
VNA_DATASTORE_NAME=platformlab-cl01-ds-vsan01
MANAGEMENT_NETWORK_NAME=SDDC-DPortGroup-VM-Mgmt
MANAGEMENT_GATEWAY_CIDR=192.168.200.1/24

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
REPORT_FILE=${OUTPUT_DIR}/13-add-vna-cluster.txt

# Capture standard output and errors while preserving the script exit status.
{
# Authenticate to vCenter for placement inventory.
TOKEN=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${VC_USER}:${VC_PASS}" -X POST https://${VCENTER}/api/session | jq -er '.')

# Resolve each placement target by exact name.
PLACEMENT='{}'
for KIND in cluster network datastore; do
    # Select the configured placement name.
    case ${KIND} in
        cluster) NAME=${VNA_VSPHERE_CLUSTER_NAME} ;;
        network) NAME=${MANAGEMENT_NETWORK_NAME} ;;
        datastore) NAME=${VNA_DATASTORE_NAME} ;;
    esac

    # Read matching vCenter inventory.
    PAGE=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${TOKEN}" -G https://${VCENTER}/api/vcenter/${KIND} \
        --data-urlencode "names=${NAME}")

    # Require a unique target and a distributed management port group.
    ID=$(jq -er --arg name "${NAME}" --arg kind ${KIND} '
        [.[] | select(.name == $name)] | select(length == 1) | .[0] |
        select($kind != "network" or .type == "DISTRIBUTED_PORTGROUP") | .[$kind]' <<< "${PAGE}")

    # Retain the discovered placement reference.
    PLACEMENT=$(jq --arg kind ${KIND} --arg id ${ID} '. + {($kind): $id}' <<< "${PLACEMENT}")
done

# Close the vCenter inventory session.
curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" -X DELETE https://${VCENTER}/api/session

# Discover the NSX location and its dependencies in order.
for KIND in compute-managers sites enforcement-points transport-node-collections transport-zones edge-cluster-high-availability-profiles virtual-network-appliance-clusters; do
    # Select the collection using previously resolved parent paths.
    case ${KIND} in
        compute-managers) API_PATH=/api/v1/fabric/compute-managers ;;
        sites) API_PATH=/policy/api/v1/infra/sites ;;
        enforcement-points) API_PATH=/policy/api/v1${SITE_PATH}/enforcement-points ;;
        *) API_PATH=/policy/api/v1${LOCATION}/${KIND} ;;
    esac

    # Start a complete inventory collection.
    INVENTORY='[]'
    CURSOR=''

    # Read all pages before resolving resource names.
    while :; do
        # Include a cursor only when the server supplied one.
        CURSOR_ARGS=()
        if [ -n "${CURSOR}" ]; then
            # Add the next-page query parameter.
            CURSOR_ARGS=(--data-urlencode "cursor=${CURSOR}")
        fi

        # Read one inventory page.
        PAGE=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}${API_PATH} \
            "${CURSOR_ARGS[@]}")

        # Append resources without hiding deleting objects.
        INVENTORY=$(jq -en --argjson rows "${INVENTORY}" --argjson page "${PAGE}" '
            if ($page.results | type) == "array" then $rows + $page.results
            else error("Missing inventory results") end')

        # Read the next cursor.
        NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${PAGE}")

        # Finish after the final page.
        [ -n "${NEXT_CURSOR}" ] || break

        # Stop on a cursor that does not advance.
        [ "${NEXT_CURSOR}" != "${CURSOR}" ] || exit 1

        # Advance to the next page.
        CURSOR=${NEXT_CURSOR}
    done

    # Save the discovered inventory.
    jq . <<< "${INVENTORY}" > "${OUTPUT_DIR}/13-add-vna-cluster-${KIND}.json"

    # Resolve unique dependencies and retain the existing cluster.
    case ${KIND} in
        compute-managers)
            # Resolve the registered vCenter.
            MANAGER_ID=$(jq -er --arg server ${VCENTER} '[.[] | select(.server == $server and .origin_type == "vCenter")] | select(length == 1) | .[0].id' <<< "${INVENTORY}")
            ;;
        sites)
            # Require one active site.
            SITE_PATH=$(jq -er '[.[] | select(.marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")
            ;;
        enforcement-points)
            # Require one active enforcement point in that site.
            LOCATION=$(jq -er '[.[] | select(.marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")
            ;;
        transport-node-collections)
            # Require the selected vSphere cluster to be prepared for NSX.
            jq -e --arg manager ${MANAGER_ID} --argjson placement "${PLACEMENT}" '
                [.[] | select(.compute_collection_id == ($manager + ":" + $placement.cluster)
                and .marked_for_delete != true and .transport_node_profile_id != null)] | length == 1' <<< "${INVENTORY}" >/dev/null
            ;;
        transport-zones)
            # Resolve the configured cluster overlay zone.
            OVERLAY_PATH=$(jq -er '[.[] | select(.is_default == true and .transport_zone_type == "OVERLAY" and .marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")
            ;;
        edge-cluster-high-availability-profiles)
            # Resolve the VNA high availability profile by name.
            HA_PATH=$(jq -er --arg name ${VNA_HA_PROFILE_NAME} '[.[] | select(.display_name == $name and .marked_for_delete != true)] | select(length == 1) | .[0].path' <<< "${INVENTORY}")
            ;;
        virtual-network-appliance-clusters)
            # Reject ambiguous names and retain the exact existing cluster.
            CLUSTER=$(jq -ec --arg name ${VNA_CLUSTER_NAME} '
                [.[] | select(.display_name == $name)] |
                if length > 1 then error("Ambiguous VNA cluster") else .[0] // {} end' <<< "${INVENTORY}")
            ;;
    esac
done

# Build the cluster request using discovered references.
jq -n --arg name ${VNA_CLUSTER_NAME} --arg size ${VNA_FORM_FACTOR} \
    --arg overlay ${OVERLAY_PATH} --arg ha ${HA_PATH} '
    {resource_type:"VirtualNetworkApplianceCluster", display_name:$name,
     appliance_form_factor:$size, password_managed_by_vcf:true, service_type:"VPC_SERVICES",
     advanced_configuration:{overlay_transport_zone_path:$overlay, high_availability_profile:$ha}}' \
    > "${OUTPUT_DIR}/13-add-vna-cluster-cluster-payload.json"

# Create only an absent cluster; otherwise verify its configuration.
if [ "${CLUSTER}" = '{}' ]; then
    # Generate a new resource ID without assuming display names are IDs.
    CLUSTER_ID=$(uuidgen)

    # Construct the new cluster path under the discovered location.
    CLUSTER_PATH=${LOCATION}/virtual-network-appliance-clusters/${CLUSTER_ID}

    # Submit the saved cluster request.
    curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${NSX_USER}:${NSX_PASS}" -X PUT https://${NSX_MANAGER}/policy/api/v1${CLUSTER_PATH} \
        -H 'Content-Type: application/json' --data-binary @"${OUTPUT_DIR}/13-add-vna-cluster-cluster-payload.json" >/dev/null
else
    # Verify existing cluster settings before touching appliances.
    jq -e --slurpfile desired "${OUTPUT_DIR}/13-add-vna-cluster-cluster-payload.json" '
        .marked_for_delete != true and .appliance_form_factor == $desired[0].appliance_form_factor
        and .service_type == $desired[0].service_type and .password_managed_by_vcf == true
        and .advanced_configuration.overlay_transport_zone_path == $desired[0].advanced_configuration.overlay_transport_zone_path
        and .advanced_configuration.high_availability_profile == $desired[0].advanced_configuration.high_availability_profile' <<< "${CLUSTER}" >/dev/null

    # Reuse the existing cluster path.
    CLUSTER_PATH=$(jq -er '.path' <<< "${CLUSTER}")
fi

# Read the appliances already in the selected cluster.
NODES=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${CLUSTER_PATH}/virtual-network-appliances)

# Require a complete two-node inventory response before creating nodes.
jq -e '(.results | type) == "array" and (.cursor // "") == ""' <<< "${NODES}" >/dev/null

# Reject unexpected appliances or conflicting hostnames before any node creation.
jq -e --argjson hosts "${VNA_NODE_HOSTNAMES}" --argjson ips "${VNA_MANAGEMENT_IPS}" '
    all(.results[]; .hostname as $host | ($hosts | index($host)) != null)
    and ([.results[].hostname] | length == (unique | length))
    and all(.results[]; .marked_for_delete != true)' <<< "${NODES}" >/dev/null

# Configure each requested appliance.
for INDEX in 0 1; do
    # Select the node hostname and static IPv4 address.
    NODE_HOSTNAME=$(jq -r ".[${INDEX}]" <<< "${VNA_NODE_HOSTNAMES}")
    NODE_IP=$(jq -r ".[${INDEX}]" <<< "${VNA_MANAGEMENT_IPS}")

    # Build the appliance request without host group affinity.
    jq -n --arg host ${NODE_HOSTNAME} --arg ip ${NODE_IP} --arg gateway ${MANAGEMENT_GATEWAY_CIDR} \
        --arg manager ${MANAGER_ID} --argjson placement "${PLACEMENT}" '
        {resource_type:"VirtualNetworkAppliance", display_name:($host | split(".")[0]), hostname:$host,
         management_interface:{network_id:$placement.network, ip_assignment_specs:[{
           ip_assignment_type:"StaticIpv4", default_gateway:[($gateway | split("/")[0])],
           management_port_subnets:[{ip_addresses:[$ip], prefix_length:($gateway | split("/")[1] | tonumber)}]}]},
         vm_deployment_config:{compute_manager_id:$manager, cluster_or_resource_pool_id:$placement.cluster,
           datastore_id:$placement.datastore, reservation_info:{
             memory_reservation:{reservation_percentage:100}, cpu_reservation:{reservation_in_shares:"HIGH_PRIORITY"}}}}' \
        > "${OUTPUT_DIR}/13-add-vna-cluster-node-${INDEX}-payload.json"

    # Find the existing appliance by hostname.
    NODE=$(jq -c --arg host ${NODE_HOSTNAME} '[.results[] | select(.hostname == $host)] | .[0] // {}' <<< "${NODES}")

    # Create only absent appliances and verify existing placement and addresses.
    if [ "${NODE}" = '{}' ]; then
        # Generate a new appliance ID.
        NODE_ID=$(uuidgen)

        # Submit the saved appliance request.
        curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -X PUT \
            https://${NSX_MANAGER}/policy/api/v1${CLUSTER_PATH}/virtual-network-appliances/${NODE_ID} \
            -H 'Content-Type: application/json' --data-binary @"${OUTPUT_DIR}/13-add-vna-cluster-node-${INDEX}-payload.json" >/dev/null
    else
        # Stop when existing node settings differ instead of redeploying it.
        jq -e --slurpfile desired "${OUTPUT_DIR}/13-add-vna-cluster-node-${INDEX}-payload.json" '
            .management_interface == $desired[0].management_interface
            and .vm_deployment_config == $desired[0].vm_deployment_config' <<< "${NODE}" >/dev/null
    fi
done

# Save current realization state without polling.
curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${CLUSTER_PATH}/state \
    -o "${OUTPUT_DIR}/13-add-vna-cluster-cluster-state.json"

# Save current cluster and member health.
curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${CLUSTER_PATH}/status \
    -o "${OUTPUT_DIR}/13-add-vna-cluster-cluster-status.json"

# Display cluster and member health.
jq '{display_name, status, member_status: [.member_status[]? | {display_name, status, management_ips}]}' \
    "${OUTPUT_DIR}/13-add-vna-cluster-cluster-status.json"

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
