#!/usr/bin/env bash
#-------------+-----------------------------------------------------------------------+
# Script Name | 16-verify-vpc-distributed-connectivity.sh                             |
# Updated     | 2026-12-03                                                            |
# Version     | 1.24                                                                  |
# VCF Version | 9.1.1                                                                 |
# Description | Verify deployment settings and readiness from saved output files.     |
#-------------+-----------------------------------------------------------------------+

#-------------+-----------------------------------------------------------------------+
# Requirement | Details                                                               |
#-------------+-----------------------------------------------------------------------+
# Runtime     | Bash 3.2+, curl, jq 1.6+ and tee.                                     |
# Inputs      | Saved script 11 connection JSON and scripts 12-15 payloads/readbacks. |
# Selection   | Explicit files in the current dated output directory.                 |
# Access      | NSX HTTPS inventory and realization read access.                      |
# Scope       | Read-only NSX configuration, VNA health and realization checks.       |
# Evidence    | Missing or invalid files produce ERROR; no copied lab settings.       |
# Output      | Script-named TXT/JSON files directly in output-YYYY-MM-DD/.           |
# TLS         | curl -k accepts the configured appliance certificate.                 |
#-------------+-----------------------------------------------------------------------+

# Stop on command failure.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'
CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=60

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
REPORT_FILE=${OUTPUT_DIR}/16-verify-vpc-distributed-connectivity.txt

# Capture standard output and errors while preserving the script exit status.
{
# Timestamp this run for report metadata.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Select the saved deployment evidence from the shared output directory.
CONNECTION_FILE=${OUTPUT_DIR}/11-add-external-connection.json
BLOCK_MANIFEST=${OUTPUT_DIR}/12-add-vpc-ip-blocks-payloads.json
EXTERNAL_PAYLOAD=${OUTPUT_DIR}/12-add-vpc-ip-blocks-external-payload.json
PRIVATE_PAYLOAD=${OUTPUT_DIR}/12-add-vpc-ip-blocks-private-payload.json
CLUSTER_PAYLOAD=${OUTPUT_DIR}/13-add-vna-cluster-cluster-payload.json
LOCATION_FILE=${OUTPUT_DIR}/13-add-vna-cluster-enforcement-points.json
NODE_0_PAYLOAD=${OUTPUT_DIR}/13-add-vna-cluster-node-0-payload.json
NODE_1_PAYLOAD=${OUTPUT_DIR}/13-add-vna-cluster-node-1-payload.json
GATEWAY_PAYLOAD=${OUTPUT_DIR}/14-add-distributed-transit-gateway-gateway-payload.json
GATEWAY_AFTER=${OUTPUT_DIR}/14-add-distributed-transit-gateway-gateway-after.json
ATTACHMENT_AFTER=${OUTPUT_DIR}/14-add-distributed-transit-gateway-attachment-after.json
GATEWAY_PROFILE_PAYLOAD=${OUTPUT_DIR}/14-add-distributed-transit-gateway-profile-payload.json
GATEWAY_PROFILE_AFTER=${OUTPUT_DIR}/14-add-distributed-transit-gateway-profile-after.json
PROFILE_PAYLOAD=${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-payload.json
PROFILE_AFTER=${OUTPUT_DIR}/15-add-vpc-connectivity-profile-profile-after.json

# Initialize the report, check plan and result stream for this run.
printf '{"complete":false}\n' > "${OUTPUT_DIR}/16-verify-vpc-distributed-connectivity-summary.json"
printf '[]\n' > "${OUTPUT_DIR}/16-verify-vpc-distributed-connectivity-checks.json"
: > "${OUTPUT_DIR}/16-verify-vpc-distributed-connectivity-results.jsonl"

# Identify the evidence directory and report time.
printf 'Deployment verification: scripts 11-15\nOutput: %s\nStarted: %s\n' "${OUTPUT_DIR}" "${RUN_TIMESTAMP}"

# Start an evidence-based plan without copied lab resource settings.
CHECKS='[]'

# Build each producer's checks independently so missing evidence does not hide other results.
for SCRIPT_NUMBER in 11 12 13 14 15; do
    # Select files and normalize their saved settings into checks.
    case ${SCRIPT_NUMBER} in
        11)
            # Load the single verified connection saved by script 11.
            SOURCE_FILE=${CONNECTION_FILE}
            PLAN=$(jq -es '
                if length == 1 and (.[0] | type) == "object" then .[0]
                else error("Expected one saved connection object") end |
                if .resource_type == "DistributedVlanConnection"
                   and (.path | type == "string" and startswith("/infra/distributed-vlan-connections/"))
                   and (.display_name | type) == "string" and (.vlan_id | type) == "number"
                   and (.gateway_addresses | type) == "array" and (.gateway_addresses | length) > 0
                then [{name:"External connection",path:.path,mode:"config",
                  expected:{resource_type,display_name,vlan_id,gateway_addresses,subnet_extension_connection}}]
                else error("Incomplete connection evidence") end' "${SOURCE_FILE}") || PLAN='null'
            ;;
        12)
            # Use the manifest's exact API paths and submitted IP block payloads.
            SOURCE_FILE=${BLOCK_MANIFEST}
            PLAN=$(jq -en --arg manager ${NSX_MANAGER} --slurpfile manifest "${BLOCK_MANIFEST}" \
                --slurpfile external "${EXTERNAL_PAYLOAD}" --slurpfile private "${PRIVATE_PAYLOAD}" '
                $manifest[0] as $m |
                if $m.complete != true or $m.targets.nsx_manager != $manager or ($m.requests | length) != 2
                then error("Incomplete manifest or different NSX Manager") else . end |
                [[$external[0],"12-add-vpc-ip-blocks-external-payload.json"],
                 [$private[0],"12-add-vpc-ip-blocks-private-payload.json"]][] as $pair |
                [$m.requests[] | select(.payload_file == $pair[1] and .service == "nsx")] as $requests |
                if ($requests | length) != 1 or $pair[0].resource_type != "IpAddressBlock"
                   or ($pair[0].cidrs | type) != "array" or ($pair[0].cidrs | length) == 0
                then error("Invalid IP block payload or manifest target")
                else {name:$pair[0].display_name,path:$requests[0].path,mode:"config",expected:$pair[0]} end' \
                | jq -s 'if length == 2 then . else error("Missing IP block checks") end') || PLAN='null'
            ;;
        13)
            # Derive the VNA lookup scope, cluster settings and both appliance settings from saved JSON.
            SOURCE_FILE=${CLUSTER_PAYLOAD}
            PLAN=$(jq -en --slurpfile cluster "${CLUSTER_PAYLOAD}" --slurpfile locations "${LOCATION_FILE}" \
                --slurpfile node0 "${NODE_0_PAYLOAD}" --slurpfile node1 "${NODE_1_PAYLOAD}" '
                $cluster[0] as $cluster | [$node0[0],$node1[0]] as $nodes |
                [$locations[0][] | select(.marked_for_delete != true)] as $locations |
                if ($locations | length) != 1 or ($locations[0].path | type) != "string"
                   or $cluster.resource_type != "VirtualNetworkApplianceCluster"
                   or ($cluster.display_name | type) != "string" or ($cluster.appliance_form_factor | type) != "string"
                   or any($nodes[]; .resource_type != "VirtualNetworkAppliance" or (.hostname | type) != "string"
                     or (.management_interface | type) != "object" or (.vm_deployment_config | type) != "object")
                   or ([$nodes[].hostname] | unique | length) != ($nodes | length)
                then error("Incomplete VNA deployment evidence")
                else [{name:"VNA cluster",path:($locations[0].path+"/virtual-network-appliance-clusters"),
                       mode:"cluster",expected:$cluster,nodes:$nodes}] end') || PLAN='null'
            ;;
        14)
            # Pair the submitted gateway/profile settings with their returned paths and saved attachment.
            SOURCE_FILE=${GATEWAY_AFTER}
            PLAN=$(jq -en --slurpfile gateway "${GATEWAY_PAYLOAD}" --slurpfile gateway_after "${GATEWAY_AFTER}" \
                --slurpfile attachment "${ATTACHMENT_AFTER}" --slurpfile profile "${GATEWAY_PROFILE_PAYLOAD}" \
                --slurpfile profile_after "${GATEWAY_PROFILE_AFTER}" '
                if $gateway[0].resource_type != "TransitGateway" or $gateway_after[0].resource_type != "TransitGateway"
                   or $profile[0].resource_type != "VpcConnectivityProfile" or $profile_after[0].resource_type != "VpcConnectivityProfile"
                   or $attachment[0].resource_type != "TransitGatewayAttachment"
                   or $profile[0].transit_gateway_path != $gateway_after[0].path
                   or ($attachment[0].path | startswith($gateway_after[0].path+"/attachments/") | not)
                   or ($attachment[0].connection_path | type) != "string"
                then error("Incomplete or inconsistent gateway evidence")
                else [{name:"Distributed transit gateway",path:$gateway_after[0].path,mode:"config",expected:$gateway[0]},
                      {name:"Gateway external attachment",path:$attachment[0].path,mode:"config",
                       expected:($attachment[0] | {resource_type,display_name,connection_path})},
                      {name:"Gateway connectivity profile",path:$profile_after[0].path,mode:"config",expected:$profile[0]}] end') || PLAN='null'
            ;;
        15)
            # Use script 15's payload and returned profile path, including its chosen VNA and NAT settings.
            SOURCE_FILE=${PROFILE_AFTER}
            PLAN=$(jq -en --slurpfile payload "${PROFILE_PAYLOAD}" --slurpfile after "${PROFILE_AFTER}" '
                if $payload[0].resource_type != "VpcConnectivityProfile" or $after[0].resource_type != "VpcConnectivityProfile"
                   or ($payload[0].transit_gateway_path | type) != "string" or ($payload[0].service_gateway | type) != "object"
                   or $payload[0].display_name != $after[0].display_name
                then error("Incomplete connectivity profile evidence")
                else [{name:"VPC connectivity profile",path:$after[0].path,mode:"config",expected:$payload[0]}] end') || PLAN='null'
            ;;
    esac

    # Validate every saved API path and exclude API-managed revision fields from configuration comparisons.
    if PLAN=$(jq -e --arg script ${SCRIPT_NUMBER} --arg source "${SOURCE_FILE}" '
        if type == "array" and length > 0 and all(.[];
           (.path | type) == "string" and (.path | test("^/(infra|orgs)/.+"))
           and (.path | test("[[:space:]?#]|[.][.]|//") | not) and (.expected | type) == "object")
        then map(. + {script:$script,source_file:$source} | .expected |= del(._revision))
        else error("Missing or invalid deployment checks") end' <<< "${PLAN}"); then
        # Retain valid checks from this producer.
        CHECKS=$(jq -n --argjson checks "${CHECKS}" --argjson plan "${PLAN}" '$checks+$plan')
    else
        # Record an input error without guessing resource names or IDs.
        jq -cn --arg script ${SCRIPT_NUMBER} --arg source "${SOURCE_FILE}" '
            {script:$script,source_file:$source,name:"Deployment evidence",status:"ERROR",
             note:"Missing, invalid or inconsistent deployment evidence"}' \
            >> "${OUTPUT_DIR}/16-verify-vpc-distributed-connectivity-results.jsonl"

        # Identify the producer whose output is incomplete.
        printf 'ERROR  [%s] Missing or invalid deployment evidence: %s\n' "${SCRIPT_NUMBER}" "${SOURCE_FILE}"
    fi
done

# Add realization checks for saved gateway and profile paths.
CHECKS=$(jq '
    . + [.[] | select(.expected.resource_type == "TransitGateway" or .expected.resource_type == "VpcConnectivityProfile") |
      {script,source_file,name:(.name+" realization"),mode:"realization",expected:null,
       path:("/infra/realized-state/status?intent_path="+(.path|@uri))}]' <<< "${CHECKS}")

# Iterate through the plan, appending VNA health checks only from uniquely resolved live paths.
INDEX=0
while [ ${INDEX} -lt $(jq 'length' <<< "${CHECKS}") ]; do
    # Select the next saved or derived check.
    CHECK=$(jq -c ".[${INDEX}]" <<< "${CHECKS}")
    API_PATH=$(jq -r '.path' <<< "${CHECK}")
    MODE=$(jq -r '.mode' <<< "${CHECK}")

    # Collect complete inventory for name-based VNA checks.
    if [ "${MODE}" = cluster ] || [ "${MODE}" = nodes ]; then
        # Initialize pagination without filtering deleting resources.
        ITEMS='[]'
        CURSOR=''
        HTTP_STATUS=200

        # Read all pages before resolving a cluster or appliance.
        while :; do
            # Read the next inventory page and retain HTTP errors.
            RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
                -u "${NSX_USER}:${NSX_PASS}" -G https://${NSX_MANAGER}/policy/api/v1${API_PATH} \
                --data-urlencode "cursor=${CURSOR}" --data-urlencode include_mark_for_delete_objects=true \
                --write-out '\n%{http_code}' || printf '\n000')

            # Separate the response status and JSON body.
            HTTP_STATUS=${RESPONSE##*$'\n'}
            BODY=${RESPONSE%$'\n'*}

            # Stop incomplete inventory reads and report them as errors.
            if [ "${HTTP_STATUS}" != 200 ] || ! jq -e '(.results | type) == "array"' <<< "${BODY}" >/dev/null 2>&1; then
                HTTP_STATUS=000
                break
            fi

            # Append the complete page.
            ITEMS=$(jq -n --argjson items "${ITEMS}" --argjson page "${BODY}" '$items+$page.results')

            # Read the next cursor.
            NEXT_CURSOR=$(jq -r '.cursor // empty' <<< "${BODY}")

            # Finish after the final page.
            [ -n "${NEXT_CURSOR}" ] || break

            # Reject a stalled cursor.
            if [ "${NEXT_CURSOR}" = "${CURSOR}" ]; then
                HTTP_STATUS=000
                break
            fi

            # Advance to the next page.
            CURSOR=${NEXT_CURSOR}
        done

        # Represent the completed or failed inventory as a normal check response.
        RESPONSE=$(printf '%s\n%s' "$(jq -n --argjson items "${ITEMS}" '{results:$items}')" "${HTTP_STATUS}")
    else
        # Read the exact saved path or its derived readiness endpoint.
        RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" https://${NSX_MANAGER}/policy/api/v1${API_PATH} \
            --write-out '\n%{http_code}' || printf '\n000')
    fi

    # Compare saved expectations with current configuration and readiness.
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
      ($raw|walk(if type=="object" then with_entries(select(.key == "password_managed_by_vcf" or (.key|test("password|credentials|secret|token";"i")|not))) else . end)) as $d |
      (try (
        if $check.mode=="cluster" then
          [$d.results[] | select(.display_name==$check.expected.display_name)] as $found |
          ($found|length)==1 and $found[0].marked_for_delete!=true and ($found[0] | matches($check.expected))
        elif $check.mode=="nodes" then
          ([$d.results[].hostname]|sort)==([$check.expected[].hostname]|sort)
          and all($d.results[]; .marked_for_delete!=true)
          and all($check.expected[]; . as $want | any($d.results[]; matches($want)))
        elif $check.mode=="vna_state" then
          $d.consolidated_status=="SUCCESS" and $d.publish_state.state=="IN_SYNC"
          and ($d.members_state|length)==$check.expected and all($d.members_state[]; .configuration_state.consolidated_status=="SUCCESS")
        elif $check.mode=="vna_health" then
          $d.status=="UP" and ($d.member_status|length)==($check.expected|length) and all($d.member_status[]; .status=="UP")
          and ([$d.member_status[].management_ips[]]|sort)==($check.expected|sort)
        elif $check.mode=="node_state" then
          $d.virtual_network_appliance_state.configuration_state.consolidated_status=="SUCCESS"
          and $d.virtual_network_appliance_state.vm_placement_state.form_factor==$check.expected.size
          and ($d.virtual_network_appliance_state.vm_placement_state.vm_instance_uuid|length)>0
          and $d.virtual_network_appliance_state.maintenance_mode_state=="DISABLED"
          and any($d.management_interface_state.realized_ips[]; .ip==$check.expected.ip
            and .default_gateway==$check.expected.gateway and (.prefix_length|tostring)==$check.expected.prefix)
        elif $check.mode=="realization" then $d.consolidated_status.consolidated_status=="SUCCESS"
        else $d | matches($check.expected) end
      ) catch false) as $ok |
      {script:$check.script,source_file:$check.source_file,name:$check.name,path:$check.path,mode:$check.mode,
       status:(if $http!="200" or ($d|type)!="object" then "ERROR"
               elif $ok and ($d.marked_for_delete//false)!=true then "PASS" else "FAIL" end),
       http_status:$http,expected:$check.expected,observed:$d}')

    # Save the result and print mismatches beside their source file.
    jq -c . <<< "${RESULT}" >> "${OUTPUT_DIR}/16-verify-vpc-distributed-connectivity-results.jsonl"
    jq -r '"\(.status)  [\(.script)] \(.name)",
      (if .status != "PASS" then "  Source: \(.source_file)", "  Expected: \(.expected|tojson)", "  Observed: \(.observed|tojson)" else empty end)' <<< "${RESULT}"

    # Add readiness checks for a unique cluster even when its configuration differs.
    if [ "${MODE}" = cluster ] && jq -e '
        .http_status == "200" and (.observed.results | type) == "array"' <<< "${RESULT}" >/dev/null; then
        # Require one matching cluster with a path in the queried collection.
        CLUSTER=$(jq -c --argjson check "${CHECK}" '
            [.observed.results[] | select(.display_name == $check.expected.display_name and .marked_for_delete != true)
             | select((.path|type)=="string" and (.path|startswith($check.path+"/")))] |
            if length == 1 then .[0] else {} end' <<< "${RESULT}")

        # Extend the plan only with the resolved cluster path and saved node settings.
        if [ "${CLUSTER}" != '{}' ]; then
            CHECKS=$(jq -n --argjson checks "${CHECKS}" --argjson c "${CHECK}" --argjson cluster "${CLUSTER}" '
                def check($name;$path;$mode;$expected):
                  {script:$c.script,source_file:$c.source_file,name:$name,path:$path,mode:$mode,expected:$expected};
                $checks + [check("VNA cluster realization";($cluster.path+"/state");"vna_state";($c.nodes|length)),
                  check("VNA cluster health";($cluster.path+"/status");"vna_health";
                    [$c.nodes[].management_interface.ip_assignment_specs[].management_port_subnets[].ip_addresses[]]),
                  (check("VNA appliance configuration and membership";($cluster.path+"/virtual-network-appliances");"nodes";$c.nodes)
                    + {size:$c.expected.appliance_form_factor})]')
        fi
    fi

    # Derive individual node readiness checks from returned node paths and saved IP configuration.
    if [ "${MODE}" = nodes ] && jq -e '.http_status == "200"' <<< "${RESULT}" >/dev/null; then
        CHECKS=$(jq -n --argjson checks "${CHECKS}" --argjson c "${CHECK}" --argjson r "${RESULT}" '
            $checks + [$c.expected[] as $want |
              [$r.observed.results[] | select(.hostname==$want.hostname and .marked_for_delete!=true)
               | select((.path|type)=="string" and (.path|startswith($c.path+"/")))] |
              select(length==1) | .[0] as $node | $want.management_interface.ip_assignment_specs[0] as $ip |
              {script:$c.script,source_file:$c.source_file,name:($want.hostname+" readiness"),path:($node.path+"/state"),mode:"node_state",
               expected:{ip:$ip.management_port_subnets[0].ip_addresses[0],gateway:$ip.default_gateway[0],
                 prefix:($ip.management_port_subnets[0].prefix_length|tostring),size:$c.size}}]')
    fi

    # Advance without polling or changing infrastructure.
    INDEX=$((INDEX + 1))
done

# Save the complete plan including derived VNA readiness checks.
jq . <<< "${CHECKS}" > "${OUTPUT_DIR}/16-verify-vpc-distributed-connectivity-checks.json"

# Include input errors and live failures in the final summary.
jq -s '{complete:true,pass:([.[]|select(.status=="PASS")]|length),
    fail:([.[]|select(.status=="FAIL")]|length),error:([.[]|select(.status=="ERROR")]|length),
    verified:(length > 0 and all(.[];.status=="PASS"))}' \
    "${OUTPUT_DIR}/16-verify-vpc-distributed-connectivity-results.jsonl" > "${OUTPUT_DIR}/16-verify-vpc-distributed-connectivity-summary.json"

# Display totals and the saved report path.
jq -r '"Summary: PASS=\(.pass) FAIL=\(.fail) ERROR=\(.error)"' "${OUTPUT_DIR}/16-verify-vpc-distributed-connectivity-summary.json"
printf 'Saved report: %s\n' "${REPORT_FILE}"

# Return nonzero when evidence is incomplete or a live check fails.
jq -e '.verified' "${OUTPUT_DIR}/16-verify-vpc-distributed-connectivity-summary.json" >/dev/null

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
