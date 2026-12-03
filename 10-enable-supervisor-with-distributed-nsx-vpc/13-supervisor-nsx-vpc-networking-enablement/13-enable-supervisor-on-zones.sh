#!/usr/bin/env bash
#---------------+-----------------------------------------------------------------------------------------------+
# Script Name   | 13-enable-supervisor-on-zones.sh                                                              |
# Updated       | 2026-12-03                                                                                    |
# Version       | 1.25                                                                                          |
# VCF Version   | 9.1.1                                                                                         |
# Description   | Enable Supervisor on an existing zone with Centralized/Distributed NSX VPC                    |
#---------------+-----------------------------------------------------------------------------------------------+

#---------------+-----------------------------------------------------------------------------------------------+
# Requirement   | Details                                                                                       |
#---------------+-----------------------------------------------------------------------------------------------+
# Runtime       | Bash 3.2+, curl 7.76+, jq 1.6+ and tee; macOS or Linux.                                       |
# Access        | vCenter HTTPS 443; System.Read and Namespaces.Manage.                                         |
# Prerequisites | HA/DRS, healthy storage, NSX host preparation and a distributed transit gateway.              |
# Profile       | Default project; distributed-tgw-connectivity-profile from ../12* scripts 14 and 15.          |
# Placement     | platformlab-cl01 in platformlab-dc01; lab-zone-01.                                            |
# Storage       | vSAN Default Storage Policy for control plane, ephemeral disks and images.                    |
# Management    | SDDC-DPortGroup-VM-Mgmt; 192.168.200.111-115/24; gateway 192.168.200.1.                       |
# Workloads     | Private 172.30.0.0/16; services 10.199.0.0/16; native NSX VPC edge.                           |
# Scope         | Supervisor only; run 11-create-supervisor-zone.sh to prepare the zone.                        |
# Completion    | API acceptance only; deployment remains asynchronous. Do not blindly rerun.                   |
# TLS           | Accepts the lab certificate with curl -k.                                                     |
# Output        | Script-named TXT and JSON files directly in output-YYYY-MM-DD/.                               |
#---------------+-----------------------------------------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if an operation or the report pipeline fails.
set -o pipefail

# +----------------+-----------------------------------------------------------+--------------------------------------------------------------+
# | Option         | API endpoint                                              | Placement                                                    |
# +----------------+-----------------------------------------------------------+--------------------------------------------------------------+
# | 13 — Zones     | /supervisors?action=enable_on_zones                       | zones array in payload; supports one or three zones.         |
# +----------------+-----------------------------------------------------------+--------------------------------------------------------------+
# | 14 — Cluster   | /supervisors/{cluster}?action=enable_on_compute_cluster    | Cluster ID in URL; automatically creates a zone if needed.  |
# +----------------+-----------------------------------------------------------+--------------------------------------------------------------+

# +----------------------------------+------------------------------------------+
# | Model                            | VPC_PROFILE_NAME                         |
# +----------------------------------+------------------------------------------+
# | Centralized NSX VPC              | mgmt-vpc-centralized                     |
# | Distributed NSX VPC              | distributed-tgw-connectivity-profile     |
# +----------------------------------+------------------------------------------+

# Set the profile name based on the Network Model
VPC_PROFILE_NAME=distributed-tgw-connectivity-profile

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
MANAGEMENT_NETWORK_NAME=SDDC-DPortGroup-VM-Mgmt
STORAGE_POLICY_NAME='vSAN Default Storage Policy'

MANAGEMENT_FIRST_IP=192.168.200.111
MANAGEMENT_IP_COUNT=5
MANAGEMENT_GATEWAY=192.168.200.1/24
MGMT_DNS_SERVERS='["192.168.200.7","192.168.200.8"]'
MGMT_NTP_SERVERS='["192.168.200.7","192.168.200.8"]'
SEARCH_DOMAINS='["platformlab.vcf"]'
API_DNS_NAMES='["supervisor.platformlab.vcf"]'

WKLD_DNS_SERVERS='["192.168.200.7","192.168.200.8"]'
WKLD_NTP_SERVERS='["192.168.200.7","192.168.200.8"]'
NSX_PROJECT_NAME=Default
PRIVATE_CIDRS='[{"address":"172.30.0.0","prefix":16}]'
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

# Read NSX projects and their connectivity profiles through the vCenter session.
NSX_PROJECTS=$(curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -H "vmware-api-session-id: ${TOKEN}" \
    https://${VCENTER}/api/vcenter/namespace-management/networks/nsx/projects)

# Require exactly one project with the configured display name.
NSX_PROJECT=$(jq -e --arg name "${NSX_PROJECT_NAME}" '
    [.projects[] | select(.name == $name)] |
    if length == 1 then .[0] else error("Expected exactly one NSX project named " + $name) end' \
    <<< "${NSX_PROJECTS}")

# Use the project path returned by vCenter in the Supervisor payload.
NSX_PROJECT_PATH=$(jq -er '.nsx_path | select(type == "string" and length > 0)' <<< "${NSX_PROJECT}")

# Resolve the uniquely named connectivity profile within the selected project.
VPC_PROFILE_PATH=$(jq -er --arg name "${VPC_PROFILE_NAME}" '
    [.vpc_connectivity_profiles[] | select(.name == $name)] |
    if length == 1 then .[0].nsx_path | select(type == "string" and length > 0)
    else error("Expected exactly one VPC connectivity profile named " + $name) end' \
    <<< "${NSX_PROJECT}")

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
    '[.[] | select(.name == $name and .type == "DISTRIBUTED_PORTGROUP")] | select(length == 1) | .[0].network | select(type == "string" and length > 0)' <<< "${NETWORKS}")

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
    --argjson api_names "${API_DNS_NAMES}" --arg project ${NSX_PROJECT_PATH} \
    --arg profile ${VPC_PROFILE_PATH} --argjson private "${PRIVATE_CIDRS}" \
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
          network_type: "NSX_VPC",
          nsx_vpc: {nsx_project: $project, vpc_connectivity_profile: $profile,
            default_private_cidrs: $private},
          services: {dns: {servers: $wkld_dns, search_domains: $domains}, ntp: {servers: $wkld_ntp}},
          ip_management: {dhcp_enabled: false,
            ip_assignments: [{assignee: "SERVICE", ranges: [$service]}]}},
        edge: {provider: "NSX_VPC"},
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
echo "Supervisor enablement accepted: ${SUPERVISOR_ID}. Deployment is asynchronous; monitor Supervisor Management."

# Display the saved request directory.
echo "Saved requests: ${OUTPUT_DIR}"

# Write the terminal report and retain the operation exit status.
} 2>&1 | tee "${REPORT_FILE}"
