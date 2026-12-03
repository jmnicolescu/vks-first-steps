#!/usr/bin/env bash
#---------------+--------------------------------------------------------------------------------+
# Script Name   | 15-check-vpc-centralized-connectivity.sh                                       |
# Updated       | 2026-12-03                                                                     |
# Version       | 1.19                                                                           |
# VCF Version   | 9.1.1                                                                          |
# Description   | Compare live configuration with saved scripts 11-14 payloads.                  |
#---------------+--------------------------------------------------------------------------------+

#---------------+--------------------------------------------------------------------------------+
# Requirement   | Details                                                                        |
#---------------+--------------------------------------------------------------------------------+
# Runtime       | Bash 3.2+; curl 7.76+; jq 1.6+; awk; tee.                                      |
# Access        | NSX Policy read access and vCenter inventory read access over HTTPS.           |
# Scope         | Read-only checks plus vCenter session login/logout; no remediation.            |
# Coverage      | Saved payload fields, referenced resources and live readiness.                 |
# Readiness     | Edge deployment/TEPs, cluster health, BGP and gateway realization.             |
# Configuration | Today's payload manifests; empty file settings select latest runs.             |
# Results       | PASS/FAIL/ERROR per requirement, totals and nonzero exit on failure.           |
# Output        | Script-named TXT/JSON files directly in output-YYYY-MM-DD/.                    |
# Limitations   | No secret comparisons or packet tests; see NOT TESTED below.                   |
# TLS           | curl -k accepts lab certificates.                                              |
# Payload files | Requires saved JSON requests; resolves missing script 12 paths in vCenter.     |
#---------------+--------------------------------------------------------------------------------+

# Stop on unexpected local command failures.
set -e

# Return failure if a command or report pipeline fails.
set -o pipefail

NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'
CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=60

VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'
API_RELEASE=9.1.1.0

# Locate saved output relative to this script.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Capture today's local date.
DATE=$(date +%Y-%m-%d)

# Select today's saved output directory.
OUTPUT_TODAY=output-${DATE}

# Read today's deployment payload manifests.
PAYLOADS_11_FILE=${SCRIPT_DIR}/${OUTPUT_TODAY}/11-create-vpc-ip-blocks-payloads.json
PAYLOADS_12_FILE=${SCRIPT_DIR}/${OUTPUT_TODAY}/12-create-edge-uplink-port-groups-payloads.json
PAYLOADS_13_FILE=${SCRIPT_DIR}/${OUTPUT_TODAY}/13-deploy-edge-cluster-payloads.json
PAYLOADS_14_FILE=${SCRIPT_DIR}/${OUTPUT_TODAY}/14-create-vpc-connectivity-profile-payloads.json

# Keep reports and configuration evidence private.
umask 077

# Capture one local date for this report.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)

# Save all output directly in the shared daily directory.
OUTPUT_DIR=${SCRIPT_DIR}/${OUTPUT_TODAY}

# Create the daily report directory when needed.
mkdir -p -m 700 "${OUTPUT_DIR}"

# Select the report overwritten by each same-day run.
REPORT_FILE=${OUTPUT_DIR}/15-check-vpc-centralized-connectivity.txt

# Capture standard output and errors while preserving the script exit status.
{

# Initialize evidence before loading inputs so an interrupted run cannot retain old results.
printf '[]\n' > "${OUTPUT_DIR}/15-check-vpc-centralized-connectivity-checks.json"

# Start a fresh result stream.
: > "${OUTPUT_DIR}/15-check-vpc-centralized-connectivity-results.jsonl"

# Mark this report incomplete until the audit finishes.
printf '{"complete":false}\n' > "${OUTPUT_DIR}/15-check-vpc-centralized-connectivity-summary.json"

# Identify the report and its start time.
printf 'Report: %s\nStarted: %s\n' "${REPORT_FILE}" "${RUN_TIMESTAMP}"

# Start with no embedded expected configuration.
SAVED_REQUESTS='[]'

# Load all four saved payload sets before accessing either appliance.
for SCRIPT_NUMBER in 11 12 13 14; do
    # Select the explicit file variable for this producer.
    case ${SCRIPT_NUMBER} in
        11) SOURCE_SCRIPT=11-create-vpc-ip-blocks; PAYLOADS_FILE=${PAYLOADS_11_FILE}; EXPECTED_COUNT=2 ;;
        12) SOURCE_SCRIPT=12-create-edge-uplink-port-groups; PAYLOADS_FILE=${PAYLOADS_12_FILE}; EXPECTED_COUNT=2 ;;
        13) SOURCE_SCRIPT=13-deploy-edge-cluster; PAYLOADS_FILE=${PAYLOADS_13_FILE}; EXPECTED_COUNT=15 ;;
        14) SOURCE_SCRIPT=14-create-vpc-connectivity-profile; PAYLOADS_FILE=${PAYLOADS_14_FILE}; EXPECTED_COUNT=1 ;;
    esac

    # Find a capture only when no file was explicitly selected.
    if [ -z "${PAYLOADS_FILE}" ]; then
        # Search this producer's manifest files in date order.
        SOURCE_FILES=("${SCRIPT_DIR}"/output-????-??-??/${SOURCE_SCRIPT}-payloads.json)

        # Select the latest attempt, including incomplete runs instead of silently using stale data.
        PAYLOADS_FILE=${SOURCE_FILES[${#SOURCE_FILES[@]}-1]}
    fi

    # Require saved expectations rather than falling back to embedded lab values.
    if [ ! -r "${PAYLOADS_FILE}" ]; then
        # Identify the missing producer capture.
        printf 'ERROR  Set PAYLOADS_%s_FILE or run script %s to save payloads.\n' "${SCRIPT_NUMBER}" "${SCRIPT_NUMBER}"
        # Stop before querying infrastructure without the expected configuration.
        exit 1
    fi

    # Validate the manifest, completion state and target environment.
    PAYLOAD_MANIFEST=$(jq -e --arg nsx "${NSX_MANAGER}" --arg vc "${VCENTER}" \
        --arg api "${API_RELEASE}" --arg script "${SOURCE_SCRIPT}.sh" --argjson count "${EXPECTED_COUNT}" '
        def unresolved_portgroup($manifest):
          $manifest.script == "12-create-edge-uplink-port-groups.sh" and .service == "vcenter"
          and .path == "" and .request_path ==
            ("/DistributedVirtualSwitch/" + $manifest.context.vds_id + "/CreateDVPortgroup_Task");
        . as $manifest |
        if .schema_version != 1 or .script != $script
          or (.requests | type) != "array" or (.requests | length) != $count
          or (.complete != true and
            (.complete != false or (all(.requests[]; unresolved_portgroup($manifest)) | not)))
          or (.targets.nsx_manager != null and .targets.nsx_manager != $nsx)
          or (.targets.vcenter != null and .targets.vcenter != $vc)
          or (.targets.api_release != null and .targets.api_release != $api)
          or any(.requests[]; (.payload_file | type) != "string" or
            (.payload_file | test("^[A-Za-z0-9_-]+[.]json$") | not) or
            (.path | type) != "string" or
            ((.path | startswith("/") | not) and (unresolved_portgroup($manifest) | not)) or
            (.service != "nsx" and .service != "vcenter"))
        then error("Incomplete, invalid or wrong-environment payload manifest") else . end' "${PAYLOADS_FILE}")

    # Locate payload files beside their manifest.
    PAYLOAD_DIRECTORY=$(dirname -- "${PAYLOADS_FILE}")

    # Read the vCenter switch identity and session service from the capture.
    if [ "${SCRIPT_NUMBER}" = 12 ]; then
        # Read the service and switch references needed for the inventory checks.
        SESSION_MANAGER_ID=$(jq -er '.context.session_manager_id | select(test("^[A-Za-z0-9_-]+$"))' <<< "${PAYLOAD_MANIFEST}")
        VDS_ID=$(jq -er '.context.vds_id | select(test("^[A-Za-z0-9_-]+$"))' <<< "${PAYLOAD_MANIFEST}")
    fi

    # Show which saved run supplies the expected configuration.
    printf 'Payload source %s: %s\n' "${SCRIPT_NUMBER}" "${PAYLOADS_FILE}"

    # Load each expected configuration from its saved JSON file.
    while IFS= read -r REQUEST; do
        # Read the payload filename recorded before submission.
        PAYLOAD_FILENAME=$(jq -r '.payload_file' <<< "${REQUEST}")

        # Select this request's saved payload.
        PAYLOAD_FILE=${PAYLOAD_DIRECTORY}/${PAYLOAD_FILENAME}

        # Select the payload schema for validation.
        PAYLOAD_SERVICE=$(jq -r '.service' <<< "${REQUEST}")

        # Validate and load the payload, excluding secrets and server metadata from audit evidence.
        SAVED_PAYLOAD=$(jq -e --arg service "${PAYLOAD_SERVICE}" '
            if type != "object" or
              ($service == "nsx" and (.resource_type | type) != "string") or
              ($service == "vcenter" and ((.spec.name | type) != "string" or .spec.name == ""))
            then error("Invalid saved configuration payload") else . end |
            walk(if type == "object" then with_entries(select(
                (.key | startswith("_") | not) and (.key | test("password|credentials|secret|token"; "i") | not)))
                else . end)' "${PAYLOAD_FILE}")

        # Attach saved values and discovery context to the request target.
        SAVED_REQUESTS=$(jq -n --argjson saved "${SAVED_REQUESTS}" --argjson request "${REQUEST}" \
            --argjson payload "${SAVED_PAYLOAD}" --argjson manifest "${PAYLOAD_MANIFEST}" \
            '$saved + [$request + {payload: $payload, context: $manifest.context}]')
    done < <(jq -c '.requests[]' <<< "${PAYLOAD_MANIFEST}")
done

# Build the vCenter login payload without displaying credentials.
LOGIN_PAYLOAD=$(jq -n --arg user "${VC_USER}" --arg password "${VC_PASS}" \
    '{userName:$user,password:$password}')

# Open a read-only inspection session; login failure must not hide NSX findings.
VCENTER_URL=https://${VCENTER}/sdk/vim25/${API_RELEASE}
LOGIN_RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
    -D - -o /dev/null -X POST "${VCENTER_URL}/SessionManager/${SESSION_MANAGER_ID}/Login" \
    -H 'Content-Type: application/json' -d "${LOGIN_PAYLOAD}" --write-out '\n%{http_code}' || true)

# Extract the session token and HTTP status.
SESSION_ID=$(awk 'tolower($1) == "vmware-api-session-id:" {gsub("\r", "", $2); print $2}' <<< "${LOGIN_RESPONSE}")
LOGIN_STATUS=${LOGIN_RESPONSE##*$'\n'}

# Resolve unrecorded port-group paths by exact name on the captured switch.
if [ "${LOGIN_STATUS}" = 200 ] && [ -n "${SESSION_ID}" ] &&
    jq -e 'any(.[]; .service == "vcenter" and .path == "")' <<< "${SAVED_REQUESTS}" >/dev/null; then
    echo 'Resolving saved uplink port-group names on the distributed switch.'
    PORTGROUPS=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${SESSION_ID}" "${VCENTER_URL}/DistributedVirtualSwitch/${VDS_ID}/portgroup" || true)

    # Resolve names only from a complete switch inventory.
    PORTGROUP_NAMES='[]'
    if jq -e 'type == "array" and all(.[]; .type == "DistributedVirtualPortgroup" and
        (.value | test("^[A-Za-z0-9_-]+$")))' <<< "${PORTGROUPS}" >/dev/null; then
        while IFS= read -r PORTGROUP_ID; do
            # Read the live name of each port group on the switch.
            if PORTGROUP_NAME=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
                -H "vmware-api-session-id: ${SESSION_ID}" \
                "${VCENTER_URL}/DistributedVirtualPortgroup/${PORTGROUP_ID}/name") &&
                jq -e 'type == "string"' <<< "${PORTGROUP_NAME}" >/dev/null; then
                PORTGROUP_NAMES=$(jq --arg id "${PORTGROUP_ID}" --argjson name "${PORTGROUP_NAME}" \
                    '. + [{id: $id, name: $name}]' <<< "${PORTGROUP_NAMES}")
            else
                PORTGROUP_NAMES='[]'
                break
            fi
        done < <(jq -r '.[].value' <<< "${PORTGROUPS}")
    fi

    # Use a configuration path only when the expected name has exactly one match.
    SAVED_REQUESTS=$(jq --argjson portgroups "${PORTGROUP_NAMES}" '
        map(if .service == "vcenter" and .path == "" then
            .payload.spec.name as $name |
            ([$portgroups[] | select(.name == $name)] |
             if length == 1 then "/DistributedVirtualPortgroup/" + .[0].id + "/config" else "" end) as $path |
            .path = $path
        else . end)' <<< "${SAVED_REQUESTS}")
fi

# Derive configuration, dependency and readiness checks from saved request files.
CHECKS=$(jq -n --argjson saved "${SAVED_REQUESTS}" '
    def check($name; $path; $mode; $expected; $service):
      {name: $name, path: $path, mode: $mode, expected: $expected, service: $service};
    ([$saved[] | select(.payload.resource_type == "PolicyUplinkHostSwitchProfile") | .payload.mtu] | unique) as $mtus |
    [$saved[] as $r |
      if $r.service == "vcenter" then
        check($r.name; $r.path; "portgroup";
          ($r.payload.spec + {distributedVirtualSwitch: {value: $r.context.vds_id}}); "vcenter")
      else check($r.name; $r.path; "config"; $r.payload; "nsx") end] +
    [$saved[] as $r | $r.payload as $p |
      if $p.resource_type == "PolicyEdgeTransportNode" then
        check(($r.name + " readiness and realized addresses"); ($r.path + "/state"); "edge_state"; $p; "nsx"),
        check(($r.name + " compute identity"); ("/ClusterComputeResource/" + $p.vm_deployment_config.compute_id + "/name");
          "config"; $r.context.compute_name; "vcenter"),
        check(($r.name + " datastore availability"); ("/Datastore/" + $p.vm_deployment_config.storage_id + "/summary");
          "datastore"; $r.context.datastore_name; "vcenter"),
        check(($r.name + " management network identity"); ("/DistributedVirtualPortgroup/" + $p.management_interface.network_id + "/config");
          "config"; {name: $r.context.management_network_name}; "vcenter"),
        ($p.switch_spec.switches[].tunnel_endpoints[].ip_assignment_specs[] | select(.ip_pool != null) |
          check("Referenced TEP pool"; .ip_pool; "exists"; null; "nsx"))
      elif $p.resource_type == "PolicyEdgeCluster" then
        check(($r.name + " realization"); ($r.path + "/state"); "cluster_state"; null; "nsx"),
        check(($r.name + " operational status"); ($r.path + "/status?source=realtime"); "cluster_status"; null; "nsx")
      elif $p.resource_type == "BgpNeighborConfig" then
        check("BGP sessions on both Edges"; (($r.path | split("/") | .[0:-1] | join("/")) + "/status"); "bgp_payload"; $p; "nsx")
      elif $p.resource_type == "Tier0" or $p.resource_type == "Segment" then
        check(($r.name + " realization"); ("/infra/realized-state/status?intent_path=" + ($r.path | @uri)); "realization"; null; "nsx")
      elif $p.resource_type == "VpcConnectivityProfile" then
        check("Transit gateway realization"; ("/infra/realized-state/status?intent_path=" + ($p.transit_gateway_path | @uri)); "realization"; null; "nsx"),
        check(($r.name + " discoverable"); ($r.path | split("/") | .[0:-1] | join("/")); "listed"; {path: $r.path}; "nsx"),
        check("Transit gateway discoverable"; ($p.transit_gateway_path | split("/") | .[0:-1] | join("/")); "listed"; {path: $p.transit_gateway_path}; "nsx"),
        check("Project discoverable"; ($r.path | split("/") | .[0:-3] | join("/")); "listed";
          {path: ($r.path | split("/") | .[0:-2] | join("/"))}; "nsx")
      elif $p.resource_type == "TransitGatewayAttachment" then
        check(($r.name + " discoverable"); ($r.path | split("/") | .[0:-1] | join("/")); "listed";
          {connection_path: $p.connection_path}; "nsx")
      elif $r.service == "vcenter" then
        check("VDS identity and MTU"; ("/DistributedVirtualSwitch/" + $r.context.vds_id + "/config"); "vds";
          {name: $r.context.vds_name, mtus: $mtus}; "vcenter")
      else empty end] | unique_by([.service, .path, .mode, .expected])')

# Save the derived check plan without credentials.
jq . <<< "${CHECKS}" > "${OUTPUT_DIR}/15-check-vpc-centralized-connectivity-checks.json"

# Initialize the final status.
FAILED=0
PASS_COUNT=0
FAIL_COUNT=0
ERROR_COUNT=0


# Announce the read-only inspection.
echo 'Centralized VPC requirements: configuration and readiness'

# Continue through every requirement so missing resources do not hide later findings.
while IFS= read -r CHECK; do
    # Extract the exact Policy path.
    API_PATH=$(jq -r '.path' <<< "${CHECK}")

    # Select NSX or vCenter for this requirement.
    SERVICE=$(jq -r '.service // "nsx"' <<< "${CHECK}")

    # Show the pending check before waiting for its bounded API request.
    CHECK_NAME=$(jq -r '.name' <<< "${CHECK}")

    # Include the request timeout so a slow response is visible.
    printf 'CHECK %s (request timeout: %ss)\n' "${CHECK_NAME}" "${REQUEST_TIMEOUT}"

    # Measure the elapsed request time.
    REQUEST_STARTED=${SECONDS}

    # Read configuration only; report unavailable vCenter access per affected check.
    if [ "${SERVICE}" = vcenter ]; then
        # Require a successful authenticated inspection session.
        if [ "${LOGIN_STATUS}" != 200 ] || [ -z "${SESSION_ID}" ]; then
            RESPONSE=$(printf '{"error":"vCenter session unavailable"}\n000')
        elif [ -z "${API_PATH}" ]; then
            RESPONSE=$(printf '{"error":"Could not resolve a unique port group on the distributed switch"}\n000')
        else
            # Read the vCenter property with its session token.
            RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
                -H "vmware-api-session-id: ${SESSION_ID}" \
                https://${VCENTER}/sdk/vim25/${API_RELEASE}${API_PATH} \
                --write-out '\n%{http_code}' || true)

        fi
    else
        # Read the NSX object while retaining request failures for the final summary.
        RESPONSE=$(curl -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -u "${NSX_USER}:${NSX_PASS}" \
            https://${NSX_MANAGER}/policy/api/v1${API_PATH} \
            --write-out '\n%{http_code}' || true)
    fi

    # Report request duration, including timeouts.
    REQUEST_ELAPSED=$((SECONDS - REQUEST_STARTED))

    # Compare required fields and remove credentials from the evidence.
    RESULT=$(jq -cn --arg response "${RESPONSE}" --argjson check "${CHECK}" --argjson elapsed "${REQUEST_ELAPSED}" '
        def matches($want):
          . as $actual |
          if ($want|type) == "object" then
            ($actual|type) == "object" and
            all($want|keys[]; . as $key | $actual[$key] | matches($want[$key]))
          elif ($want|type) == "array" then
            ($actual|type) == "array" and ($actual|length) == ($want|length) and
            all($want[]; . as $item | any($actual[]; matches($item)))
          else . == $want end;
        ($response|split("\n")) as $lines |
        ($lines[-1] // "000") as $http |
        (try ($lines[0:-1]|join("\n")|fromjson) catch null) as $raw |
        ($raw|walk(if type == "object" then
          with_entries(select((.key|startswith("_")|not) and (.key|test("password|credentials|secret|token";"i")|not)))
          else . end)) as $data |
        (if ($data|type) == "object" then ($data.cursor // "") else "" end) as $cursor |
        (try (if $check.mode == "listed" then
          any($data.results[]?; matches($check.expected))
          elif $check.mode == "portgroup" then
          ($data | matches($check.expected | del(.numPorts))) and
          (if $check.expected.autoExpand then $data.numPorts >= $check.expected.numPorts
           else $data.numPorts == $check.expected.numPorts end)
          elif $check.mode == "edge_state" then
          $check.expected as $p |
          [$p.management_interface.ip_assignment_specs[] | . as $assignment |
           .management_port_subnets[] | . as $subnet | .ip_addresses[] |
           {ip: ., default_gateway: $assignment.default_gateway[0], prefix_length: ($subnet.prefix_length | tostring)}] as $management |
          [$data.switch_states[]?.tunnel_endpoints[]?.realized_ips[]? | select(.ip != null and .ip != "")] as $teps |
          $data.edge_tn_state.deployment_state.state == "NODE_READY" and
          $data.edge_tn_state.transport_node_state.state == "success" and
          $data.edge_tn_state.consolidated_status == "SUCCESS" and
          $data.edge_tn_state.progress_state.progress == 100 and
          $data.maintenance_mode_state == "DISABLED" and
          $data.vm_placement_state.form_factor == $p.form_factor and
          ($data.management_interface_state.realized_ips | map(.prefix_length |= tostring) | matches($management)) and
          ($teps | length) >= ([$p.switch_spec.switches[].pnics | length] | add)
          elif $check.mode == "bgp_payload" then
          [$data.results[]? |
           select(.neighbor_address == $check.expected.neighbor_address and .connection_state == "ESTABLISHED" and
             (.remote_as_number | tostring) == ($check.expected.remote_as_num | tostring)) |
           .source_address] | unique | sort == ($check.expected.source_addresses | sort)
          elif $check.mode == "cluster_state" then $data.state == "in_sync"
          elif $check.mode == "cluster_status" then $data.edge_cluster_status == "UP"
          elif $check.mode == "realization" then $data.consolidated_status.consolidated_status == "SUCCESS"
          elif $check.mode == "exists" then ($data | type) == "object" and $data.resource_type != null
          elif $check.mode == "datastore" then
            $data.name == $check.expected and $data.accessible == true and $data.maintenanceMode == "normal"
          elif $check.mode == "vds" then
            $data.name == $check.expected.name and ($check.expected.mtus | length) > 0 and
            all($check.expected.mtus[]; . <= $data.maxMtu)
          else $data | matches($check.expected) end) catch false) as $ok |
        {name:$check.name, http_status:$http,
         status:(if $http != "200" or $data == null or $cursor != "" then "ERROR"
                 elif ($data|type) == "object" and ($data.marked_for_delete // false) then "FAIL"
                 elif $ok then "PASS" else "FAIL" end),
         expected:$check.expected, observed:$data, elapsed_seconds:$elapsed,
         note:(if $http == "000" then "No HTTP response; inspect the curl error above (timeout or connection failure)." elif $cursor != "" then "Incomplete paginated result; inspect remaining pages." else "" end)}')

    # Save the sanitized result for this requirement.
    jq -c . <<< "${RESULT}" >> "${OUTPUT_DIR}/15-check-vpc-centralized-connectivity-results.jsonl"

    # Display the result and detailed evidence for failures or BGP session status.
    jq -r '"\(.status)  \(.name) (HTTP \(.http_status), \(.elapsed_seconds)s)",
        (if .status != "PASS" then
          "  Expected: \(.expected|tojson)", "  Observed: \(.observed|tojson)", .note
         elif .name == "BGP sessions on both Edges" then
          (.observed.results[]? | "  \(.source_address) -> \(.neighbor_address): \(.connection_state); received=\(.total_in_prefix_count), advertised=\(.total_out_prefix_count)")
         else empty end)' <<< "${RESULT}"

    # Count every result and preserve a failing exit status.
    STATUS=$(jq -r '.status' <<< "${RESULT}")

    # Update totals without stopping later checks.
    case ${STATUS} in
        PASS) PASS_COUNT=$((PASS_COUNT + 1)) ;;
        FAIL) FAIL_COUNT=$((FAIL_COUNT + 1)); FAILED=1 ;;
        ERROR) ERROR_COUNT=$((ERROR_COUNT + 1)); FAILED=1 ;;
    esac
done < <(jq -c '.[]' <<< "${CHECKS}")

# Close the vCenter inspection session when login succeeded.
if [ -n "${SESSION_ID}" ]; then
    # End the session without hiding any earlier check results.
    if ! curl --fail-with-body -kSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${SESSION_ID}" -X POST \
        https://${VCENTER}/sdk/vim25/${API_RELEASE}/SessionManager/${SESSION_MANAGER_ID}/Logout; then
        # Include logout failure in the final status.
        echo 'ERROR  vCenter session logout failed.'
        # Count the session cleanup error.
        ERROR_COUNT=$((ERROR_COUNT + 1))
        # Return nonzero for incomplete session cleanup.
        FAILED=1
    fi
fi

# Save completed totals, including an unsuccessful audit.
jq -n --arg started "${RUN_TIMESTAMP}" --argjson pass "${PASS_COUNT}" \
    --argjson fail "${FAIL_COUNT}" --argjson error "${ERROR_COUNT}" \
    '{started:$started,complete:true,pass:$pass,fail:$fail,error:$error,verified:($fail == 0 and $error == 0)}' \
    > "${OUTPUT_DIR}/15-check-vpc-centralized-connectivity-summary.json"

# Display complete result totals.
printf 'Summary: PASS=%s FAIL=%s ERROR=%s\n' ${PASS_COUNT} ${FAIL_COUNT} ${ERROR_COUNT}

# State which operational tests cannot be inferred from configuration.
echo 'NOT TESTED: physical switch VLAN/MTU, host physical-NIC wiring, TEP pool subnet membership, DNS/NTP reachability, live BFD sessions, workload NAT and end-to-end traffic. Password values are not audited. Zero advertised BGP prefixes alone is not a failure.'

# Display the final outcome.
if [ ${FAILED} -eq 0 ]; then
    # Report successful checks without claiming end-to-end connectivity.
    echo 'All configured requirements passed.'
else
    # Point to the findings that require attention.
    echo 'One or more checks failed or could not be completed; review FAIL and ERROR above.'
fi

# Print the saved report location.
printf 'Saved report: %s\n' "${REPORT_FILE}"

# Return the audit result after displaying all findings.
exit ${FAILED}

# Write the terminal report and return failure if report writing fails.
} 2>&1 | tee "${REPORT_FILE}"
