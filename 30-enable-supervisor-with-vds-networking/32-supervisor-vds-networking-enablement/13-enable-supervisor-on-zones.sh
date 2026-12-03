#!/usr/bin/env bash
#---------------+---------------------------------------------------------------------------------+
# Script Name   | 13-enable-supervisor-on-zones.sh                                                |
# Updated       | 2026-12-03                                                                      |
# Version       | 1.27                                                                            |
# VCF Version   | 9.1.1                                                                           |
# Description   | Enable a VDS Supervisor and Foundation Load Balancer on an existing zone.       |
#---------------+---------------------------------------------------------------------------------+

#---------------+---------------------------------------------------------------------------------+
# Requirement   | Details                                                                         |
#---------------+---------------------------------------------------------------------------------+
# Runtime       | Bash 3.2+, curl 7.76+, jq 1.6+ and tee; macOS or Linux.                         |
# Access        | vCenter HTTPS 443; System.Read and Namespaces.Manage.                           |
# Prerequisites | HA/DRS, healthy storage and existing VDS port groups accessible to the cluster. |
# Placement     | Existing zone attached only to the configured cluster; prepare with script 11.  |
# Configuration | Edit the lab connection, placement, storage, port-group and IP settings below.  |
# Management    | VLAN 195: Supervisor .11-.19; Foundation Load Balancer .20-.29.                 |
# Workloads     | VLAN 196: .11-.199; Kubernetes services 10.199.0.0/16.                          |
# Load balancer | VLAN 197: frontend .20-.29; virtual IPs .30-.199; active/passive nodes.         |
# Storage       | Configured storage policy for Supervisor storage and load-balancer nodes.       |
# Completion    | Submits enablement once; deployment continues asynchronously.                   |
# TLS           | Accepts the lab certificate with curl -k.                                       |
# Output        | Script-named TXT and JSON files directly in output-YYYY-MM-DD/.                 |
#---------------+---------------------------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if an operation or the report pipeline fails.
set -o pipefail

# Edit these connection settings for the target environment.
VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'

CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=120

DATACENTER_NAME=platformlab-dc01
CLUSTER_NAME=platformlab-cl01
ZONE_NAME=lab-zone-01
SUPERVISOR_NAME=lab-supervisor
CONTROL_PLANE_SIZE=MEDIUM
CONTROL_PLANE_COUNT=3
MANAGEMENT_NETWORK_NAME=vlan195-vks-management
STORAGE_POLICY_NAME='vSAN Default Storage Policy'

MANAGEMENT_FIRST_IP=192.168.195.11
MANAGEMENT_IP_COUNT=9
MANAGEMENT_GATEWAY=192.168.195.1/24
MGMT_DNS_SERVERS='["192.168.200.7","192.168.200.8"]'
MGMT_NTP_SERVERS='["192.168.200.7","192.168.200.8"]'
SEARCH_DOMAINS='["platformlab.vcf"]'
API_DNS_NAMES='["supervisor.platformlab.vcf"]'

WKLD_DNS_SERVERS='["192.168.200.7","192.168.200.8"]'
WKLD_NTP_SERVERS='["192.168.200.7","192.168.200.8"]'
WORKLOAD_NETWORK_NAME=vlan196-vks-workload
WORKLOAD_FIRST_IP=192.168.196.11
WORKLOAD_IP_COUNT=189
WORKLOAD_GATEWAY=192.168.196.1/24

FLB_NAME=flb-lab-supervisor
FLB_SIZE=MEDIUM
FLB_AVAILABILITY=ACTIVE_PASSIVE
FLB_MANAGEMENT_PORTGROUP_NAME=vlan195-vks-management
FLB_MANAGEMENT_NETWORK_NAME=flb-vlan195-vks-management
FLB_MANAGEMENT_FIRST_IP=192.168.195.20
FLB_MANAGEMENT_IP_COUNT=180
FLB_MANAGEMENT_GATEWAY=192.168.195.1/24
FLB_FRONTEND_PORTGROUP_NAME=vlan197-vks-virtualserver
FLB_FRONTEND_NETWORK_NAME=flb-vlan197-vks-virtualserver
FLB_FRONTEND_FIRST_IP=192.168.197.20
FLB_FRONTEND_IP_COUNT=10
FLB_FRONTEND_GATEWAY=192.168.197.1/24
FLB_VIP_FIRST_IP=192.168.197.30
FLB_VIP_IP_COUNT=170
FLB_DNS_SERVERS='["192.168.200.7","192.168.200.8"]'
FLB_NTP_SERVERS='["192.168.200.7","192.168.200.8"]'

SERVICE_CIDR=10.199.0.0/16

# Protect saved output files.
umask 077

# Resolve the script directory so output is independent of the working directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Get the local date for the shared output directory.
DATE=$(date +%Y-%m-%d)
OUTPUT_DIR=${SCRIPT_DIR}/output-${DATE}

# Create the private output directory.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Use the current script name for the same-day terminal report.
REPORT_FILE=${OUTPUT_DIR}/13-enable-supervisor-on-zones.txt

# Capture standard output and errors while preserving the script exit status.
{
# Clear the previous Supervisor enablement payload.
printf 'null\n' > "${OUTPUT_DIR}/13-enable-supervisor-on-zones-payload.json"

# Create the vCenter API session.
SESSION=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -u "${VC_USER}:${VC_PASS}" -X POST https://${VCENTER}/api/session)

# Extract the session token.
TOKEN=$(jq -er 'select(type == "string" and length > 0)' <<< "${SESSION}")

# Read datacenter inventory separately so curl failures remain visible.
DATACENTERS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" https://${VCENTER}/api/vcenter/datacenter)

# Resolve the unique configured datacenter.
DATACENTER_ID=$(jq -er --arg name "${DATACENTER_NAME}" \
    '[.[] | select(.name == $name)] | select(length == 1) | .[0].datacenter | select(type == "string" and length > 0)' <<< "${DATACENTERS}")

# Read clusters in the configured datacenter.
CLUSTERS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" --get https://${VCENTER}/api/vcenter/cluster \
    --data-urlencode "datacenters=${DATACENTER_ID}")

# Resolve the unique configured cluster.
CLUSTER_ID=$(jq -er --arg name "${CLUSTER_NAME}" \
    '[.[] | select(.name == $name)] | select(length == 1) | .[0].cluster | select(type == "string" and length > 0)' <<< "${CLUSTERS}")

# Read networks in the configured datacenter.
NETWORKS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" --get https://${VCENTER}/api/vcenter/network \
    --data-urlencode "datacenters=${DATACENTER_ID}")

# Resolve the unique management distributed port group.
NETWORK_ID=$(jq -er --arg name "${MANAGEMENT_NETWORK_NAME}" \
    '[.[] | select(.name == $name and .type == "DISTRIBUTED_PORTGROUP")] |
    if length == 0 then error("Distributed port group not found: " + $name)
    elif length > 1 then error("Multiple distributed port groups found: " + $name)
    else .[0].network | select(type == "string" and length > 0) end' <<< "${NETWORKS}")

# Resolve the unique workload distributed port group.
WORKLOAD_NETWORK_ID=$(jq -er --arg name "${WORKLOAD_NETWORK_NAME}" \
    '[.[] | select(.name == $name and .type == "DISTRIBUTED_PORTGROUP")] |
    if length == 0 then error("Distributed port group not found: " + $name)
    elif length > 1 then error("Multiple distributed port groups found: " + $name)
    else .[0].network | select(type == "string" and length > 0) end' <<< "${NETWORKS}")

# Resolve the unique Foundation Load Balancer management distributed port group.
FLB_MANAGEMENT_NETWORK_ID=$(jq -er --arg name "${FLB_MANAGEMENT_PORTGROUP_NAME}" \
    '[.[] | select(.name == $name and .type == "DISTRIBUTED_PORTGROUP")] |
    if length == 0 then error("Distributed port group not found: " + $name)
    elif length > 1 then error("Multiple distributed port groups found: " + $name)
    else .[0].network | select(type == "string" and length > 0) end' <<< "${NETWORKS}")

# Resolve the unique Foundation Load Balancer frontend distributed port group.
FLB_FRONTEND_NETWORK_ID=$(jq -er --arg name "${FLB_FRONTEND_PORTGROUP_NAME}" \
    '[.[] | select(.name == $name and .type == "DISTRIBUTED_PORTGROUP")] |
    if length == 0 then error("Distributed port group not found: " + $name)
    elif length > 1 then error("Multiple distributed port groups found: " + $name)
    else .[0].network | select(type == "string" and length > 0) end' <<< "${NETWORKS}")

# Read the storage policy inventory.
POLICIES=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" https://${VCENTER}/api/vcenter/storage/policies)

# Resolve the policy used for all three Supervisor storage roles.
POLICY_ID=$(jq -er --arg name "${STORAGE_POLICY_NAME}" \
    '[.[] | select(.name == $name)] | select(length == 1) | .[0].policy | select(type == "string" and length > 0)' <<< "${POLICIES}")

# Find the existing zone prepared by script 11.
ZONES=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" --get https://${VCENTER}/api/vcenter/consumption-domains/zones \
    --data-urlencode "zones=${ZONE_NAME}")

# Require one existing zone; zone creation belongs to script 11.
ZONE_ID=$(jq -er --arg zone "${ZONE_NAME}" '
    [.items[] | select(.zone == $zone)] |
    if length == 1 then .[0].zone
    else error("Expected exactly one existing zone named " + $zone + "; run 11-create-supervisor-zone.sh first") end' <<< "${ZONES}")

# Encode the zone identifier for the association URL.
ZONE_URL_ID=$(jq -rn --arg zone "${ZONE_ID}" '$zone | @uri')

# Read the existing zone membership without changing it.
ZONE_CLUSTERS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" \
    https://${VCENTER}/api/vcenter/consumption-domains/zones/cluster/${ZONE_URL_ID}/associations)

# Require the zone to be attached only to the configured cluster.
jq -e --arg cluster "${CLUSTER_ID}" '
    if . == [$cluster] then true
    else error("Zone must already be attached only to cluster " + $cluster + "; configure it with script 11") end' \
    <<< "${ZONE_CLUSTERS}" > /dev/null

# Build the Supervisor request with the VCF 9.1 sizing identifier and API certificate DNS name.
PAYLOAD=$(jq -n --arg name "${SUPERVISOR_NAME}" --arg zone "${ZONE_ID}" \
    --arg size ${CONTROL_PLANE_SIZE} --argjson nodes ${CONTROL_PLANE_COUNT} \
    --arg network ${NETWORK_ID} --arg policy ${POLICY_ID} \
    --arg first ${MANAGEMENT_FIRST_IP} --argjson count ${MANAGEMENT_IP_COUNT} \
    --arg gateway ${MANAGEMENT_GATEWAY} \
    --argjson mgmt_dns "${MGMT_DNS_SERVERS}" --argjson mgmt_ntp "${MGMT_NTP_SERVERS}" \
    --argjson wkld_dns "${WKLD_DNS_SERVERS}" --argjson wkld_ntp "${WKLD_NTP_SERVERS}" \
    --argjson domains "${SEARCH_DOMAINS}" \
    --argjson api_names "${API_DNS_NAMES}" \
    --arg workload ${WORKLOAD_NETWORK_ID} --arg workload_first ${WORKLOAD_FIRST_IP} \
    --argjson workload_count ${WORKLOAD_IP_COUNT} --arg workload_gateway ${WORKLOAD_GATEWAY} \
    --arg flb_name ${FLB_NAME} --arg flb_size ${FLB_SIZE} --arg availability ${FLB_AVAILABILITY} \
    --arg flb_mgmt ${FLB_MANAGEMENT_NETWORK_ID} --arg flb_mgmt_name ${FLB_MANAGEMENT_NETWORK_NAME} \
    --arg flb_mgmt_first ${FLB_MANAGEMENT_FIRST_IP} --argjson flb_mgmt_count ${FLB_MANAGEMENT_IP_COUNT} \
    --arg flb_mgmt_gateway ${FLB_MANAGEMENT_GATEWAY} \
    --arg flb_frontend ${FLB_FRONTEND_NETWORK_ID} --arg flb_frontend_name ${FLB_FRONTEND_NETWORK_NAME} \
    --arg flb_frontend_first ${FLB_FRONTEND_FIRST_IP} --argjson flb_frontend_count ${FLB_FRONTEND_IP_COUNT} \
    --arg flb_frontend_gateway ${FLB_FRONTEND_GATEWAY} \
    --arg vip_first ${FLB_VIP_FIRST_IP} --argjson vip_count ${FLB_VIP_IP_COUNT} \
    --argjson flb_dns "${FLB_DNS_SERVERS}" --argjson flb_ntp "${FLB_NTP_SERVERS}" \
    --arg service_cidr "${SERVICE_CIDR}" \
    '(($service_cidr | capture("^(?<address>(?:[0-9]{1,3}\\.){3}[0-9]{1,3})/(?<prefix>[0-9]{1,2})$") |
        (.prefix | tonumber) as $prefix |
        (.address | split(".") | map(tonumber)) as $octets |
        select($prefix <= 32 and all($octets[]; . <= 255)) |
        pow(2; 32 - $prefix) as $count |
        select((reduce $octets[] as $octet (0; . * 256 + $octet)) % $count == 0) |
        {address: ($octets | join(".")), count: $count})
      // error("Invalid IPv4 service CIDR: " + $service_cidr)) as $service |
    {zones: [$zone], name: $name,
      control_plane: {
        size_v2: $size, count: $nodes, storage_policy: $policy,
        network: {
          backing: {backing: "NETWORK_SEGMENT", network_segment: {networks: [$network]}},
          services: {dns: {servers: $mgmt_dns, search_domains: $domains}, ntp: {servers: $mgmt_ntp}},
          ip_management: {dhcp_enabled: false, gateway_address: $gateway,
            ip_assignments: [{assignee: "NODE", ranges: [{address: $first, count: $count}]}]}}},
      workloads: {
        network: {
          network_type: "VSPHERE", vsphere: {dvpg: $workload},
          services: {dns: {servers: $wkld_dns, search_domains: $domains}, ntp: {servers: $wkld_ntp}},
          ip_management: {dhcp_enabled: false, gateway_address: $workload_gateway,
            ip_assignments: [{assignee: "NODE", ranges: [{address: $workload_first, count: $workload_count}]},
              {assignee: "SERVICE", ranges: [$service]}]}},
        edge: {id: $flb_name, provider: "VSPHERE_FOUNDATION",
          load_balancer_address_ranges: [{address: $vip_first, count: $vip_count}],
          foundation: {
            deployment_target: {zones: [$zone], storage_policy: $policy,
              deployment_size: $flb_size, availability: $availability},
            interfaces: [
              {personas: ["MANAGEMENT"], network: {network_type: "DVPG",
                dvpg_network: {name: $flb_mgmt_name, network: $flb_mgmt, ipam: "STATIC",
                  ip_config: {gateway: $flb_mgmt_gateway,
                    ip_ranges: [{address: $flb_mgmt_first, count: $flb_mgmt_count}]}}}},
              {personas: ["FRONTEND"], network: {network_type: "DVPG",
                dvpg_network: {name: $flb_frontend_name, network: $flb_frontend, ipam: "STATIC",
                  ip_config: {gateway: $flb_frontend_gateway,
                    ip_ranges: [{address: $flb_frontend_first, count: $flb_frontend_count}]}}}},
              {personas: ["WORKLOAD"], network: {network_type: "PRIMARY_WORKLOAD"}}],
            network_services: {dns: {servers: $flb_dns, search_domains: $domains},
              ntp: {servers: $flb_ntp}}}},
        kube_api_server_options: {security: {certificate_dns_names: $api_names}},
        storage: {ephemeral_storage_policy: $policy, image_storage_policy: $policy}}}')

# Display the complete enablement payload.
jq . <<< "${PAYLOAD}"

# Save the Supervisor enablement payload submitted below.
jq . <<< "${PAYLOAD}" > "${OUTPUT_DIR}/13-enable-supervisor-on-zones-payload.json"

# Submit enablement once; API acceptance does not mean the Supervisor is ready.
RESULT=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" -H 'Content-Type: application/json' -X POST \
    "https://${VCENTER}/api/vcenter/namespace-management/supervisors?action=enable_on_zones" \
    --data-binary @"${OUTPUT_DIR}/13-enable-supervisor-on-zones-payload.json") || {
    # Print the API error body captured by command substitution and stop.
    printf '%s\n' "${RESULT}" >&2
    exit 1
}

# Extract the accepted Supervisor identifier.
SUPERVISOR_ID=$(jq -er 'select(type == "string" and length > 0)' <<< "${RESULT}")

# Close the vCenter API session.
curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" -X DELETE https://${VCENTER}/api/session

# Display the identifier for subsequent readiness inspection.
echo "Supervisor enablement accepted: ${SUPERVISOR_ID}"

# Display the saved request directory.
echo "Saved requests: ${OUTPUT_DIR}"

# Write the terminal report and retain the operation exit status.
} 2>&1 | tee "${REPORT_FILE}"
