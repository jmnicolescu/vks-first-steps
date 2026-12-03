#!/usr/bin/env bash
#---------------+------------------------------------------------------------------+
# Script Name   | 15-verify-vpc-distributed-connectivity.sh                        |
# Updated       | 2026-12-03                                                       |
# Version       | 1.23                                                             |
# VCF Version   | 9.1.1                                                            |
# Description   | Verify configuration and readiness for scripts 11-14.            |
#---------------+------------------------------------------------------------------+

#---------------+------------------------------------------------------------------+
# Requirement   | Details                                                          |
#---------------+------------------------------------------------------------------+
# Runtime       | Bash 3.2+ on macOS or Linux.                                     |
# Tools         | curl, jq 1.6+, and tee.                                          |
# Access        | NSX Policy API read access over HTTPS.                           |
# Scope         | Read current configuration, realization and appliance health.    |
# Inputs        | Same-day JSON from scripts 11-14, VLAN ID and gateway.           |
# Results       | PASS/FAIL/ERROR, evidence JSON and nonzero exit on failure.      |
# TLS           | curl -k accepts the lab appliance certificates.                  |
# Output        | Script-named TXT, JSON and JSONL directly in output-YYYY-MM-DD/. |
#---------------+------------------------------------------------------------------+

# Stop on command failure.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'
CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=60

# Script 11 saves the attachment but omits these connection settings.
VLAN_ID=208
GATEWAY_CIDR=192.168.208.1/24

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
REPORT_FILE=${OUTPUT_DIR}/15-verify-vpc-distributed-connectivity.txt

# Select the saved check plan, individual results and summary.
CHECKS_FILE=${OUTPUT_DIR}/15-verify-vpc-distributed-connectivity-checks.json
RESULTS_FILE=${OUTPUT_DIR}/15-verify-vpc-distributed-connectivity-results.jsonl
SUMMARY_FILE=${OUTPUT_DIR}/15-verify-vpc-distributed-connectivity-summary.json

# Capture standard output and errors while preserving the script exit status.
{
# Timestamp this run for report metadata.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Select today's saved evidence from configuration scripts 11-14.
ATTACHMENT_AFTER_FILE=${OUTPUT_DIR}/11-add-external-connection-attachment-after.json
IP_BLOCK_MANIFEST_FILE=${OUTPUT_DIR}/12-add-vpc-ip-blocks-payloads.json
EXTERNAL_BLOCK_PAYLOAD_FILE=${OUTPUT_DIR}/12-add-vpc-ip-blocks-external-payload.json
PRIVATE_BLOCK_PAYLOAD_FILE=${OUTPUT_DIR}/12-add-vpc-ip-blocks-private-payload.json
CLUSTER_PAYLOAD_FILE=${OUTPUT_DIR}/13-add-vna-cluster-cluster-payload.json
NODE_0_PAYLOAD_FILE=${OUTPUT_DIR}/13-add-vna-cluster-node-0-payload.json
NODE_1_PAYLOAD_FILE=${OUTPUT_DIR}/13-add-vna-cluster-node-1-payload.json
HA_PROFILES_FILE=${OUTPUT_DIR}/13-add-vna-cluster-edge-cluster-high-availability-profiles.json
PROFILE_PAYLOAD_FILE=${OUTPUT_DIR}/14-add-vpc-connectivity-profile-payload.json
PROFILE_AFTER_FILE=${OUTPUT_DIR}/14-add-vpc-connectivity-profile-after.json

# Initialize the evidence files for this run.
printf '{"complete":false}\n' > "${SUMMARY_FILE}"
printf '[]\n' > "${CHECKS_FILE}"
: > "${RESULTS_FILE}"

# Identify this report.
printf 'Distributed VPC checks: scripts 11-14\nStarted: %s\n' "${RUN_TIMESTAMP}"

# Read the transit gateway and VNA paths from the saved profile.
TGW_PATH=$(jq -er '.transit_gateway_path' "${PROFILE_PAYLOAD_FILE}")

# Read the VNA cluster assigned to the profile.
VNA_PATH=$(jq -er '.service_gateway.edge_cluster_paths[0]' "${PROFILE_PAYLOAD_FILE}")

# Read the profile path returned by NSX.
PROFILE_PATH=$(jq -er '.path' "${PROFILE_AFTER_FILE}")

# Read both appliance payloads in deployment order.
NODES=$(jq -es 'select((map(.hostname)|unique|length)==2)' "${NODE_0_PAYLOAD_FILE}" "${NODE_1_PAYLOAD_FILE}")

# Verify the connection and attachment created by script 11.
CONNECTION_CHECKS=$(jq -e --arg tgw "${TGW_PATH}" --argjson vlan "${VLAN_ID}" --arg gateway "${GATEWAY_CIDR}" '
    select(.parent_path==$tgw) |
    [
      {name:"11 External connection", path:.connection_path, mode:"config",
       expected:{resource_type:"DistributedVlanConnection",display_name:.display_name,
                 vlan_id:$vlan,gateway_addresses:[$gateway],subnet_extension_connection:"DISABLED"}},
      {name:"11 Transit gateway attachment", path:.path, mode:"config",
       expected:{connection_path,parent_path,urpf_mode}}
    ]' "${ATTACHMENT_AFTER_FILE}")

# Read the paths recorded for the two IP block requests from script 12.
BLOCK_CHECKS=$(jq -e --arg manager "${NSX_MANAGER}" \
    --arg external_file "${EXTERNAL_BLOCK_PAYLOAD_FILE##*/}" --arg private_file "${PRIVATE_BLOCK_PAYLOAD_FILE##*/}" \
    --slurpfile external "${EXTERNAL_BLOCK_PAYLOAD_FILE}" --slurpfile private "${PRIVATE_BLOCK_PAYLOAD_FILE}" \
    --slurpfile profile "${PROFILE_PAYLOAD_FILE}" '
    select(.complete==true and .targets.nsx_manager==$manager) |
    [.requests[] | select(.payload_file==$external_file) | .path] as $external_paths |
    [.requests[] | select(.payload_file==$private_file) | .path] as $private_paths |
    select(($external_paths|length)==1 and $external_paths==$profile[0].external_ip_blocks and
           ($private_paths|length)==1 and $private_paths==$profile[0].private_tgw_ip_blocks) |
    [
      {name:"12 External IP block", path:$external_paths[0], mode:"config", expected:$external[0]},
      {name:"12 Private IP block", path:$private_paths[0], mode:"config", expected:$private[0]}
    ]' "${IP_BLOCK_MANIFEST_FILE}")

# Verify the script 13 cluster configuration, realization and member health.
CLUSTER_CHECKS=$(jq -e --arg vna "${VNA_PATH}" --argjson nodes "${NODES}" \
    --slurpfile profiles "${HA_PROFILES_FILE}" '
    .advanced_configuration as $settings |
    [$profiles[0][] | select(.path==$settings.high_availability_profile)] as $ha |
    select(($ha|length)==1) |
    [
      {name:"13 VNA cluster", path:$vna, mode:"config", expected:.},
      {name:"13 Overlay zone", path:$settings.overlay_transport_zone_path, mode:"config",
       expected:{is_default:true,transport_zone_type:"OVERLAY"}},
      {name:"13 High availability profile", path:$settings.high_availability_profile, mode:"config",
       expected:{display_name:$ha[0].display_name}},
      {name:"13 Cluster realization", path:($vna+"/state"), mode:"vna_state", expected:null},
      {name:"13 Cluster health", path:($vna+"/status"), mode:"vna_health",
       expected:[$nodes[].management_interface.ip_assignment_specs[].management_port_subnets[].ip_addresses[]]},
      {name:"13 Node membership", path:($vna+"/virtual-network-appliances"), mode:"membership",
       expected:[$nodes[].hostname]}
    ]' "${CLUSTER_PAYLOAD_FILE}")

# Read the expected appliance size.
FORM_FACTOR=$(jq -er '.appliance_form_factor' "${CLUSTER_PAYLOAD_FILE}")

# Check the configuration and readiness of each appliance.
NODE_CHECKS=$(jq --arg path "${VNA_PATH}/virtual-network-appliances" --arg size "${FORM_FACTOR}" '
    [.[] | .management_interface.ip_assignment_specs[0] as $network |
      $network.management_port_subnets[0] as $subnet |
      {name:("13 Node "+.hostname), path:$path, mode:"unique", expected:.},
      {name:("13 Node readiness "+.hostname), path:$path, mode:"node_state",
       expected:{hostname:.hostname,size:$size,ip:$subnet.ip_addresses[0],
                 gateway:$network.default_gateway[0],prefix:($subnet.prefix_length|tostring)}}
    ]' <<< "${NODES}")

# Verify the default profile and gateway configured by script 14.
PROFILE_CHECKS=$(jq --arg profile "${PROFILE_PATH}" --arg tgw "${TGW_PATH}" '
    [
      {name:"14 Default connectivity profile", path:$profile, mode:"config",
       expected:(del(._revision) + {is_default:true})},
      {name:"14 Default transit gateway", path:$tgw, mode:"config",
       expected:{is_default:true,external_ip_signaling_mode:"NONE"}},
      {name:"14 Profile realization", mode:"realization", expected:null,
       path:("/infra/realized-state/status?intent_path="+($profile|@uri))},
      {name:"14 Transit gateway realization", mode:"realization", expected:null,
       path:("/infra/realized-state/status?intent_path="+($tgw|@uri))}
    ]' "${PROFILE_PAYLOAD_FILE}")

# Save the checks in deployment order.
printf '%s\n' "${CONNECTION_CHECKS}" "${BLOCK_CHECKS}" "${CLUSTER_CHECKS}" "${NODE_CHECKS}" "${PROFILE_CHECKS}" |
    jq -es 'add | select(all(.[]; (.path | type=="string" and startswith("/")) and
        (.mode!="config" or (.expected|type=="object" and length>0))))' > "${CHECKS_FILE}"

# Evaluate every check and retain failures without stopping later checks.
while IFS= read -r CHECK; do
    # Extract this check request.
    API_PATH=$(jq -r '.path' <<< "${CHECK}")

    # Resolve each node state path from its unique live hostname.
    if [ "$(jq -r '.mode' <<< "${CHECK}")" = node_state ]; then
        HOSTNAME_EXPECTED=$(jq -r '.expected.hostname' <<< "${CHECK}")
        NODE_PATH=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" "https://${NSX_MANAGER}/policy/api/v1${API_PATH}" |
            jq -er --arg host "${HOSTNAME_EXPECTED}" 'select((.cursor // "")=="") |
              [.results[] | select(.hostname==$host and .marked_for_delete!=true)] |
              select(length==1) | .[0].path | select(type=="string" and startswith("/infra/"))') || NODE_PATH=''
        API_PATH=${NODE_PATH:+${NODE_PATH}/state}
    fi

    # Read the object and retain HTTP failures.
    RESPONSE=''
    if [ -n "${API_PATH}" ]; then
        RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" "https://${NSX_MANAGER}/policy/api/v1${API_PATH}" \
            --write-out '\n%{http_code}' || true)
        CHECK=$(jq --arg path "${API_PATH}" '.path=$path' <<< "${CHECK}")
    fi

    # Compare configuration and health without writing to infrastructure.
    RESULT=$(jq -cn --arg response "${RESPONSE}" --argjson check "${CHECK}" '
      def matches($want):
        . as $actual |
        if ($want|type)=="object" then
          ($actual|type)=="object" and all($want|keys[]; . as $k | $actual[$k] | matches($want[$k]))
        elif ($want|type)=="array" then
          ($actual|type)=="array" and ($actual|length)==($want|length) and
          all($want[]; . as $item | any($actual[]; matches($item)))
        else .==$want end;
      ($response|split("\n")) as $lines | $lines[-1] as $http |
      (try ($lines[0:-1]|join("\n")|fromjson) catch null) as $raw |
      ($raw|walk(if type=="object" then with_entries(select(.key == "password_managed_by_vcf" or (.key|test("password|credentials|secret|token";"i")|not))) else . end)) as $observed |
      (try (
        if $check.mode=="unique" then
          [$observed.results[] | select(.marked_for_delete!=true) | select(matches($check.expected))] | length==1
        elif $check.mode=="membership" then
          ([$observed.results[].hostname]|sort)==($check.expected|sort) and all($observed.results[]; .marked_for_delete!=true)
        elif $check.mode=="vna_state" then
          $observed.consolidated_status=="SUCCESS" and $observed.publish_state.state=="IN_SYNC"
          and ($observed.members_state|length)==2 and all($observed.members_state[]; .configuration_state.consolidated_status=="SUCCESS")
        elif $check.mode=="vna_health" then
          $observed.status=="UP" and ($observed.member_status|length)==2 and all($observed.member_status[]; .status=="UP")
          and ([$observed.member_status[].management_ips[]]|sort)==($check.expected|sort)
        elif $check.mode=="node_state" then
          $observed.virtual_network_appliance_state.configuration_state.consolidated_status=="SUCCESS"
          and $observed.virtual_network_appliance_state.vm_placement_state.form_factor==$check.expected.size
          and ($observed.virtual_network_appliance_state.vm_placement_state.vm_instance_uuid|length)>0
          and $observed.virtual_network_appliance_state.maintenance_mode_state=="DISABLED"
          and any($observed.management_interface_state.realized_ips[]; .ip==$check.expected.ip
            and .default_gateway==$check.expected.gateway and (.prefix_length|tostring)==$check.expected.prefix)
        elif $check.mode=="realization" then $observed.consolidated_status.consolidated_status=="SUCCESS"
        else $observed | matches($check.expected) end
      ) catch false) as $ok |
      {name:$check.name,path:$check.path,
       status:(if $http!="200" or $observed==null or (($observed|type)=="object" and ($observed.cursor//"")!="") then "ERROR"
               elif $ok and ($observed.marked_for_delete//false)!=true then "PASS" else "FAIL" end),
       http_status:$http,expected:$check.expected,observed:$observed}')

    # Save the result and evidence.
    jq -c . <<< "${RESULT}" >> "${RESULTS_FILE}"

    # Show each result and detailed mismatches.
    jq -r '"\(.status)  \(.name)",
      (if .status!="PASS" then "  Expected: \(.expected|tojson)", "  Observed: \(.observed|tojson)" else empty end)' <<< "${RESULT}"
done < <(jq -c '.[]' "${CHECKS_FILE}")

# Save totals after all checks complete.
jq -s '{complete:true,pass:([.[]|select(.status=="PASS")]|length),
    fail:([.[]|select(.status=="FAIL")]|length),error:([.[]|select(.status=="ERROR")]|length),
    verified:all(.[];.status=="PASS")}' "${RESULTS_FILE}" > "${SUMMARY_FILE}"

# Display totals.
jq -r '"Summary: PASS=\(.pass) FAIL=\(.fail) ERROR=\(.error)"' "${SUMMARY_FILE}"

# Print the saved report path.
printf 'Saved report: %s\n' "${REPORT_FILE}"

# Return nonzero when any check failed.
jq -e '.verified' "${SUMMARY_FILE}" >/dev/null

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
