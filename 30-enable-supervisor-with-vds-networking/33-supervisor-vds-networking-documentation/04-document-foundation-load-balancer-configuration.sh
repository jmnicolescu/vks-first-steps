#!/usr/bin/env bash
#-------------+------------------------------------------------------------------------------------+
# Script Name | 04-document-foundation-load-balancer-configuration.sh                              |
# Updated     | 2026-12-03                                                                         |
# Version     | 1.11                                                                               |
# VCF Version | 9.1.1.0-545627-2026-09                                                             |
# Description | Document Foundation Load Balancers, virtual services and VDS configuration.        |
#-------------+------------------------------------------------------------------------------------+

#-------------+------------------------------------------------------------------------------------+
# Requirement | Details                                                                            |
#-------------+------------------------------------------------------------------------------------+
# Runtime     | Bash 3.2+ on macOS or Unix.                                                        |
# Tools       | curl, jq 1.6+, tee, fold, awk and standard Unix utilities.                         |
# Access      | vCenter System.Read and inventory access; Supervisor services/EndpointSlices list. |
# API         | vSphere Automation and VI JSON 9.1.1.0; Supervisor Kubernetes API.                 |
# Output      | Write access to output-YYYY-MM-DD beside this script.                              |
#-------------+------------------------------------------------------------------------------------+

# Stop on command and pipeline failures.
set -euo pipefail

# Restrict generated files to the current user.
umask 077

# Connection settings.
VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'

API_INSECURE_TLS=true
API_CONNECT_TIMEOUT_SECONDS=15
API_MAX_TIME_SECONDS=120

SUPERVISOR_API_ENDPOINT="192.168.208.4"
API_RELEASE=9.1.1.0

# Resolve the report location and capture its timestamp.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)
OUTPUT_DIR="$SCRIPT_DIR/output-${RUN_TIMESTAMP:0:10}"
REPORT_FILE="$OUTPUT_DIR/04-foundation-load-balancer-configuration-report-$RUN_TIMESTAMP.txt"
PARTIAL_FILE="$REPORT_FILE.partial"
VIM_SESSION=''
VIM_MANAGER=''
VIM_VIEW=''
SESSION_PATH='/api/session'
LOAD_BALANCERS_PATH='/api/vcenter/foundation-load-balancers'
SUPERVISOR_LOGIN_PATH='/wcp/login'
SERVICES_PATH='/api/v1/services'
ENDPOINTSLICES_PATH='/apis/discovery.k8s.io/v1/endpointslices'
SUPERVISOR_URL=''
SELECTED_SUPERVISOR=''
BASE_URL=''
WORK_DIR=''
SESSION_TOKEN=''
HTTP_STATUS=''
CURL_ARGS=()
JSON_FILE=''
STARTED_GMT=''
ENDED_GMT=''
FAILURE_REASON=''
TRANSPORT_ERROR=''
CURRENT_OPERATION=''

# Report a controlled failure without exposing response bodies or credentials.
fail() {
  FAILURE_REASON="$*"
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

# Describe transport failures without exposing credentials, response bodies or raw curl diagnostics.
transport_error() {
  local code="$1" method="$2" url="$3" reason
  case "$code" in
    6) reason='DNS resolution failed' ;;
    7) reason='TCP connection failed' ;;
    28) reason='Request timed out' ;;
    35) reason='TLS handshake failed' ;;
    60) reason='TLS certificate verification failed' ;;
    *) reason='Transport failure' ;;
  esac
  TRANSPORT_ERROR="$method $url: $reason (curl exit $code)."
}

# Central transport: private response file, bounded TLS-aware requests, no body and no retries.
# Basic credentials authenticate POST; a private header file authenticates subsequent operations.
# Curl errors are suppressed to avoid exposing server-provided sensitive text.
api_request() {
  local method="$1" path="$2"
  CURRENT_OPERATION="$method $BASE_URL$path"
  if [[ "$method" == POST ]]; then
    HTTP_STATUS=$(curl -q "${CURL_ARGS[@]}" --user "$VC_USER:$VC_PASS" \
      --request "$method" --output "$WORK_DIR/response.json" --write-out '%{http_code}' \
      "$BASE_URL$path" 2> "$WORK_DIR/curl-error") || {
      transport_error "$?" "$method" "$BASE_URL$path"
      return 1
    }
  else
    HTTP_STATUS=$(curl -q "${CURL_ARGS[@]}" --header "@$WORK_DIR/session-header" \
      --request "$method" --output "$WORK_DIR/response.json" --write-out '%{http_code}' \
      "$BASE_URL$path" 2> "$WORK_DIR/curl-error") || {
      transport_error "$?" "$method" "$BASE_URL$path"
      return 1
    }
  fi
}

# POST /api/session: Basic login, no body/query; require 201 and a nonempty string token.
create_session() {
  api_request POST "$SESSION_PATH" || fail "$TRANSPORT_ERROR"
  [[ "$HTTP_STATUS" == 201 ]] || fail "Login returned HTTP $HTTP_STATUS."
  jq -e 'type == "string" and length > 0 and (test("[\r\n]") | not)' \
    "$WORK_DIR/response.json" >/dev/null 2>&1 || fail 'Invalid session response.'
  SESSION_TOKEN=$(jq -r '.' "$WORK_DIR/response.json")
  printf 'vmware-api-session-id: %s\n' "$SESSION_TOKEN" > "$WORK_DIR/session-header"
}

# DELETE /api/session: authenticated logout, no body/query; expect 204, warn on failure.
revoke_session() {
  [[ -n "$SESSION_TOKEN" ]] || return 0
  if ! api_request DELETE "$SESSION_PATH"; then
    printf 'WARNING: Session logout transport failed.\n' >&2
  elif [[ "$HTTP_STATUS" != 204 ]]; then
    printf 'WARNING: Session logout returned HTTP %s.\n' "$HTTP_STATUS" >&2
  fi
  SESSION_TOKEN=''
}

# Preserve failure status, close the session and remove only this run's private resources.
cleanup() {
  local status=$?
  trap - EXIT INT TERM
  set +e
  # Release the inventory view and both sessions after success or failure.
  if [[ -n "$VIM_VIEW" ]]; then vim_request POST "/ContainerView/$VIM_VIEW/DestroyView" >/dev/null; fi
  if [[ -n "$VIM_SESSION" ]]; then vim_request POST "/SessionManager/$VIM_MANAGER/Logout" >/dev/null; fi
  revoke_session
  [[ -z "$WORK_DIR" ]] || rm -rf "$WORK_DIR"
  if [[ "$status" != 0 && -f "$PARTIAL_FILE" ]]; then
    printf 'Incomplete report. Partial output: %s\n' "$PARTIAL_FILE" >&2
  fi
  exit "$status"
}

# Validate JSON shape using the operation-specific schema check, then redact sensitive keys.
validate_response() {
  local predicate="$1" destination="$2" summary
  [[ "$HTTP_STATUS" == 200 ]] || fail "Collection returned HTTP $HTTP_STATUS; inventory is incomplete."
  jq empty "$WORK_DIR/response.json" >/dev/null 2>&1 || fail "Invalid JSON from $CURRENT_OPERATION."
  if ! jq -e "$predicate" "$WORK_DIR/response.json" >/dev/null 2>&1; then
    summary=$(jq -c '
      if type != "object" then {response_type:type}
      else {response_type:type,kind:.kind,items_type:(.items|type),
        item_shapes:(if (.items|type)=="array" then
          [.items[] | if type != "object" then {item_type:type} else
            {kind:(try .kind catch null),service_type:(try .spec.type catch null),
             ports_type:((try .spec.ports catch null)|type),
             endpoints_type:(.endpoints|type),slice_ports_type:(.ports|type)} end] | unique | .[:5]
          else [] end)} end' "$WORK_DIR/response.json")
    fail "Unexpected response schema from $CURRENT_OPERATION. Structure: $summary"
  fi
  jq 'walk(if type == "object" then with_entries(
    if (.key | test("password|secret|private_key|passphrase|token|credential"; "i"))
    then .value = "[redacted]" else . end) else . end)' \
    "$WORK_DIR/response.json" > "$destination"
}

# GET instance inventory: session auth, System.Read, no body/query; 200 and unique string IDs.
get_load_balancer_inventory() {
  api_request GET "$LOAD_BALANCERS_PATH" || fail "$TRANSPORT_ERROR"
  validate_response 'type == "object" and (.load_balancers | type == "array" and
    all(.[]; type == "string" and length > 0) and (length == (unique | length)))' "$WORK_DIR/list.json"
}

# GET instance configuration: encoded ID, session auth, System.Read, no body/query; 200 Info.
# Validate required top-level fields and identity before using nested data.
get_load_balancer_info() {
  local encoded
  encoded=$(jq -rn --arg id "$1" '$id | @uri')
  api_request GET "$LOAD_BALANCERS_PATH/$encoded" || fail "$TRANSPORT_ERROR"
  validate_response 'type == "object" and
    ([.id,.name,.owner] | all(.[]; type == "string")) and
    (.replica | type == "number") and
    ([.size,.version,.placement_spec,.network_config_spec,.node_info_map,.runtime] |
      all(.[]; type == "object"))' "$WORK_DIR/info.json"
  jq -e --arg id "$1" '.id == $id' "$WORK_DIR/info.json" >/dev/null || fail 'Instance ID mismatch.'
}

# GET node inventory: encoded instance ID, session auth, System.Read, no body/query; 200 ID array.
get_node_inventory() {
  local encoded
  encoded=$(jq -rn --arg id "$1" '$id | @uri')
  api_request GET "$LOAD_BALANCERS_PATH/$encoded/nodes" || fail "$TRANSPORT_ERROR"
  validate_response 'type == "object" and (.load_balancer_nodes | type == "array" and
    all(.[]; type == "string" and length > 0) and (length == (unique | length)))' "$WORK_DIR/node-list.json"
}

# GET node detail: encoded instance/node IDs, session auth, System.Read, no body/query; 200 node_info.
get_node_info() {
  local encoded node
  encoded=$(jq -rn --arg id "$1" '$id | @uri')
  node=$(jq -rn --arg id "$2" '$id | @uri')
  api_request GET "$LOAD_BALANCERS_PATH/$encoded/nodes/$node" || fail "$TRANSPORT_ERROR"
  validate_response 'type == "object" and (.node_info | type == "object" and
    (.id | type == "string") and (.nics | type == "array") and
    (.version | type == "object") and (.node_runtime_info | type == "object"))' "$WORK_DIR/node.json"
  jq -e --arg id "$2" '.node_info.id == $id' "$WORK_DIR/node.json" >/dev/null || fail 'Node ID mismatch.'
}

# Select the configured controller, or refresh from a single unambiguous vCenter controller address.
# Multiple controllers require a configured match; never select a different Supervisor arbitrarily.
resolve_supervisor_endpoint() {
  local configured count
  configured="${SUPERVISOR_API_ENDPOINT#https://}"
  configured="${configured%/}"
  jq -s '[.[].configuration.load_balancer_controllers[]? |
    select(.port == 443) | .address] | unique' "$WORK_DIR/records" > "$WORK_DIR/controllers.json"
  if jq -e --arg endpoint "$configured" 'index($endpoint) != null' "$WORK_DIR/controllers.json" >/dev/null; then
    SELECTED_SUPERVISOR="$configured"
  else
    count=$(jq 'length' "$WORK_DIR/controllers.json")
    [[ "$count" == 1 ]] || fail 'Cannot match SUPERVISOR_API_ENDPOINT to a unique FLB controller.'
    SELECTED_SUPERVISOR=$(jq -r '.[0]' "$WORK_DIR/controllers.json")
  fi
  [[ "$SELECTED_SUPERVISOR" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]] || fail 'Invalid Supervisor hostname/IP.'
  SUPERVISOR_URL="https://$SELECTED_SUPERVISOR"
}

# Supervisor transport: Basic SSO login or private bearer header; no redirects, retries or request body.
# Expect HTTP 200. Reuse TLS and bounded timeout settings; never modify kubeconfig.
supervisor_request() {
  local method="$1" path="$2"
  CURRENT_OPERATION="$method $SUPERVISOR_URL$path"
  if [[ "$method" == POST ]]; then
    HTTP_STATUS=$(curl -q "${CURL_ARGS[@]}" --user "$VC_USER:$VC_PASS" \
      --request POST --output "$WORK_DIR/response.json" --write-out '%{http_code}' \
      "$SUPERVISOR_URL$path" 2> "$WORK_DIR/curl-error") || {
      transport_error "$?" "$method" "$SUPERVISOR_URL$path"
      fail "$TRANSPORT_ERROR"
    }
  else
    HTTP_STATUS=$(curl -q "${CURL_ARGS[@]}" --header "@$WORK_DIR/supervisor-header" \
      --request GET --output "$WORK_DIR/response.json" --write-out '%{http_code}' \
      "$SUPERVISOR_URL$path" 2> "$WORK_DIR/curl-error") || {
      transport_error "$?" "$method" "$SUPERVISOR_URL$path"
      fail "$TRANSPORT_ERROR"
    }
  fi
  [[ "$HTTP_STATUS" == 200 ]] || fail "Supervisor $method $path returned HTTP $HTTP_STATUS."
}

# POST /wcp/login: Basic vCenter SSO credentials, no body/query; 200 with nonempty session_id.
# Bearer credentials remain private and are removed on exit; no documented logout operation is assumed.
login_supervisor() {
  supervisor_request POST "$SUPERVISOR_LOGIN_PATH"
  jq -e '.session_id | type == "string" and length > 0 and test("^[A-Za-z0-9._=-]+$")' \
    "$WORK_DIR/response.json" >/dev/null 2>&1 || fail 'Malformed Supervisor login response.'
  jq -r '"Authorization: Bearer " + .session_id' "$WORK_DIR/response.json" > "$WORK_DIR/supervisor-header"
}

# Collect a Kubernetes list with limit=500 and URI-encoded continuation tokens, including empty pages.
# Require metadata/name/namespace and the resource-specific structure; reject repeated cursors.
get_supervisor_list() {
  local path="$1" destination="$2" predicate="$3" cursor='' encoded
  : > "$WORK_DIR/kube-records"
  printf '[]\n' > "$WORK_DIR/cursors.json"
  while :; do
    encoded=$(jq -rn --arg cursor "$cursor" '$cursor | @uri')
    supervisor_request GET "$path?limit=500${cursor:+&continue=$encoded}"
    validate_response "type == \"object\" and (.items | type == \"array\") and
      (.metadata.continue == null or (.metadata.continue | type == \"string\")) and
      all(.items[]; (.metadata.name | type == \"string\") and
        (.metadata.namespace | type == \"string\") and ($predicate))" "$WORK_DIR/kube-page.json"
    jq -c '.items[] | del(.metadata.managedFields,.metadata.annotations)' \
      "$WORK_DIR/kube-page.json" >> "$WORK_DIR/kube-records"
    cursor=$(jq -r '.metadata.continue // ""' "$WORK_DIR/kube-page.json")
    [[ -n "$cursor" ]] || break
    if jq -e --arg cursor "$cursor" 'index($cursor) != null' "$WORK_DIR/cursors.json" >/dev/null; then
      fail 'Repeated Supervisor pagination cursor.'
    fi
    jq --arg cursor "$cursor" '. + [$cursor]' "$WORK_DIR/cursors.json" > "$WORK_DIR/cursors-next.json"
    mv "$WORK_DIR/cursors-next.json" "$WORK_DIR/cursors.json"
  done
  jq -s '.' "$WORK_DIR/kube-records" > "$destination"
}

# GET /api/v1/services: bearer authentication, cluster-wide list services permission, no body.
# HTTP 200 ServiceList; pagination delegated to the list helper. Retain type LoadBalancer only.
# Non-LoadBalancer Services (for example ExternalName) may omit ports; do not reject their list.
get_virtual_services() {
  get_supervisor_list "$SERVICES_PATH" "$WORK_DIR/services-all.json" \
    '(.spec | type == "object") and
     (if .spec.type == "LoadBalancer" then (.spec.ports | type == "array")
      else (.spec.ports == null or (.spec.ports | type == "array")) end)'
  jq '[.[] | select(.spec.type == "LoadBalancer")]' "$WORK_DIR/services-all.json" > "$WORK_DIR/services.json"
}

# GET /apis/discovery.k8s.io/v1/endpointslices: bearer auth, cluster-wide list endpointslices permission.
# HTTP 200 EndpointSliceList, no body; pagination delegated to the list helper.
# Null or omitted endpoint/port lists normalize to empty arrays; other non-array types fail.
get_service_endpoints() {
  get_supervisor_list "$ENDPOINTSLICES_PATH" "$WORK_DIR/slices.json" \
    '(.addressType | type == "string") and
     (.endpoints == null or (.endpoints | type == "array")) and
     (.ports == null or (.ports | type == "array"))'
  jq 'map(.endpoints = (.endpoints // []) | .ports = (.ports // []))'     "$WORK_DIR/slices.json" > "$WORK_DIR/normalized-slices.json"
  mv "$WORK_DIR/normalized-slices.json" "$WORK_DIR/slices.json"
}

# Join services and EndpointSlices by namespace and service name.
collect_virtual_service_configuration() {
  if [[ ! -s "$WORK_DIR/records" ]]; then
    jq '.result="COMPLETE" | .virtual_service_collection="NOT_APPLICABLE"' \
      "$JSON_FILE.partial" > "$WORK_DIR/complete.json"
  else
    resolve_supervisor_endpoint
    login_supervisor
    get_virtual_services
    get_service_endpoints
    jq --slurpfile slices "$WORK_DIR/slices.json" '
      [.[] | . as $service |
        {namespace:.metadata.namespace,name:.metadata.name,spec:.spec,status:.status,
         endpoint_slices:[$slices[0][] | select(.metadata.namespace==$service.metadata.namespace and
           .metadata.labels["kubernetes.io/service-name"]==$service.metadata.name) |
           {name:.metadata.name,address_type:.addressType,ports:.ports,endpoints:.endpoints}]}]
      ' "$WORK_DIR/services.json" > "$WORK_DIR/virtual-services.json"
    jq --arg endpoint "$SUPERVISOR_URL" --slurpfile services "$WORK_DIR/virtual-services.json" '
      .result="COMPLETE" | .virtual_service_collection="COMPLETE" |
      .supervisor_api_endpoint=$endpoint | .virtual_services=($services[0]|sort_by(.namespace,.name))
      ' "$JSON_FILE.partial" > "$WORK_DIR/complete.json"
  fi
  mv "$WORK_DIR/complete.json" "$JSON_FILE.partial"
}

# Close VI JSON resources in the report pipeline, including after collection errors.
close_vim() {
  local status=$?
  if [[ -n "$VIM_VIEW" ]]; then
    vim_request POST "/ContainerView/$VIM_VIEW/DestroyView" >/dev/null || true
  fi
  if [[ -n "$VIM_SESSION" ]]; then
    vim_request POST "/SessionManager/$VIM_MANAGER/Logout" >/dev/null || true
  fi
  return "$status"
}

# Prepare the connection and private API response files.
initialize_runtime() {
  BASE_URL="https://${VCENTER#https://}"
  BASE_URL="${BASE_URL%/}"
  CURL_ARGS=(--silent --show-error --globoff --connect-timeout "$API_CONNECT_TIMEOUT_SECONDS"
    --max-time "$API_MAX_TIME_SECONDS" --header 'Accept: application/json')
  if [[ "$API_INSECURE_TLS" == true ]]; then CURL_ARGS+=(--insecure); fi
  # Keep API responses private and remove them after reporting.
  WORK_DIR=$(mktemp -d)
  JSON_FILE="$WORK_DIR/inventory.json"
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  STARTED_GMT=$(date -u '+%Y-%m-%d %H:%M:%S GMT')
}

# Collect independently read node details; retain embedded node maps as source evidence in JSON.
collect_inventory() {
  local id node
  get_load_balancer_inventory
  jq -c '.load_balancers[]' "$WORK_DIR/list.json" > "$WORK_DIR/ids"
  : > "$WORK_DIR/records"
  while IFS= read -r id; do
    id=$(jq -r '.' <<< "$id")
    get_load_balancer_info "$id"
    get_node_inventory "$id"
    jq -c '.load_balancer_nodes[]' "$WORK_DIR/node-list.json" > "$WORK_DIR/node-ids"
    : > "$WORK_DIR/nodes"
    while IFS= read -r node; do
      node=$(jq -r '.' <<< "$node")
      get_node_info "$id" "$node"
      jq -c '.node_info' "$WORK_DIR/node.json" >> "$WORK_DIR/nodes"
    done < "$WORK_DIR/node-ids"
    jq -s '.' "$WORK_DIR/nodes" > "$WORK_DIR/nodes.json"
    jq -c --slurpfile nodes "$WORK_DIR/nodes.json" '{configuration:., nodes:$nodes[0]}' \
      "$WORK_DIR/info.json" >> "$WORK_DIR/records"
  done < "$WORK_DIR/ids"
  ENDED_GMT=$(date -u '+%Y-%m-%d %H:%M:%S GMT')
  jq -s --arg started "$STARTED_GMT" --arg ended "$ENDED_GMT" --arg vcenter "$BASE_URL" \
    --argjson insecure "$API_INSECURE_TLS" \
    '{started_gmt:$started,ended_gmt:$ended,vcenter:$vcenter,tls_verification:($insecure|not),
      result:"PARTIAL",virtual_service_collection:"PENDING",virtual_services:[],
      load_balancers:.}' "$WORK_DIR/records" > "$JSON_FILE.partial"
}

# Print a heading using the same 91-character box as script 03.
section() {
  local border='+-----------------------------------------------------------------------------------------+' line
  printf '\n%s\n' "$border"
  while IFS= read -r line; do printf '| %-87s |\n' "$line"; done < <(printf '%s\n' "$1" | fold -s -w 87)
  printf '%s\n' "$border"
}

# Render selected configuration as aligned readable fields; preserve false/zero and long values.
# Nested fields use readable paths; arrays of objects receive numbered entries. Certificates are summarized.
render_report() {
  jq -r --slurpfile vds "$WORK_DIR/vds.json" --slurpfile pgs "$WORK_DIR/portgroups.json" '
    def value:
      if . == null or . == "" then "Unavailable"
      elif . == {} then "None returned"
      elif type == "array" then if length == 0 then "None returned" else map(tostring)|join(", ") end
      else tostring end;
    def version:
      if type == "object" and has("major") and has("minor") and has("patch") and has("revision")
      then [.major,.minor,.patch,.revision] | map(tostring) | join(".") else null end;
    def leaves($label):
      if type == "object" and length > 0 then
        to_entries[] | .key as $key | .value | leaves($label + (if $label == "" then "" else " / " end) + ($key|gsub("_";" ")))
      elif type == "array" and any(.[]; type == "object" or type == "array") then
        to_entries[] | .key as $key | .value | leaves($label + " " + (($key+1)|tostring))
      else [$label,value] end;
    def fields:
      [leaves("")] as $rows |
      ([$rows[][0]|length] | max // 0) as $width |
      $rows[] | "  " + .[0] + (" " * ($width-(.[0]|length))) + " : " + (.[1]|gsub("[\r\n\t]";" "));
    def section($name): "\u001e" + $name;
    def network_names:
      walk(if type=="string" then . as $id |
        ([$pgs[0][] | select(.id==$id) | .config.name + " (" + $id + ")"][0] // $id)
      else . end);
    section("FOUNDATION LOAD BALANCER CONFIGURATION REPORT"),
    ({Script:"04-document-foundation-load-balancer-configuration.sh",Generated:.started_gmt,vCenter:.vcenter,Mode:"Read-only", "TLS verification":(if .tls_verification then "Enabled" else "Disabled" end),
      Started:.started_gmt,Ended:.ended_gmt,"Load balancers":(.load_balancers|length)} | fields),
    (if (.load_balancers|length) == 0 then "No Foundation Load Balancers returned for this account." else empty end),
    (.load_balancers[] |
      section("FOUNDATION LOAD BALANCER - " + .configuration.name),
      (.configuration | {ID:.id,Name:.name,Owner:.owner,"Owner ID":.owner_id,Replicas:.replica,
        Sizing:.size,Version:(.version|version),"Available versions":((.available_versions // [])|map(version)),Controllers:.load_balancer_controllers,
        "Controller CA configured":(.trusted_ca != null),"System CA chains":((.system_trusted_cas // [])|length)} | fields),
      section("PLACEMENT AND NETWORKS - " + .configuration.name),
      (.configuration | {Placement:.placement_spec,Network:.network_config_spec} | network_names | fields),
      section("RUNTIME AND LOGGING - " + .configuration.name),
      (.configuration | {Runtime:.runtime,Logging:.log_config_spec} | fields),
      (if (.nodes|length) == 0 then "  Nodes: none returned" else empty end),
      (.nodes[] | section("Node: " + .id),
        ({ID:.id,Version:(.version|version),Interfaces:.nics,Runtime:.node_runtime_info} | network_names | fields))),
    section("Virtual services — Supervisor declared configuration"),
    ({"Supervisor API":.supervisor_api_endpoint,"Collection status":.virtual_service_collection}|fields),
    (if .virtual_service_collection == "COMPLETE" then
      ({"Virtual services":(.virtual_services|length)}|fields),
      (if (.virtual_services|length)==0 then "No LoadBalancer Services returned." else empty end)
     elif .virtual_service_collection == "NOT_APPLICABLE" then "No FLB instances returned; Supervisor collection not applicable."
     else "Virtual-service inventory unavailable; no zero-service count is inferred." end),
    (.virtual_services[]? | section(.namespace + "/" + .name),
      ({Namespace:.namespace,Service:.name,"Assigned VIPs":.status.loadBalancer.ingress,
        "Requested VIP":.spec.loadBalancerIP,"Service ports":.spec.ports,
        "Cluster IPs":.spec.clusterIPs,"External IPs":.spec.externalIPs,
        "Load balancer class":.spec.loadBalancerClass,
        "External traffic policy":.spec.externalTrafficPolicy,"Internal traffic policy":.spec.internalTrafficPolicy,
        "Session affinity":.spec.sessionAffinity,"Affinity configuration":.spec.sessionAffinityConfig,
        "Source ranges":.spec.loadBalancerSourceRanges,"Health check node port":.spec.healthCheckNodePort,
        "Allocate node ports":.spec.allocateLoadBalancerNodePorts,"IP families":.spec.ipFamilies,
        "IP family policy":.spec.ipFamilyPolicy,Selector:.spec.selector,Conditions:.status.conditions,
        "Backend slices":(.endpoint_slices|length)} | fields),
      (.endpoint_slices[]? |
        section("BACKEND SLICE - " + .name),
        ({"Address type":.address_type,Ports:.ports}|fields),
        (if (.endpoints|length)==0 then "No backend endpoints returned." else empty end),
        (.endpoints[]? | {Addresses:.addresses,Ready:.conditions.ready,Serving:.conditions.serving,
          Terminating:.conditions.terminating,Node:.nodeName,Zone:.zone,Target:.targetRef,
          Hostname:.hostname,Hints:.hints} | fields), "")),
    section("VDS CONFIGURATION"),
    (if ($vds[0]|length)==0 then "No distributed switches returned." else empty end),
    ($vds[0][] | . as $switch |
      section("DISTRIBUTED SWITCH - " + .config.name),
      ({Name:.config.name,ID:.id,UUID:.config.uuid,Version:.config.productInfo.version,
        MTU:.config.maxMtu,"Uplink ports":.config.uplinkPortPolicy.uplinkPortName,
        "Network I/O control":.config.networkResourceManagementEnabled,
        "Discovery protocol":.config.linkDiscoveryProtocolConfig,
        "Host members":[.config.host[]?.config.host.value]} | fields),
      ($pgs[0][] | select(.config.distributedVirtualSwitch.value==$switch.id) |
        section("PORT GROUP - " + .config.name),
        ({Name:.config.name,ID:.id,Switch:$switch.config.name,
          Binding:.config.type,Ports:.config.numPorts,"Auto expand":.config.autoExpand,
          VLAN:.config.defaultPortConfig.vlan,
          "Security policy":.config.defaultPortConfig.securityPolicy,
          "Teaming policy":.config.defaultPortConfig.uplinkTeamingPolicy,
          "Blocked policy":.config.defaultPortConfig.blocked} | fields))),
    section("REPORT STATUS"), "Completed."
  ' "$JSON_FILE.partial" |
  while IFS= read -r line; do
    if [[ "$line" == $'\036'* ]]; then section "${line#$'\036'}"; else printf '%s\n' "$line"; fi
  done
}

# Send a VI JSON request using its own session.
vim_request() {
  local method="$1" path="$2" payload="${3:-}" args=(-H 'Content-Type: application/json')
  [[ -z "$VIM_SESSION" ]] || args+=(-H "vmware-api-session-id: $VIM_SESSION")
  [[ -z "$payload" ]] || args+=(--data "$payload")
  curl -f "${CURL_ARGS[@]}" -X "$method" "${args[@]}" \
    "$BASE_URL/sdk/vim25/$API_RELEASE$path"
}

# Discover switches and port groups through their actual inventory references.
collect_vds() {
  local service login headers view_manager root payload ref id type pg pgid
  service=$(vim_request GET /ServiceInstance/ServiceInstance/content)
  VIM_MANAGER=$(jq -er '.sessionManager | select(.type=="SessionManager") | .value' <<< "$service")
  view_manager=$(jq -er '.viewManager | select(.type=="ViewManager") | .value' <<< "$service")
  root=$(jq -ec '.rootFolder | select(.type=="Folder")' <<< "$service")
  # Authenticate without saving the password to disk or the report.
  login=$(jq -n --arg user "$VC_USER" --arg password "$VC_PASS" '{userName:$user,password:$password}')
  headers=$(curl -f "${CURL_ARGS[@]}" -X POST -H 'Content-Type: application/json' \
    --data-binary @- -D - -o /dev/null \
    "$BASE_URL/sdk/vim25/$API_RELEASE/SessionManager/$VIM_MANAGER/Login" <<< "$login")
  VIM_SESSION=$(awk 'tolower($1)=="vmware-api-session-id:" {gsub("\r","",$2); print $2}' <<< "$headers")
  VIM_SESSION=$(jq -ern --arg token "$VIM_SESSION" '$token | select(length>0 and (contains("\n")|not))')
  unset login headers
  # Include every visible distributed switch, even if it has no port groups.
  payload=$(jq -n --argjson root "$root" '{container:$root,type:["DistributedVirtualSwitch"],recursive:true}')
  VIM_VIEW=$(vim_request POST "/ViewManager/$view_manager/CreateContainerView" "$payload" |
    jq -er 'select(.type=="ContainerView") | .value')
  vim_request GET "/ContainerView/$VIM_VIEW/view" > "$WORK_DIR/switches.json"
  jq -e 'type=="array" and all(.[]; (.value|type=="string" and length>0))' "$WORK_DIR/switches.json" >/dev/null
  : > "$WORK_DIR/vds.jsonl"
  : > "$WORK_DIR/portgroups.jsonl"
  while IFS= read -r ref; do
    id=$(jq -er '.value' <<< "$ref")
    type=$(jq -er '.type | select(.=="DistributedVirtualSwitch" or .=="VmwareDistributedVirtualSwitch")' <<< "$ref")
    vim_request GET "/$type/$id/config" > "$WORK_DIR/switch.json"
    jq -e '.name|type=="string" and length>0' "$WORK_DIR/switch.json" >/dev/null
    jq -c --arg id "$id" '{id:$id,config:.}' "$WORK_DIR/switch.json" >> "$WORK_DIR/vds.jsonl"
    vim_request GET "/$type/$id/portgroup" > "$WORK_DIR/switch-portgroups.json"
    jq -e '.==null or type=="array"' "$WORK_DIR/switch-portgroups.json" >/dev/null
    while IFS= read -r pg; do
      pgid=$(jq -er 'select(.type=="DistributedVirtualPortgroup") | .value' <<< "$pg")
      vim_request GET "/DistributedVirtualPortgroup/$pgid/config" > "$WORK_DIR/pg.json"
      # Verify the returned switch relationship before joining names.
      jq -e --arg id "$id" '.distributedVirtualSwitch.value==$id' "$WORK_DIR/pg.json" >/dev/null
      jq -c --arg id "$pgid" '{id:$id,config:.}' "$WORK_DIR/pg.json" >> "$WORK_DIR/portgroups.jsonl"
    done < <(jq -c '.[]?' "$WORK_DIR/switch-portgroups.json")
  done < <(jq -c '.[]?' "$WORK_DIR/switches.json")
  jq -s '.' "$WORK_DIR/vds.jsonl" > "$WORK_DIR/vds.json"
  jq -s '.' "$WORK_DIR/portgroups.jsonl" > "$WORK_DIR/portgroups.json"
  # Release the temporary view and VI JSON session.
  vim_request POST "/ContainerView/$VIM_VIEW/DestroyView" >/dev/null
  VIM_VIEW=''
  vim_request POST "/SessionManager/$VIM_MANAGER/Logout" >/dev/null
  VIM_SESSION=''
}

# Collect and render while the foreground tee captures errors.
generate_report() {
  # Keep session cleanup in the process that creates the VI JSON session.
  trap close_vim EXIT
  printf 'FOUNDATION LOAD BALANCER AND VDS CONFIGURATION REPORT\n\n'
  printf '%-15s : %s\n' 'Started' "$STARTED_GMT" 'vCenter' "$VCENTER"
  collect_inventory
  collect_vds
  collect_virtual_service_configuration
  render_report
}

# Handle arguments, collect and publish the dated text report.
# Keep failed runs as .partial, matching script 03.
main() {
  case "$#:$*" in
    0:) ;;
    1:-h|1:--help) printf 'Usage: %s [--help]\n' "${0##*/}"; return ;;
    *) printf 'ERROR: Unexpected arguments. Use --help.\n' >&2; return 1 ;;
  esac
  initialize_runtime
  create_session
  # Capture collection errors and report text in the dated output folder.
  mkdir -p "$OUTPUT_DIR"
  generate_report 2>&1 | tee "$PARTIAL_FILE"
  mv "$PARTIAL_FILE" "$REPORT_FILE"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
