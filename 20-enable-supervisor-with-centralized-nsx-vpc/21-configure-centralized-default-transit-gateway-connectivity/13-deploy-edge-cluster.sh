#!/usr/bin/env bash
#------------------+----------------------------------------------------------------------------+
# Script Name      | 13-deploy-edge-cluster.sh                                                  |
# Updated          | 2026-12-03                                                                 |
# Version          | 1.26                                                                       |
# VCF Version      | 9.1.1                                                                      |
# Description      | Deploy two Large Edges and centralized routing using direct REST calls.    |
#------------------+----------------------------------------------------------------------------+

#------------------+----------------------------------------------------------------------------+
# Requirement      | Details                                                                    |
#------------------+----------------------------------------------------------------------------+
# Runtime          | Bash 3.2+; jq 1.6+; curl 7.76+ for --fail-with-body; tee.                  |
# Access           | NSX/vCenter HTTPS TCP 443; NSX admin and vCenter inventory read access.    |
# Placement        | Configured datacenter, cluster and datastore names; no host affinity.      |
# Management       | Configured management network name and new Edge IP settings.               |
# Underlay         | Configured host TEP pool name, TEP VLAN and underlay MTU.                  |
# Backing networks | Port-group names from script 12; IDs resolved through vCenter.             |
# Credentials      | Local NSX/Edge passwords; BGP authentication is empty unless set.          |
# IP blocks        | Script 11 external and private IP blocks must exist.                       |
# Routing          | Configured uplink VLAN, addresses, ASNs and BGP peer; BFD enabled.         |
# Scope            | Deploys Edge/Tier-0; configures the existing transit gateway/profile.      |
# Completion       | Waits for uplinks before BGP and both gateways before completion.          |
# Failure          | Stops on the failed call and prints its HTTP status and error body.        |
# Reruns           | Inspect partial creation first; cluster member replacement is unsupported. |
# TLS              | curl -k accepts the lab certificate.                                       |
# Output           | Script-named TXT and JSON directly in output-YYYY-MM-DD/.                  |
#------------------+----------------------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

# Per-environment inputs: review these settings before running on another environment.
NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'

VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'

EDGE_ROOT_PASSWORD='XXXXXXXXXXXXXXXX'
EDGE_ADMIN_PASSWORD='XXXXXXXXXXXXXXXX'
EDGE_AUDIT_PASSWORD='XXXXXXXXXXXXXXXX'

CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=120
UPLINK_REALIZATION_TIMEOUT=600
GATEWAY_REALIZATION_TIMEOUT=600
POLL_INTERVAL=5

# Select existing placement resources by name in the target vCenter.
DATACENTER_NAME=platformlab-dc01
CLUSTER_NAME=platformlab-cl01
DATASTORE_NAME=platformlab-cl01-ds-vsan01
MANAGEMENT_NETWORK_NAME=SDDC-DPortGroup-VM-Mgmt

# Select the port groups created by script 12 by name.
# fp-eth0: vmnic2 active, vmnic3 standby; fp-eth1: the reverse.
EDGE_UPLINK1_NETWORK_NAME=platformlab-cl01-vds01-pg-edge-uplink1
EDGE_UPLINK2_NETWORK_NAME=platformlab-cl01-vds01-pg-edge-uplink2

EDGE_CLUSTER_NAME=mgmt-nsx-eg-cl01
EDGE1_NAME=mgmt-nsx-eg01
EDGE2_NAME=mgmt-nsx-eg02
EDGE1_FQDN=mgmt-nsx-eg01.platformlab.vcf
EDGE2_FQDN=mgmt-nsx-eg02.platformlab.vcf
EDGE1_MANAGEMENT_IP=192.168.200.45
EDGE2_MANAGEMENT_IP=192.168.200.46
MANAGEMENT_PREFIX=24
MANAGEMENT_GATEWAY=192.168.200.1
EDGE_FORM_FACTOR=LARGE

DNS_SERVERS='["192.168.200.7","192.168.200.8"]'
NTP_SERVERS='["192.168.200.7","192.168.200.8"]'
SEARCH_DOMAINS='["platformlab.vcf"]'

# Select the existing host TEP pool; configure its VLAN and underlay MTU.
TEP_POOL_NAME=platformlab-cl01-tep01
TEP_VLAN=204
# Set zone names when more than one eligible zone of a type exists.
# Empty selects the only non-security zone of the required type.
OVERLAY_TZ_NAME=LAB-TZ-OVERLAY
VLAN_TZ_NAME=nsx-vlan-transportzone
MTU=9000

TIER0_NAME=T0-MGMT
UPLINK_SEGMENT_NAME=mgmt-nsx-eg-uplink-vlan206
UPLINK_VLAN=206
EDGE1_UPLINK_IP=192.168.206.11
EDGE2_UPLINK_IP=192.168.206.12
UPLINK_PREFIX=24
LOCAL_ASN=65033
BGP_PEER_IP=192.168.206.1
BGP_PEER_ASN=65035
# Set the shared BGP password when authentication is required.
BGP_PEER_PASSWORD=''
LOCAL_PASSWORD=""

EXTERNAL_BLOCK_NAME=mgmt-vpc-external
PRIVATE_BLOCK_NAME=mgmt-vpc-private-trgw

#------------------------+-------------------------------------------------------------+-------------------------+-------------+
# Variable               | Selects an existing NSX resource                            | Selected display name   | Resource ID |
#------------------------+-------------------------------------------------------------+-------------------------+-------------+
# ORG_NAME               | Organization.                                               | default                 | default     |
# PROJECT_NAME           | Project within the selected organization.                   | Default                 | default     |
# SITE_NAME              | Site.                                                       | default                 | default     |
# ENFORCEMENT_POINT_NAME | Enforcement point within the selected site.                 | default                 | default     |
# TRANSIT_GATEWAY_NAME   | Transit gateway within the selected project.                | Default Transit Gateway | default     |
# VPC_PROFILE_NAME       | VPC connectivity profile in the selected project to update. | default                 | default     |
#------------------------+-------------------------------------------------------------+-------------------------+-------------+
# Set a display name to select a specific existing resource; these selectors do not create it.
# Empty selects the unique flagged default, or the sole resource if none is flagged.
# Missing or ambiguous selections stop the script.
ORG_NAME=''
PROJECT_NAME=''
SITE_NAME=''
ENFORCEMENT_POINT_NAME=''
TRANSIT_GATEWAY_NAME=''
VPC_PROFILE_NAME=''

# Keep saved request payloads private, including Edge and BGP credentials.
umask 077

# Locate this script so output does not depend on the current working directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Capture today's local date.
DATE=$(date +%Y-%m-%d)

# Select today's saved output directory.
OUTPUT_TODAY=output-${DATE}

# Timestamp this run using local time.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Select this script's directory inside today's output directory.
OUTPUT_DIR=${SCRIPT_DIR}/${OUTPUT_TODAY}

# Create or reuse the daily output directory.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Use the script name for the same-day terminal report.
REPORT_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster.txt

# Capture standard output and errors while preserving the script exit status.
{

# Select the manifest used by script 15.
MANIFEST_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-payloads.json

# Record targets and mark this capture incomplete until all requests succeed.
MANIFEST=$(jq -n --arg script "13-deploy-edge-cluster.sh" --arg created "${RUN_TIMESTAMP}" --arg nsx_manager "${NSX_MANAGER}" --arg vcenter "${VCENTER}" \
    '{schema_version: 1, script: $script, created: $created, complete: false,
      targets: {nsx_manager: $nsx_manager, vcenter: $vcenter}, context: {}, requests: []}')

# Save the initial manifest before any infrastructure request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Open a vCenter API session for inventory discovery.
VC_TOKEN=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${VC_USER}:${VC_PASS}" -X POST https://${VCENTER}/api/session | jq -er 'select(type == "string" and length > 0)')

# Resolve DATACENTER_NAME to exactly one vCenter datacenter identifier.
DATACENTER_ID=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${VC_TOKEN}" -G https://${VCENTER}/api/vcenter/datacenter \
    --data-urlencode "names=${DATACENTER_NAME}" | \
    jq -er --arg name "${DATACENTER_NAME}" '[.[] | select(.name == $name)] |
        if length == 1 then .[0].datacenter | select(type == "string" and length > 0)
        else error("Expected exactly one datacenter: " + $name) end')

# Resolve CLUSTER_NAME to exactly one vCenter cluster identifier.
COMPUTE_ID=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${VC_TOKEN}" -G https://${VCENTER}/api/vcenter/cluster \
    --data-urlencode "names=${CLUSTER_NAME}" --data-urlencode "datacenters=${DATACENTER_ID}" | \
    jq -er --arg name "${CLUSTER_NAME}" '[.[] | select(.name == $name)] |
        if length == 1 then .[0].cluster | select(type == "string" and length > 0)
        else error("Expected exactly one cluster: " + $name) end')

# Resolve DATASTORE_NAME to exactly one vCenter datastore identifier.
DATASTORE_ID=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${VC_TOKEN}" -G https://${VCENTER}/api/vcenter/datastore \
    --data-urlencode "names=${DATASTORE_NAME}" --data-urlencode "datacenters=${DATACENTER_ID}" | \
    jq -er --arg name "${DATASTORE_NAME}" '[.[] | select(.name == $name)] |
        if length == 1 then .[0].datastore | select(type == "string" and length > 0)
        else error("Expected exactly one datastore: " + $name) end')

# Resolve MANAGEMENT_NETWORK_NAME to exactly one vCenter network identifier.
MANAGEMENT_NETWORK_ID=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${VC_TOKEN}" -G https://${VCENTER}/api/vcenter/network \
    --data-urlencode "names=${MANAGEMENT_NETWORK_NAME}" --data-urlencode "datacenters=${DATACENTER_ID}" | \
    jq -er --arg name "${MANAGEMENT_NETWORK_NAME}" '[.[] | select(.name == $name)] |
        if length == 1 then .[0].network | select(type == "string" and length > 0)
        else error("Expected exactly one network: " + $name) end')

# Resolve EDGE_UPLINK1_NETWORK_NAME to exactly one vCenter network identifier.
EDGE_UPLINK1_NETWORK_ID=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${VC_TOKEN}" -G https://${VCENTER}/api/vcenter/network \
    --data-urlencode "names=${EDGE_UPLINK1_NETWORK_NAME}" --data-urlencode "datacenters=${DATACENTER_ID}" | \
    jq -er --arg name "${EDGE_UPLINK1_NETWORK_NAME}" '[.[] | select(.name == $name)] |
        if length == 1 then .[0].network | select(type == "string" and length > 0)
        else error("Expected exactly one network: " + $name) end')

# Resolve EDGE_UPLINK2_NETWORK_NAME to exactly one vCenter network identifier.
EDGE_UPLINK2_NETWORK_ID=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${VC_TOKEN}" -G https://${VCENTER}/api/vcenter/network \
    --data-urlencode "names=${EDGE_UPLINK2_NETWORK_NAME}" --data-urlencode "datacenters=${DATACENTER_ID}" | \
    jq -er --arg name "${EDGE_UPLINK2_NETWORK_NAME}" '[.[] | select(.name == $name)] |
        if length == 1 then .[0].network | select(type == "string" and length > 0)
        else error("Expected exactly one network: " + $name) end')

# Close the vCenter inventory session.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${VC_TOKEN}" -X DELETE https://${VCENTER}/api/session

# Resolve scopes in parent-first order; never assume their API IDs.
for SCOPE in ORG PROJECT SITE ENFORCEMENT_POINT TRANSIT_GATEWAY VPC_PROFILE; do
    # Select the collection beneath the already resolved parent.
    case ${SCOPE} in
        ORG) COLLECTION_PATH=/orgs; SELECTOR=${ORG_NAME} ;;
        PROJECT) COLLECTION_PATH=${ORG_PATH}/projects; SELECTOR=${PROJECT_NAME} ;;
        SITE) COLLECTION_PATH=/infra/sites; SELECTOR=${SITE_NAME} ;;
        ENFORCEMENT_POINT) COLLECTION_PATH=${SITE_PATH}/enforcement-points; SELECTOR=${ENFORCEMENT_POINT_NAME} ;;
        TRANSIT_GATEWAY) COLLECTION_PATH=${PROJECT_PATH}/transit-gateways; SELECTOR=${TRANSIT_GATEWAY_NAME} ;;
        VPC_PROFILE) COLLECTION_PATH=${PROJECT_PATH}/vpc-connectivity-profiles; SELECTOR=${VPC_PROFILE_NAME} ;;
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

    # Select the named scope, or the flagged default/sole scope when no name is set.
    SCOPE_PATH=$(jq -er --arg name "${SELECTOR}" --arg scope "${SCOPE}" --arg parent "${COLLECTION_PATH}/" '
        if $name != "" then map(select(.display_name == $name))
        elif any(.[]; .is_default == true or .default == true)
        then map(select(.is_default == true or .default == true)) else . end |
        if length != 1 then error("Set " + $scope + "_NAME: expected exactly one scope")
        else .[0].path | select(type == "string" and startswith($parent) and length > ($parent | length)) end' \
        <<< "${SCOPE_ITEMS}")

    # Keep the returned API path for dependent queries and payloads.
    case ${SCOPE} in
        ORG) ORG_PATH=${SCOPE_PATH} ;;
        PROJECT) PROJECT_PATH=${SCOPE_PATH} ;;
        SITE) SITE_PATH=${SCOPE_PATH} ;;
        ENFORCEMENT_POINT) ENFORCEMENT_POINT_PATH=${SCOPE_PATH} ;;
        TRANSIT_GATEWAY) TRANSIT_GATEWAY_PATH=${SCOPE_PATH} ;;
        VPC_PROFILE)
            # Require the existing profile to use the selected transit gateway.
            VPC_PROFILE_PATH=$(jq -er --arg path "${SCOPE_PATH}" --arg gateway "${TRANSIT_GATEWAY_PATH}" '
                map(select(.path == $path)) |
                if length == 1 and .[0].transit_gateway_path == $gateway then .[0].path
                else error("Selected VPC connectivity profile uses a different transit gateway") end' \
                <<< "${SCOPE_ITEMS}")
            ;;
    esac
done

# Start a combined inventory for the four required NSX resource collections.
INVENTORY='[]'

# Read every page of each collection before resolving resource names.
for INVENTORY_PATH in /api/v1/fabric/compute-managers /policy/api/v1/infra/ip-pools \
    /policy/api/v1${ENFORCEMENT_POINT_PATH}/transport-zones /policy/api/v1/infra/ip-blocks; do
    # Start with the first page.
    CURSOR=''

    # Follow the server's opaque pagination cursor.
    while :; do
        # Retrieve one inventory page without changing NSX resources.
        PAGE=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}${INVENTORY_PATH} \
            --data-urlencode "cursor=${CURSOR}")

        # Append active objects and reject malformed inventory responses.
        INVENTORY=$(jq -en --argjson inventory "${INVENTORY}" --argjson page "${PAGE}" '
            if ($page.results | type) != "array" then error("Missing inventory results")
            else $inventory + [$page.results[] | select(.marked_for_delete != true)] end')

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

# Match the registered compute manager to the vCenter used for placement lookup.
VCENTER_ID=$(jq -er --arg server "${VCENTER}" '
    [.[] | select(.resource_type == "ComputeManager" and .origin_type == "vCenter" and
        ((.server | ascii_downcase) == ($server | ascii_downcase)))] |
    if length == 1 then .[0].id | select(type == "string" and length > 0)
    else error("Expected exactly one registered vCenter: " + $server) end' <<< "${INVENTORY}")

# Resolve TEP_POOL_NAME to its existing NSX Policy path.
TEP_POOL_PATH=$(jq -er --arg name "${TEP_POOL_NAME}" '
    [.[] | select(.resource_type == "IpAddressPool" and .display_name == $name)] |
    if length == 1 then .[0].path | select(type == "string" and startswith("/infra/"))
    else error("Expected exactly one IpAddressPool: " + $name) end' <<< "${INVENTORY}")

# Resolve EXTERNAL_BLOCK_NAME to its existing NSX Policy path.
EXTERNAL_BLOCK_PATH=$(jq -er --arg name "${EXTERNAL_BLOCK_NAME}" '
    [.[] | select(.resource_type == "IpAddressBlock" and .display_name == $name)] |
    if length == 1 then .[0].path | select(type == "string" and startswith("/infra/"))
    else error("Expected exactly one IpAddressBlock: " + $name) end' <<< "${INVENTORY}")

# Resolve PRIVATE_BLOCK_NAME to its existing NSX Policy path.
PRIVATE_BLOCK_PATH=$(jq -er --arg name "${PRIVATE_BLOCK_NAME}" '
    [.[] | select(.resource_type == "IpAddressBlock" and .display_name == $name)] |
    if length == 1 then .[0].path | select(type == "string" and startswith("/infra/"))
    else error("Expected exactly one IpAddressBlock: " + $name) end' <<< "${INVENTORY}")

# Resolve exactly one eligible overlay zone within the selected enforcement point.
OVERLAY_TZ_PATH=$(jq -er --arg name "${OVERLAY_TZ_NAME}" '
    [.[] | select(.resource_type == "PolicyTransportZone" and .is_security != true and
        .transport_zone_type == "OVERLAY" and ($name == "" or .display_name == $name))] |
    if length == 1 then .[0].path | select(type == "string" and startswith("/infra/sites/"))
    else error("Expected exactly one overlay transport zone; set OVERLAY_TZ_NAME") end' <<< "${INVENTORY}")

# Resolve exactly one eligible vlan zone within the selected enforcement point.
VLAN_TZ_PATH=$(jq -er --arg name "${VLAN_TZ_NAME}" '
    [.[] | select(.resource_type == "PolicyTransportZone" and .is_security != true and
        .transport_zone_type == "VLAN" and ($name == "" or .display_name == $name))] |
    if length == 1 then .[0].path | select(type == "string" and startswith("/infra/sites/"))
    else error("Expected exactly one vlan transport zone; set VLAN_TZ_NAME") end' <<< "${INVENTORY}")

# Save placement names for identity checks against the payload references.
MANIFEST=$(jq --arg compute "${CLUSTER_NAME}" --arg datastore "${DATASTORE_NAME}" \
    --arg management_network "${MANAGEMENT_NETWORK_NAME}" \
    '.context = {compute_name: $compute, datastore_name: $datastore,
      management_network_name: $management_network}' <<< "${MANIFEST}")

# Build the Edge uplink profile with the configured TEP VLAN and MTU.
UPLINK_PROFILE=$(jq -n --arg id ${EDGE_CLUSTER_NAME}-uplinks --argjson vlan ${TEP_VLAN} --argjson mtu ${MTU} \
    '{resource_type: "PolicyUplinkHostSwitchProfile", id: $id, display_name: $id,
      mtu: $mtu, transport_vlan: $vlan,
      teaming: {policy: "LOADBALANCE_SRCID",
        active_list: [{uplink_name: "uplink-1", uplink_type: "PNIC"},
                      {uplink_name: "uplink-2", uplink_type: "PNIC"}]}}')

# Read the existing object to select creation or a revision-aware update.
CURRENT=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" \
    https://${NSX_MANAGER}/policy/api/v1/infra/host-switch-profiles/${EDGE_CLUSTER_NAME}-uplinks --write-out '\n%{http_code}')

# Extract the read status and object.
CURRENT_STATUS=${CURRENT##*$'\n'}
CURRENT_BODY=${CURRENT%$'\n'*}

# Use PUT with the current revision for existing objects; PATCH only creates missing ones.
case ${CURRENT_STATUS} in
    200)
        # Select the documented update operation.
        WRITE_METHOD=PUT
        # Preserve existing settings and revision while applying the requested configuration.
        UPLINK_PROFILE=$(jq --argjson desired "${UPLINK_PROFILE}" '._revision as $revision | . * $desired | ._revision = $revision |
            del(.path,.relative_path,.parent_path,.remote_path,.unique_id,.realization_id,.owner_id,
                .marked_for_delete,.overridden,._system_owned,._protection,._create_time,._create_user,
                ._last_modified_time,._last_modified_user)' <<< "${CURRENT_BODY}")
        ;;
    404)
        # Select creation for an absent object.
        WRITE_METHOD=PATCH
        ;;
    *)
        # Display the read error before any mutation.
        printf '%s\n' "${CURRENT}"
        # Stop rather than guessing whether creation is safe.
        exit 1
        ;;
esac

# Select the saved UPLINK_PROFILE request file.
UPLINK_PROFILE_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-uplink-profile.json

# Write the configuration payload as JSON.
jq . <<< "${UPLINK_PROFILE}" > "${UPLINK_PROFILE_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 UPLINK_PROFILE" --arg file "13-deploy-edge-cluster-uplink-profile.json" \
    --arg service "nsx" --arg request_path "/infra/host-switch-profiles/${EDGE_CLUSTER_NAME}-uplinks" --arg path "/infra/host-switch-profiles/${EDGE_CLUSTER_NAME}-uplinks" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the Edge uplink profile payload.
jq '.' <<< "${UPLINK_PROFILE}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X ${WRITE_METHOD} \
    https://${NSX_MANAGER}/policy/api/v1/infra/host-switch-profiles/${EDGE_CLUSTER_NAME}-uplinks \
    -H 'Content-Type: application/json' --data-binary @"${UPLINK_PROFILE_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the first Edge node with static management addressing and the host TEP pool.
EDGE1_PAYLOAD=$(jq -n \
    --arg id ${EDGE1_NAME} --arg hostname ${EDGE1_FQDN} --arg size ${EDGE_FORM_FACTOR} \
    --arg vc ${VCENTER_ID} --arg compute ${COMPUTE_ID} --arg storage ${DATASTORE_ID} \
    --arg management_network ${MANAGEMENT_NETWORK_ID} --arg management_ip ${EDGE1_MANAGEMENT_IP} \
    --argjson prefix ${MANAGEMENT_PREFIX} --arg gateway ${MANAGEMENT_GATEWAY} \
    --arg uplink1 ${EDGE_UPLINK1_NETWORK_ID} --arg uplink2 ${EDGE_UPLINK2_NETWORK_ID} \
    --arg pool ${TEP_POOL_PATH} --argjson vlan ${TEP_VLAN} \
    --arg overlay ${OVERLAY_TZ_PATH} --arg vlan_zone ${VLAN_TZ_PATH} \
    --arg profile /infra/host-switch-profiles/${EDGE_CLUSTER_NAME}-uplinks \
    --arg root_password "${EDGE_ROOT_PASSWORD}" --arg admin_password "${EDGE_ADMIN_PASSWORD}" \
    --arg audit_password "${EDGE_AUDIT_PASSWORD}" --argjson dns "${DNS_SERVERS}" \
    --argjson ntp "${NTP_SERVERS}" --argjson domains "${SEARCH_DOMAINS}" \
    '{resource_type: "PolicyEdgeTransportNode", id: $id, display_name: $id,
      hostname: $hostname, node_type: "EDGE_NODE", form_factor: $size,
      vm_deployment_config: {placement_type: "PolicyVsphereDeploymentConfig",
        vc_id: $vc, compute_id: $compute, storage_id: $storage},
      appliance_config: {dns_servers: $dns, ntp_servers: $ntp, search_domains: $domains},
      credentials: {cli_username: "admin", cli_password: $admin_password,
        root_password: $root_password, audit_username: "audit", audit_password: $audit_password},
      management_interface: {network_id: $management_network, ip_assignment_specs: [
        {ip_assignment_type: "StaticIpv4", default_gateway: [$gateway],
         management_port_subnets: [{ip_addresses: [$management_ip], prefix_length: $prefix}]}]},
      switch_spec: {switches: [{
        switch_name: "nsxHostSwitch",
        overlay_transport_zone_paths: [$overlay], vlan_transport_zone_paths: [$vlan_zone],
        profile_paths: [{key: "UplinkHostSwitchProfile", value: $profile}],
        pnics: [{device_name: "fp-eth0", uplink_name: "uplink-1", datapath_network_id: $uplink1},
                {device_name: "fp-eth1", uplink_name: "uplink-2", datapath_network_id: $uplink2}],
        tunnel_endpoints: [{vlan: $vlan, ip_assignment_specs: [
          {ip_assignment_type: "StaticIpv4Pool", ip_pool: $pool}]}]
      }]}}')

# Read the existing object to select creation or a revision-aware update.
CURRENT=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" \
    https://${NSX_MANAGER}/policy/api/v1${ENFORCEMENT_POINT_PATH}/edge-transport-nodes/${EDGE1_NAME} --write-out '\n%{http_code}')

# Extract the read status and object.
CURRENT_STATUS=${CURRENT##*$'\n'}
CURRENT_BODY=${CURRENT%$'\n'*}

# Use PUT with the current revision for existing objects; PATCH only creates missing ones.
case ${CURRENT_STATUS} in
    200)
        # Select the documented update operation.
        WRITE_METHOD=PUT
        # Preserve existing settings and revision while applying the requested configuration.
        EDGE1_PAYLOAD=$(jq --argjson desired "${EDGE1_PAYLOAD}" '._revision as $revision | . * $desired | ._revision = $revision |
            del(.path,.relative_path,.parent_path,.remote_path,.unique_id,.realization_id,.owner_id,
                .marked_for_delete,.overridden,._system_owned,._protection,._create_time,._create_user,
                ._last_modified_time,._last_modified_user)' <<< "${CURRENT_BODY}")
        ;;
    404)
        # Select creation for an absent object.
        WRITE_METHOD=PATCH
        ;;
    *)
        # Display the read error before any mutation.
        printf '%s\n' "${CURRENT}"
        # Stop rather than guessing whether creation is safe.
        exit 1
        ;;
esac

# Select the saved EDGE1_PAYLOAD request file.
EDGE1_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-edge1-payload.json

# Write the configuration payload as JSON.
jq . <<< "${EDGE1_PAYLOAD}" > "${EDGE1_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 EDGE1_PAYLOAD" --arg file "13-deploy-edge-cluster-edge1-payload.json" \
    --arg service "nsx" --arg request_path "${ENFORCEMENT_POINT_PATH}/edge-transport-nodes/${EDGE1_NAME}" --arg path "${ENFORCEMENT_POINT_PATH}/edge-transport-nodes/${EDGE1_NAME}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the first Edge node payload.
jq '.credentials |= (.cli_password = "***" | .root_password = "***" | .audit_password = "***")' <<< "${EDGE1_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X ${WRITE_METHOD} \
    https://${NSX_MANAGER}/policy/api/v1${ENFORCEMENT_POINT_PATH}/edge-transport-nodes/${EDGE1_NAME} \
    -H 'Content-Type: application/json' --data-binary @"${EDGE1_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Clone the node configuration with the second node's name and management address.
EDGE2_PAYLOAD=$(jq --arg id ${EDGE2_NAME} --arg hostname ${EDGE2_FQDN} --arg ip ${EDGE2_MANAGEMENT_IP} \
    '.id = $id | .display_name = $id | .hostname = $hostname |
     .management_interface.ip_assignment_specs[0].management_port_subnets[0].ip_addresses = [$ip]' \
    <<< "${EDGE1_PAYLOAD}")

# Read the existing object to select creation or a revision-aware update.
CURRENT=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" \
    https://${NSX_MANAGER}/policy/api/v1${ENFORCEMENT_POINT_PATH}/edge-transport-nodes/${EDGE2_NAME} --write-out '\n%{http_code}')

# Extract the read status and object.
CURRENT_STATUS=${CURRENT##*$'\n'}
CURRENT_BODY=${CURRENT%$'\n'*}

# Use PUT with the current revision for existing objects; PATCH only creates missing ones.
case ${CURRENT_STATUS} in
    200)
        # Select the documented update operation.
        WRITE_METHOD=PUT
        # Preserve existing settings and revision while applying the requested configuration.
        EDGE2_PAYLOAD=$(jq --argjson desired "${EDGE2_PAYLOAD}" '._revision as $revision | . * $desired | ._revision = $revision |
            del(.path,.relative_path,.parent_path,.remote_path,.unique_id,.realization_id,.owner_id,
                .marked_for_delete,.overridden,._system_owned,._protection,._create_time,._create_user,
                ._last_modified_time,._last_modified_user)' <<< "${CURRENT_BODY}")
        ;;
    404)
        # Select creation for an absent object.
        WRITE_METHOD=PATCH
        ;;
    *)
        # Display the read error before any mutation.
        printf '%s\n' "${CURRENT}"
        # Stop rather than guessing whether creation is safe.
        exit 1
        ;;
esac

# Select the saved EDGE2_PAYLOAD request file.
EDGE2_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-edge2-payload.json

# Write the configuration payload as JSON.
jq . <<< "${EDGE2_PAYLOAD}" > "${EDGE2_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 EDGE2_PAYLOAD" --arg file "13-deploy-edge-cluster-edge2-payload.json" \
    --arg service "nsx" --arg request_path "${ENFORCEMENT_POINT_PATH}/edge-transport-nodes/${EDGE2_NAME}" --arg path "${ENFORCEMENT_POINT_PATH}/edge-transport-nodes/${EDGE2_NAME}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the second Edge node payload.
jq '.credentials |= (.cli_password = "***" | .root_password = "***" | .audit_password = "***")' <<< "${EDGE2_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X ${WRITE_METHOD} \
    https://${NSX_MANAGER}/policy/api/v1${ENFORCEMENT_POINT_PATH}/edge-transport-nodes/${EDGE2_NAME} \
    -H 'Content-Type: application/json' --data-binary @"${EDGE2_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the cluster with explicit member IDs for the Tier-0 interface references.
CLUSTER_PAYLOAD=$(jq -n --arg id ${EDGE_CLUSTER_NAME} \
    --arg node1 ${ENFORCEMENT_POINT_PATH}/edge-transport-nodes/${EDGE1_NAME} \
    --arg node2 ${ENFORCEMENT_POINT_PATH}/edge-transport-nodes/${EDGE2_NAME} \
    '{resource_type: "PolicyEdgeCluster", id: $id, display_name: $id,
      policy_edge_nodes: [{id: "0", edge_transport_node_path: $node1},
                         {id: "1", edge_transport_node_path: $node2}]}')

# Read the existing object to select creation or a revision-aware update.
CURRENT=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" \
    https://${NSX_MANAGER}/policy/api/v1${ENFORCEMENT_POINT_PATH}/edge-clusters/${EDGE_CLUSTER_NAME} --write-out '\n%{http_code}')

# Extract the read status and object.
CURRENT_STATUS=${CURRENT##*$'\n'}
CURRENT_BODY=${CURRENT%$'\n'*}

# Use PUT with the current revision for existing objects; PATCH only creates missing ones.
case ${CURRENT_STATUS} in
    200)
        # Select the documented update operation.
        WRITE_METHOD=PUT
        # Preserve existing settings and revision while applying the requested configuration.
        CLUSTER_PAYLOAD=$(jq --argjson desired "${CLUSTER_PAYLOAD}" '._revision as $revision | . * $desired | ._revision = $revision |
            del(.path,.relative_path,.parent_path,.remote_path,.unique_id,.realization_id,.owner_id,
                .marked_for_delete,.overridden,._system_owned,._protection,._create_time,._create_user,
                ._last_modified_time,._last_modified_user)' <<< "${CURRENT_BODY}")
        ;;
    404)
        # Select creation for an absent object.
        WRITE_METHOD=PATCH
        ;;
    *)
        # Display the read error before any mutation.
        printf '%s\n' "${CURRENT}"
        # Stop rather than guessing whether creation is safe.
        exit 1
        ;;
esac

# Select the saved CLUSTER_PAYLOAD request file.
CLUSTER_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-cluster-payload.json

# Write the configuration payload as JSON.
jq . <<< "${CLUSTER_PAYLOAD}" > "${CLUSTER_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 CLUSTER_PAYLOAD" --arg file "13-deploy-edge-cluster-cluster-payload.json" \
    --arg service "nsx" --arg request_path "${ENFORCEMENT_POINT_PATH}/edge-clusters/${EDGE_CLUSTER_NAME}" --arg path "${ENFORCEMENT_POINT_PATH}/edge-clusters/${EDGE_CLUSTER_NAME}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the Edge cluster payload.
jq '.' <<< "${CLUSTER_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X ${WRITE_METHOD} \
    https://${NSX_MANAGER}/policy/api/v1${ENFORCEMENT_POINT_PATH}/edge-clusters/${EDGE_CLUSTER_NAME} \
    -H 'Content-Type: application/json' --data-binary @"${CLUSTER_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the VLAN uplink segment payload.
SEGMENT_PAYLOAD=$(jq -n --arg name ${UPLINK_SEGMENT_NAME} --arg zone ${VLAN_TZ_PATH} --arg vlan ${UPLINK_VLAN} \
    '{resource_type: "Segment", display_name: $name, transport_zone_path: $zone, vlan_ids: [$vlan]}')

# Select the saved SEGMENT_PAYLOAD request file.
SEGMENT_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-segment-payload.json

# Write the configuration payload as JSON.
jq . <<< "${SEGMENT_PAYLOAD}" > "${SEGMENT_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 SEGMENT_PAYLOAD" --arg file "13-deploy-edge-cluster-segment-payload.json" \
    --arg service "nsx" --arg request_path "/infra/segments/${UPLINK_SEGMENT_NAME}" --arg path "/infra/segments/${UPLINK_SEGMENT_NAME}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the VLAN uplink segment payload.
jq '.' <<< "${SEGMENT_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1/infra/segments/${UPLINK_SEGMENT_NAME} \
    -H 'Content-Type: application/json' --data-binary @"${SEGMENT_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the Active/Standby Tier-0 gateway payload.
TIER0_PAYLOAD=$(jq -n --arg name ${TIER0_NAME} \
    '{resource_type: "Tier0", display_name: $name, ha_mode: "ACTIVE_STANDBY"}')

# Select the saved TIER0_PAYLOAD request file.
TIER0_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-tier0-payload.json

# Write the configuration payload as JSON.
jq . <<< "${TIER0_PAYLOAD}" > "${TIER0_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 TIER0_PAYLOAD" --arg file "13-deploy-edge-cluster-tier0-payload.json" \
    --arg service "nsx" --arg request_path "/infra/tier-0s/${TIER0_NAME}" --arg path "/infra/tier-0s/${TIER0_NAME}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the Active/Standby Tier-0 gateway payload.
jq '.' <<< "${TIER0_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1/infra/tier-0s/${TIER0_NAME} \
    -H 'Content-Type: application/json' --data-binary @"${TIER0_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the Tier-0 locale service payload.
LOCALE_PAYLOAD=$(jq -n --arg cluster ${ENFORCEMENT_POINT_PATH}/edge-clusters/${EDGE_CLUSTER_NAME} \
    '{resource_type: "LocaleServices", edge_cluster_path: $cluster,
      route_redistribution_config: {bgp_enabled: true, redistribution_rules: [
        {name: "Advertise transit gateway routes", route_redistribution_types: ["TGW_STATIC"]}]}}')

# Select the saved LOCALE_PAYLOAD request file.
LOCALE_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-locale-payload.json

# Write the configuration payload as JSON.
jq . <<< "${LOCALE_PAYLOAD}" > "${LOCALE_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 LOCALE_PAYLOAD" --arg file "13-deploy-edge-cluster-locale-payload.json" \
    --arg service "nsx" --arg request_path "/infra/tier-0s/${TIER0_NAME}/locale-services/default" --arg path "/infra/tier-0s/${TIER0_NAME}/locale-services/default" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the Tier-0 locale service payload.
jq '.' <<< "${LOCALE_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1/infra/tier-0s/${TIER0_NAME}/locale-services/default \
    -H 'Content-Type: application/json' --data-binary @"${LOCALE_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the first Tier-0 interface payload.
INTERFACE1_PAYLOAD=$(jq -n --arg segment /infra/segments/${UPLINK_SEGMENT_NAME} \
    --arg edge ${ENFORCEMENT_POINT_PATH}/edge-clusters/${EDGE_CLUSTER_NAME}/edge-nodes/0 \
    --arg ip ${EDGE1_UPLINK_IP} --argjson prefix ${UPLINK_PREFIX} --argjson mtu ${MTU} \
    '{resource_type: "Tier0Interface", display_name: "edge1-uplink", type: "EXTERNAL",
      segment_path: $segment, edge_path: $edge, mtu: $mtu,
      subnets: [{ip_addresses: [$ip], prefix_len: $prefix}]}')

# Select the saved INTERFACE1_PAYLOAD request file.
INTERFACE1_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-interface1-payload.json

# Write the configuration payload as JSON.
jq . <<< "${INTERFACE1_PAYLOAD}" > "${INTERFACE1_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 INTERFACE1_PAYLOAD" --arg file "13-deploy-edge-cluster-interface1-payload.json" \
    --arg service "nsx" --arg request_path "/infra/tier-0s/${TIER0_NAME}/locale-services/default/interfaces/edge1-uplink" --arg path "/infra/tier-0s/${TIER0_NAME}/locale-services/default/interfaces/edge1-uplink" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the first Tier-0 interface payload.
jq '.' <<< "${INTERFACE1_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1/infra/tier-0s/${TIER0_NAME}/locale-services/default/interfaces/edge1-uplink \
    -H 'Content-Type: application/json' --data-binary @"${INTERFACE1_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the second Tier-0 interface payload.
INTERFACE2_PAYLOAD=$(jq --arg edge ${ENFORCEMENT_POINT_PATH}/edge-clusters/${EDGE_CLUSTER_NAME}/edge-nodes/1 \
    --arg ip ${EDGE2_UPLINK_IP} \
    '.display_name = "edge2-uplink" | .edge_path = $edge | .subnets[0].ip_addresses = [$ip]' \
    <<< "${INTERFACE1_PAYLOAD}")

# Select the saved INTERFACE2_PAYLOAD request file.
INTERFACE2_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-interface2-payload.json

# Write the configuration payload as JSON.
jq . <<< "${INTERFACE2_PAYLOAD}" > "${INTERFACE2_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 INTERFACE2_PAYLOAD" --arg file "13-deploy-edge-cluster-interface2-payload.json" \
    --arg service "nsx" --arg request_path "/infra/tier-0s/${TIER0_NAME}/locale-services/default/interfaces/edge2-uplink" --arg path "/infra/tier-0s/${TIER0_NAME}/locale-services/default/interfaces/edge2-uplink" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the second Tier-0 interface payload.
jq '.' <<< "${INTERFACE2_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1/infra/tier-0s/${TIER0_NAME}/locale-services/default/interfaces/edge2-uplink \
    -H 'Content-Type: application/json' --data-binary @"${INTERFACE2_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Wait for both uplink router ports before configuring BGP source addresses.
UPLINK_DEADLINE=$((SECONDS + UPLINK_REALIZATION_TIMEOUT))

# Check each interface created above; an empty realization result is not ready.
for UPLINK_INTERFACE in edge1-uplink edge2-uplink; do
    # Select the exact Tier-0 interface intent path.
    UPLINK_PATH=/infra/tier-0s/${TIER0_NAME}/locale-services/default/interfaces/${UPLINK_INTERFACE}

    # Wait until NSX has realized the interface or the shared deadline expires.
    while :; do
        # Read the realized entities for this interface, stopping on HTTP errors.
        UPLINK_REALIZATION=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1/infra/realized-state/realized-entities \
            --data-urlencode "intent_path=${UPLINK_PATH}")

        # Save the latest interface evidence for troubleshooting.
        jq . <<< "${UPLINK_REALIZATION}" > "${OUTPUT_DIR}/13-deploy-edge-cluster-${UPLINK_INTERFACE}-realization.json"

        # Require a realized router port and no pending entities or alarms.
        if jq -e '(.results | type) == "array" and
            any(.results[]; .entity_type == "RealizedLogicalRouterPort") and
            all(.results[]; .state == "REALIZED" and ((.alarms // []) | length) == 0) and
            ((.cursor // "") == "")' <<< "${UPLINK_REALIZATION}" > /dev/null; then
            # Report the interface that is ready for BGP.
            echo "Uplink realized: ${UPLINK_INTERFACE}"
            # Continue with the next interface.
            break
        fi

        # Stop before BGP configuration when the bounded wait expires.
        if [ ${SECONDS} -ge ${UPLINK_DEADLINE} ]; then
            # Show the last realization result, including any NSX alarms.
            jq . <<< "${UPLINK_REALIZATION}"
            # Explain why BGP has not been configured.
            echo "Timed out waiting for uplink realization: ${UPLINK_PATH}" >&2
            # Leave the incomplete manifest for diagnosis.
            exit 1
        fi

        # Report progress while NSX realizes the uplink.
        echo "Waiting for uplink realization: ${UPLINK_INTERFACE}"

        # Allow NSX realization to progress before reading again.
        sleep ${POLL_INTERVAL}
    done
done

# Build the BGP configuration payload.
BGP_PAYLOAD=$(jq -n --arg asn ${LOCAL_ASN} \
    '{resource_type: "BgpRoutingConfig", enabled: true, local_as_num: $asn, ecmp: false}')

# Select the saved BGP_PAYLOAD request file.
BGP_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-bgp-payload.json

# Write the configuration payload as JSON.
jq . <<< "${BGP_PAYLOAD}" > "${BGP_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 BGP_PAYLOAD" --arg file "13-deploy-edge-cluster-bgp-payload.json" \
    --arg service "nsx" --arg request_path "/infra/tier-0s/${TIER0_NAME}/locale-services/default/bgp" --arg path "/infra/tier-0s/${TIER0_NAME}/locale-services/default/bgp" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the BGP configuration payload.
jq '.' <<< "${BGP_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1/infra/tier-0s/${TIER0_NAME}/locale-services/default/bgp \
    -H 'Content-Type: application/json' --data-binary @"${BGP_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the BGP peer payload.
NEIGHBOR_PAYLOAD=$(jq -n --arg peer ${BGP_PEER_IP} --arg asn ${BGP_PEER_ASN} \
    --arg ip1 ${EDGE1_UPLINK_IP} --arg ip2 ${EDGE2_UPLINK_IP} --arg password "${BGP_PEER_PASSWORD:-${LOCAL_PASSWORD}}" \
    '{resource_type: "BgpNeighborConfig", neighbor_address: $peer, remote_as_num: $asn,
      source_addresses: [$ip1, $ip2], password: $password, bfd: {enabled: true},
      route_filtering: [{address_family: "IPV4", enabled: true}]}')

# Select the saved NEIGHBOR_PAYLOAD request file.
NEIGHBOR_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-neighbor-payload.json

# Write the configuration payload as JSON.
jq . <<< "${NEIGHBOR_PAYLOAD}" > "${NEIGHBOR_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 NEIGHBOR_PAYLOAD" --arg file "13-deploy-edge-cluster-neighbor-payload.json" \
    --arg service "nsx" --arg request_path "/infra/tier-0s/${TIER0_NAME}/locale-services/default/bgp/neighbors/upstream-vlan${UPLINK_VLAN}" --arg path "/infra/tier-0s/${TIER0_NAME}/locale-services/default/bgp/neighbors/upstream-vlan${UPLINK_VLAN}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the BGP peer payload.
jq '.password = "***"' <<< "${NEIGHBOR_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1/infra/tier-0s/${TIER0_NAME}/locale-services/default/bgp/neighbors/upstream-vlan${UPLINK_VLAN} \
    -H 'Content-Type: application/json' --data-binary @"${NEIGHBOR_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the transit gateway connection payload.
CONNECTION_PAYLOAD=$(jq -n --arg name ${TIER0_NAME} --arg tier0 /infra/tier-0s/${TIER0_NAME} \
    --arg block ${EXTERNAL_BLOCK_PATH} \
    '{resource_type: "GatewayConnection", display_name: $name, tier0_path: $tier0,
      advertise_outbound_networks: {allow_external_blocks: [$block], allow_private: false}}')

# Select the saved CONNECTION_PAYLOAD request file.
CONNECTION_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-connection-payload.json

# Write the configuration payload as JSON.
jq . <<< "${CONNECTION_PAYLOAD}" > "${CONNECTION_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 CONNECTION_PAYLOAD" --arg file "13-deploy-edge-cluster-connection-payload.json" \
    --arg service "nsx" --arg request_path "/infra/gateway-connections/${TIER0_NAME}" --arg path "/infra/gateway-connections/${TIER0_NAME}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the transit gateway connection payload.
jq '.' <<< "${CONNECTION_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1/infra/gateway-connections/${TIER0_NAME} \
    -H 'Content-Type: application/json' --data-binary @"${CONNECTION_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the centralized transit gateway configuration.
CENTRALIZED_PAYLOAD=$(jq -n --arg cluster ${ENFORCEMENT_POINT_PATH}/edge-clusters/${EDGE_CLUSTER_NAME} \
    '{resource_type: "CentralizedConfig", ha_mode: "ACTIVE_STANDBY", edge_cluster_paths: [$cluster]}')

# Select the saved CENTRALIZED_PAYLOAD request file.
CENTRALIZED_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-centralized-payload.json

# Write the configuration payload as JSON.
jq . <<< "${CENTRALIZED_PAYLOAD}" > "${CENTRALIZED_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 CENTRALIZED_PAYLOAD" --arg file "13-deploy-edge-cluster-centralized-payload.json" \
    --arg service "nsx" --arg request_path "${TRANSIT_GATEWAY_PATH}/centralized-configs/default" --arg path "${TRANSIT_GATEWAY_PATH}/centralized-configs/default" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the centralized transit gateway configuration payload.
jq '.' <<< "${CENTRALIZED_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1${TRANSIT_GATEWAY_PATH}/centralized-configs/default \
    -H 'Content-Type: application/json' --data-binary @"${CENTRALIZED_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the transit gateway attachment to the Tier-0 gateway connection.
ATTACHMENT_PAYLOAD=$(jq -n --arg connection /infra/gateway-connections/${TIER0_NAME} \
    '{resource_type: "TransitGatewayAttachment", connection_path: $connection}')

# Select the saved ATTACHMENT_PAYLOAD request file.
ATTACHMENT_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-attachment-payload.json

# Write the configuration payload as JSON.
jq . <<< "${ATTACHMENT_PAYLOAD}" > "${ATTACHMENT_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 ATTACHMENT_PAYLOAD" --arg file "13-deploy-edge-cluster-attachment-payload.json" \
    --arg service "nsx" --arg request_path "${TRANSIT_GATEWAY_PATH}/attachments/${TIER0_NAME}" --arg path "${TRANSIT_GATEWAY_PATH}/attachments/${TIER0_NAME}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the transit gateway attachment payload.
jq '.' <<< "${ATTACHMENT_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1${TRANSIT_GATEWAY_PATH}/attachments/${TIER0_NAME} \
    -H 'Content-Type: application/json' --data-binary @"${ATTACHMENT_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Build the selected VPC connectivity profile using the IP blocks from script 11.
VPC_PROFILE_PAYLOAD=$(jq -n --arg tgw ${TRANSIT_GATEWAY_PATH} \
    --arg external ${EXTERNAL_BLOCK_PATH} --arg private ${PRIVATE_BLOCK_PATH} \
    '{resource_type: "VpcConnectivityProfile", transit_gateway_path: $tgw,
      external_ip_blocks: [$external], private_tgw_ip_blocks: [$private]}')

# Select the saved VPC_PROFILE_PAYLOAD request file.
VPC_PROFILE_PAYLOAD_FILE=${OUTPUT_DIR}/13-deploy-edge-cluster-vpc-profile-payload.json

# Write the configuration payload as JSON.
jq . <<< "${VPC_PROFILE_PAYLOAD}" > "${VPC_PROFILE_PAYLOAD_FILE}"

# Add the request target and payload file to the manifest.
MANIFEST=$(jq --arg name "13 VPC_PROFILE_PAYLOAD" --arg file "13-deploy-edge-cluster-vpc-profile-payload.json" \
    --arg service "nsx" --arg request_path "${VPC_PROFILE_PATH}" --arg path "${VPC_PROFILE_PATH}" \
    '.requests += [{name: $name, payload_file: $file, service: $service,
      request_path: $request_path, path: $path}]' <<< "${MANIFEST}")

# Save the manifest before submitting the request.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Display the VPC connectivity profile payload.
jq '.' <<< "${VPC_PROFILE_PAYLOAD}"

# Submit the saved configuration payload.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${NSX_USER}:${NSX_PASS}" -X PATCH \
    https://${NSX_MANAGER}/policy/api/v1${VPC_PROFILE_PATH} \
    -H 'Content-Type: application/json' --data-binary @"${VPC_PROFILE_PAYLOAD_FILE}" \
    --write-out '\n%{url_effective} HTTP %{http_code}\n'

# Wait for the Tier-0 and transit gateway to finish configuration before completing the manifest.
for GATEWAY in tier0 transit-gateway; do
    # Allow the configured realization timeout for this gateway.
    GATEWAY_DEADLINE=$((SECONDS + GATEWAY_REALIZATION_TIMEOUT))

    # Select the gateway path without assuming the transit gateway ID.
    case ${GATEWAY} in
        tier0) GATEWAY_PATH=/infra/tier-0s/${TIER0_NAME} ;;
        transit-gateway) GATEWAY_PATH=${TRANSIT_GATEWAY_PATH} ;;
    esac

    # Poll until NSX confirms realization or this gateway times out.
    while :; do
        # Read configuration realization across enforcement points.
        GATEWAY_REALIZATION=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1/infra/realized-state/status \
            --data-urlencode "intent_path=${GATEWAY_PATH}")

        # Save the latest gateway status for troubleshooting.
        jq . <<< "${GATEWAY_REALIZATION}" > "${OUTPUT_DIR}/13-deploy-edge-cluster-${GATEWAY}-realization.json"

        # Require the requested gateway to be published and successfully realized.
        if jq -e --arg path "${GATEWAY_PATH}" '.intent_path == $path and
            .publish_status == "REALIZED" and .consolidated_status.consolidated_status == "SUCCESS" and
            all(.consolidated_status_per_enforcement_point[]?;
                .consolidated_status.consolidated_status == "SUCCESS")' <<< "${GATEWAY_REALIZATION}" > /dev/null; then
            # Report the gateway whose configuration is ready.
            echo "Gateway configured: ${GATEWAY_PATH}"
            # Continue with the next gateway.
            break
        fi

        # Stop without marking the manifest complete when realization times out.
        if [ ${SECONDS} -ge ${GATEWAY_DEADLINE} ]; then
            # Show the final gateway status returned by NSX.
            jq . <<< "${GATEWAY_REALIZATION}"
            # Identify the gateway that did not become ready.
            echo "Timed out waiting for gateway configuration: ${GATEWAY_PATH}" >&2
            # Retain the incomplete manifest for troubleshooting.
            exit 1
        fi

        # Show which gateway is still being configured.
        echo "Waiting for gateway configuration: ${GATEWAY_PATH}"

        # Allow NSX realization to progress before checking again.
        sleep ${POLL_INTERVAL}
    done
done

# Report successful gateway configuration.
echo 'Tier-0 and transit gateway configuration realized.'

# Mark the payload set complete only after API requests and gateway realization succeed.
MANIFEST=$(jq '.complete = true' <<< "${MANIFEST}")

# Save the completed manifest for the read-only audit.
jq . <<< "${MANIFEST}" > "${MANIFEST_FILE}"

# Print the saved payload manifest location.
printf 'Saved payload manifest: %s\n' "${MANIFEST_FILE}"

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
