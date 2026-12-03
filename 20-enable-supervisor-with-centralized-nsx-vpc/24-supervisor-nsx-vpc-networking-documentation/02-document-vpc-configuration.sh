#!/usr/bin/env bash
#-------------+-----------------------------------------------------------------------+
# Script Name | 02-document-vpc-configuration.sh                                      |
# Updated     | 2026-12-03                                                            |
# Version     | 2.17                                                                   |
# VCF Version | 9.1.1.0-545627-2026-09                                                |
# Description | Document VPCs, gateway connections, subnets, NAT, and load balancers. |
#-------------+-----------------------------------------------------------------------+

#-------------+-----------------------------------------------------------------------+
# Requirement | Details                                                               |
#-------------+-----------------------------------------------------------------------+
# Runtime     | Bash 3.2+ on macOS or Unix.                                           |
# Tools       | curl, jq 1.6+, column, tee, fold, tr, sort, and Unix utilities.       |
# Access      | NSX inventory read access.                                            |
# Output      | Write access to output-YYYY-MM-DD beside this script.                 |
#-------------+-----------------------------------------------------------------------+

# Stop on command and pipeline failures.
set -euo pipefail

# Restrict generated files to the current user.
umask 077

# Connection settings for this environment.
NSX_MANAGER=mgmt-nsx.platformlab.vcf
VCENTER=mgmt-vcsa.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'

API_INSECURE_TLS=true
API_CONNECT_TIMEOUT_SECONDS=15
API_MAX_TIME_SECONDS=120

# Resolve paths relative to this script.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Output paths use the local date and time captured at script startup.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)
REPORT_GENERATED_AT=$(date -u '+%Y-%m-%d %H:%M:%S GMT')
OUTPUT_DIR="$SCRIPT_DIR/output-${RUN_TIMESTAMP:0:10}"
OUTPUT_FILE="$OUTPUT_DIR/02-vpc-configuration-report-$RUN_TIMESTAMP.txt"
PARTIAL_FILE="${OUTPUT_FILE}.partial"

# Limit the initial NSX access check to 15 seconds.
NSX_PREFLIGHT_TIMEOUT_SECONDS="15"

# Runtime state.
NSX_BASE_URL=""
WORK_DIR=""
LIMITATIONS_FILE=""
ROUTE_TABLE_OPTIONAL=false
VPC_INDEX=0
SUBSECTION_NUMBER=0
VPC_COUNT=0
SUBNET_COUNT=0
SERVICE_SUBNET_COUNT=0
PRIVATE_GATEWAY_SUBNET_COUNT=0
VPC_CONFIG='{}'
VPC_BASE=""
VPC_SUBNETS='{}'
CONNECTED_GATEWAYS='[]'
VPC_STATE='{}'
VPC_STATUS='{}'
TGW_CACHE='{}'
EXTERNAL_CONNECTIONS='{"results":[]}'
CONNECTIVITY_PROFILES='{"results":[]}'
SERVICE_PROFILES='{"results":[]}'
TRANSIT_GATEWAYS='{"results":[]}'

# API access: validate responses and follow every continuation cursor.

# Check that a required command is available.
require_bin() {
  command -v "$1" >/dev/null 2>&1 || { echo "ERROR: '$1' is required." >&2; exit 1; }
}

# Normalize and check the configured NSX Manager address.
normalize_nsx_url() {
  local authority="${NSX_MANAGER#https://}"
  # Process all returned records or continuation pages.
  while [[ "$authority" == */ ]]; do authority="${authority%/}"; done
  # Handle the supported argument or address forms.
  case "$authority" in
    ''|*/*|*\?*|*\#*|*@*|*[[:space:]]*)
      echo "ERROR: NSX_MANAGER must be a hostname or HTTPS URL without a path, query, or credentials." >&2
      return 1
      ;;
  esac
  NSX_BASE_URL="https://${authority}"
}

# Read one NSX object and check its HTTP and JSON response.
nsx_get() {
  local body response http_code
  local tls_args=()
  [[ "${API_INSECURE_TLS}" == true ]] && tls_args=(--insecure)
  # Handle unsuccessful HTTP responses explicitly.
  if ! response=$(curl --silent --show-error --write-out $'\n%{http_code}' "${tls_args[@]}" \
    --connect-timeout "${API_CONNECT_TIMEOUT_SECONDS}" --max-time "${API_MAX_TIME_SECONDS}" \
    --user "${NSX_USER}:${NSX_PASS}" -H 'Accept: application/json' \
    "${NSX_BASE_URL}${1}"); then
    echo "ERROR: GET ${1} failed; report is incomplete." >&2
    return 1
  fi
  http_code="${response##*$'\n'}"
  body="${response%$'\n'*}"
  # Handle unsuccessful HTTP responses explicitly.
  if [[ "$http_code" != 2?? ]]; then
    # Handle unsuccessful HTTP responses explicitly.
    if [[ "${ROUTE_TABLE_OPTIONAL:-false}" == true && ( "$http_code" == 400 || "$http_code" == 404 || "$http_code" == 405 || "$http_code" == 501 ) ]]; then
      printf '%s\n' "$1: HTTP $http_code" >> "$LIMITATIONS_FILE"
      jq -n --arg code "$http_code" --arg message "$(jq -r '.error_message // "API does not supply this table for the request"' <<< "$body" 2>/dev/null || printf 'Non-JSON API response')" \
        '{results:[],report_unavailable:("Unavailable (HTTP " + $code + "): " + $message)}'
      return
    fi
    echo "ERROR: GET ${1} returned HTTP ${http_code}; report is incomplete." >&2
    return 1
  fi
  if [[ "${ROUTE_TABLE_OPTIONAL:-false}" == true ]]; then
    if [[ -z "${body//[[:space:]]/}" ]]; then
      printf '%s\n' "$1: empty response" >> "$LIMITATIONS_FILE"
      printf '{"results":[],"report_unavailable":"Unavailable: API returned an empty response"}\n'
      return
    fi
    # Handle unsuccessful HTTP responses explicitly.
    if jq -e 'type == "object" and has("error_code")' <<< "$body" >/dev/null 2>&1; then
      printf '%s\n' "$1: API error response" >> "$LIMITATIONS_FILE"
      jq '{results:[],report_unavailable:("Unavailable (API " + (.error_code | tostring) + "): " + (.error_message // "No diagnostic supplied"))}' <<< "$body"
      return
    fi
  fi
  # Handle unsuccessful HTTP responses explicitly.
  if ! printf '%s' "$body" | jq -e 'type == "object" and (has("error_code") | not)' >/dev/null; then
    echo "ERROR: GET ${1} returned an invalid API response." >&2
    return 1
  fi
  # Remove credentials before passing responses to collection or rendering.
  jq 'walk(if type == "object" then with_entries(
    if (.key | test("password|secret|private_key|passphrase|token|credential"; "i")) and (.value | type != "boolean")
    then .value = "[redacted]" else . end) else . end)' <<< "$body"
}

# Encode an object identifier for an API URL.
uri_encode() {
  jq -rn --arg value "$1" '$value | @uri'
}

# Follow pagination to read a complete NSX collection.
nsx_list() {
  local path="$1" separator='?' page cursor='' encoded seen='|' merged='{"results":[]}'
  [[ "$path" == *\?* ]] && separator='&'
  # Process all returned records or continuation pages.
  while :; do
    encoded=$(uri_encode "$cursor")
    # Read page for this network scope.
    page=$(nsx_get "${path}${separator}page_size=200${cursor:+&cursor=${encoded}}") || return 1
    # Check the returned JSON before using its data.
    if jq -e '.report_unavailable != null' <<< "$page" >/dev/null; then
      printf '%s\n' "$page"
      return
    fi
    # Check the returned JSON before using its data.
    if ! printf '%s' "$page" | jq -e '.results | type == "array"' >/dev/null; then
      echo "ERROR: GET ${path} did not return a results array." >&2
      return 1
    fi
    merged=$(printf '%s\n%s' "$merged" "$page" | jq -cs '{results: (.[0].results + .[1].results)}')
    cursor=$(printf '%s' "$page" | jq -r '.cursor // empty')
    [[ -n "$cursor" ]] || break
    encoded=$(uri_encode "$cursor")
    # Reject a pagination cursor that has already been processed.
    if [[ "$seen" == *"|${encoded}|"* ]]; then
      echo "ERROR: Repeated pagination cursor for ${path}." >&2
      return 1
    fi
    seen="${seen}${encoded}|"
  done
  printf '%s\n' "$merged"
}

# Print the current object heading with a consistent border.
print_section() {
  local border='+-----------------------------------------------------------------------------------------+' title line
  if [[ "$VPC_INDEX" -gt 0 ]]; then
    SUBSECTION_NUMBER=$((SUBSECTION_NUMBER + 1))
    title="$VPC_INDEX.$SUBSECTION_NUMBER $1"
  else
    title="$1"
  fi
  title=$(printf '%s' "$title" | tr '[:lower:]' '[:upper:]')
  if [[ "$VPC_INDEX" -gt 0 ]]; then title="$title - $VPC_NAME"; fi
  printf '\n%s\n' "$border"
  # Process all returned records or continuation pages.
  while IFS= read -r line; do printf '| %-87s |\n' "$line"; done < <(printf '%s\n' "$title" | fold -s -w 87)
  printf '%s\n' "$border"
}

# Print one aligned setting and its value.
print_value() {
  local label="$1" value="${2:-Not returned}" line first=true
  while IFS= read -r line; do
    if [[ "$first" == true ]]; then
      printf '%-28s : %s\n' "$label" "$line"
      first=false
    else
      printf '%31s%s\n' '' "$line"
    fi
  done < <(printf '%s\n' "$value" | fold -s -w 60)
}
# Print a subsection for the current object.
subheading() {
  print_section "$1"
}

# Explain which configuration was not returned.
missing_advice() {
  local data="$1" advice="$2"
  # Check the returned JSON before using its data.
  if [[ $(jq '.results | length' <<< "$data") == 0 ]]; then
    printf 'Not configured: no matching objects were returned.\nAdvice: %s\n' "$advice"
  fi
}

# Print populated fields while retaining false and zero values.
print_fields() {
  local key value
  # Process all returned records or continuation pages.
  while IFS=$'\t' read -r key value; do
    [[ -n "$value" ]] || continue
    print_value "$key" "$value"
  done
}

# Print realization messages returned by the API.
print_issues() {
  jq -r 'paths(scalars) as $p |
    select(($p[-1] | tostring) | test("^(failure_code|failure_message|error_code|error_message|message)$")) |
    getpath($p) | select(. != null and . != "" and . != 0) | "Issue: " + tostring' <<< "$1"
}

# Collect rules beneath each discovered policy.
collect_rules() {
  local base="$1" child="$2" sections rows section id rules merged='{"results":[]}'
  # Read sections for this network scope.
  sections=$(nsx_list "$base")
  rows=$(jq -c '.results[]' <<< "$sections")
  # Process all returned records or continuation pages.
  while IFS= read -r section; do
    [[ -n "$section" ]] || continue
    id=$(jq -er '.id' <<< "$section")
    # Read rules for this network scope.
    rules=$(nsx_list "$base/$(uri_encode "$id")/$child")
    rules=$(jq --arg name "$(jq -r '.display_name // .id' <<< "$section")" \
      '.results |= map(. + {report_policy:$name})' <<< "$rules")
    merged=$(printf '%s\n%s' "$merged" "$rules" | jq -cs '{results:(.[0].results + .[1].results)}')
  done <<< "$rows"
  printf '%s\n' "$merged"
}

# VPC connectivity and transit gateway routing. Shared gateways are cached.

# Report VPC attachments and gateway settings.
report_gateways() {
  local attachments rows attachment profile_path profile tgw_path tgw seen_gateways='[]'
  subheading 'VPC gateway'
  print_value 'VPC gateway' "$VPC_NAME"
  print_value 'Gateway scope' 'Logical gateway belonging to this VPC'
  print_value 'Network stack' "$(jq -r '.network_stack // "Not returned"' <<< "$VPC_STATE")"
  print_value 'VPC realization' "$(jq -r '.status // "UNKNOWN"' <<< "$VPC_STATUS")"
  # Read attachments for this network scope.
  attachments=$(nsx_list "$VPC_BASE/attachments")
  rows=$(jq -c '.results[]' <<< "$attachments")
  missing_advice "$attachments" 'Check VPC connectivity-profile attachment if upstream connectivity is expected.'
  # Process all returned records or continuation pages.
  while IFS= read -r attachment; do
    [[ -n "$attachment" ]] || continue
    profile_path=$(jq -r '.vpc_connectivity_profile // empty' <<< "$attachment")
    profile=$(jq --arg path "$profile_path" '[.results[] | select(.path == $path)][0] // {}' <<< "$CONNECTIVITY_PROFILES")
    print_value 'Attachment' "$(jq -r '.display_name // .id' <<< "$attachment")"
    if [[ "$profile" == '{}' ]]; then
      print_value 'Connectivity profile' "Unresolved reference: ${profile_path:-not returned}"
      continue
    fi
    print_value 'Connectivity profile' "$(jq -r '.display_name // .id' <<< "$profile")"
    tgw_path=$(jq -r '.transit_gateway_path // empty' <<< "$profile")
    tgw=$(jq --arg path "$tgw_path" '[.results[] | select(.path == $path)][0] // {}' <<< "$TRANSIT_GATEWAYS")
    print_value 'Transit gateway' "$(jq -r --arg path "$tgw_path" '.display_name // .id // ("Unresolved reference: " + $path)' <<< "$tgw")"
    # Collect each referenced transit gateway only once.
    if [[ "$tgw" != '{}' ]] && ! jq -e --arg path "$tgw_path" 'index($path) != null' <<< "$seen_gateways" >/dev/null; then
      seen_gateways=$(jq --arg path "$tgw_path" '. + [$path]' <<< "$seen_gateways")
      CONNECTED_GATEWAYS=$(jq --argjson gateway "$tgw" '. + [$gateway]' <<< "$CONNECTED_GATEWAYS")
    fi
    jq -r '
      ["Profile service gateway", (if .service_gateway.enable == null then "Enabled (API default)" elif .service_gateway.enable then "Enabled" else "Disabled" end)],
      ["Profile default SNAT", (if .service_gateway.nat_config.enable_default_snat == null then "Not returned" else .service_gateway.nat_config.enable_default_snat end)],
      ["Service appliance clusters", ([.service_gateway.edge_cluster_paths[]? | split("/") | last] | join(", "))],
      ["Profile ingress QoS", (.service_gateway.qos_config.ingress_qos_profile_path // "" | split("/") | last)],
      ["Profile egress QoS", (.service_gateway.qos_config.egress_qos_profile_path // "" | split("/") | last)]
      | @tsv' <<< "$profile" | print_fields
  done <<< "$rows"
  jq -r '
    ["VPC gateway override", (if .service_gateway.disable == null then empty elif .service_gateway.disable then "Disabled" else "Enabled" end)],
    ["VPC auto-SNAT override", .service_gateway.auto_snat],
    ["VPC ingress QoS override", (.service_gateway.qos_config.ingress_qos_profile_path // "" | split("/") | last)],
    ["VPC egress QoS override", (.service_gateway.qos_config.egress_qos_profile_path // "" | split("/") | last)]
    | select(.[1] != null) | @tsv' <<< "$VPC_CONFIG" | print_fields
  jq -r '.per_node_status[]? |
    ((.edge_path // "unknown appliance") | split("/") | last) +
    "  " + (.high_availability_status // "UNKNOWN") +
    (if .service_instance_status.service_interface_ip then "  service IP=" + .service_instance_status.service_interface_ip else "" end)' <<< "$VPC_STATE"
  # Resolve address blocks from the attached profiles.
  jq -r '[.results[] | .external_ip_blocks[]?, .private_tgw_ip_blocks[]?] | unique[]' <<< "$CONNECTIVITY_PROFILES" |
  while IFS= read -r block_path; do
    block=$(nsx_get "/policy/api/v1$block_path")
    print_value 'Address block' "$(jq -r '.display_name' <<< "$block")"
    print_value 'Visibility / CIDRs' "$(jq -r '[.visibility, ((.cidrs // [.cidr]) | join(", "))] | join(" / ")' <<< "$block")"
  done
  print_issues "$VPC_STATE"
  print_issues "$VPC_STATUS"
  # Upstream details are rendered after this VPC's networks and services.

}

# Runtime route tables may be unavailable for a topology or require a node selector.
# Report operational routes and explain unavailable tables.
report_route_table() {
  local title="$1" table="$2"
  # Retain node-level failures in the completion summary as well as this table.
  jq -r --arg title "$title" '.results[]? | select(.status != null and .status != "SUCCESS") |
    $title + ": node status " + .status + " (" + (.transport_node_path // .edge_node // "unidentified node") + ")"' \
    <<< "$table" >> "$LIMITATIONS_FILE"
  print_value "$title" "$(jq -r 'if .report_unavailable then .report_unavailable else ([.results[].route_entries[]?] | unique | length | tostring) + " unique entries" end' <<< "$table")"
  jq -r '.results[]? | select(.status != null and .status != "SUCCESS") |
    "Collection " + .status + ": " + (.transport_node_path // .edge_node // "node not identified") +
    (if .error_message then " - " + .error_message else "" end)' <<< "$table"
  jq -r '[.results[].route_entries[]?] | unique | sort_by(.network,.next_hop,.route_type) | .[] |
    (.network // "?") + " -> " +
    (if .black_hole == true then "DROP" elif (.next_hop // "") != "" then .next_hop elif (.next_hop_gateway // "") != "" then .next_hop_gateway elif (.route_type // "" | test("CONNECTED"; "i")) then "directly connected" else "next hop not supplied" end) +
    "  type=" + ((.route_type // "not returned") | sub("^ROUTE_TYPE_"; "")) +
    (if .admin_distance != null then "  distance=" + (.admin_distance | tostring) else "" end)' <<< "$table"
}

# Report the referenced transit gateway and external connectivity.
report_transit_gateway() {
  local tgw="$1" key base cache status state routes nat policies central attachments attachment_rows attachment connection_path connection
  local routing forwarding
  key=$(jq -er '.path' <<< "$tgw")
  cache=$(jq --arg key "$key" '.[$key] // empty' <<< "$TGW_CACHE")
  if [[ -z "$cache" ]]; then
    base="$project_base/transit-gateways/$(uri_encode "$(jq -er '.id' <<< "$tgw")")"
    # Read status for this network scope.
    status=$(nsx_get "$base/status")
    # Read state for this network scope.
    state=$(nsx_get "$base/state")
    # Read routes for this network scope.
    routes=$(nsx_list "$base/static-routes")
    # Read nat for this network scope.
    nat=$(collect_rules "$base/nat" 'nat-rules')
    # Read policies for this network scope.
    policies=$(nsx_list "$base/connectivity-policies")
    # Read central for this network scope.
    central=$(nsx_list "$base/centralized-configs")
    # Read attachments for this network scope.
    attachments=$(nsx_list "$base/attachments")
    # Read routing for this network scope.
    routing=$(ROUTE_TABLE_OPTIONAL=true nsx_list "$base/routing-table?component_type=DR_ROUTES")
    # Read forwarding for this network scope.
    forwarding=$(ROUTE_TABLE_OPTIONAL=true nsx_list "$base/forwarding-table?component_type=DR_ROUTES")
    cache=$(printf '%s\n' "$status" "$state" "$routes" "$nat" "$policies" "$central" "$attachments" "$routing" "$forwarding" |
      jq -cs '{status:.[0],state:.[1],routes:.[2],nat:.[3],policies:.[4],central:.[5],attachments:.[6],routing:.[7],forwarding:.[8]}')
    TGW_CACHE=$(jq --arg key "$key" --argjson value "$cache" '.[$key]=$value' <<< "$TGW_CACHE")
  fi
  subheading "Transit gateway: $(jq -r '.display_name // .id' <<< "$tgw")"
  print_value 'TGW realization' "$(jq -r '.status.status // "UNKNOWN"' <<< "$cache")"
  print_value 'TGW network stack' "$(jq -r '.state.network_stack // "Not returned"' <<< "$cache")"
  jq -r '["Default TGW",.is_default], ["Transit networks",((.transit_subnets // []) | join(", "))],
    ["External IP signaling",.external_ip_signaling_mode], ["Span type",.span.type]
    | select(.[1] != null and .[1] != "") | @tsv' <<< "$tgw" | print_fields
  jq -r '.central.results[]? | "Centralized HA=" + (.ha_mode // "not returned") +
    "  clusters=" + ([.edge_cluster_paths[]? | split("/") | last] | join(", "))' <<< "$cache"
  print_value 'Connectivity policies' "$(jq '.policies.results | length' <<< "$cache")"
  jq -r '.policies.results[]? | (.display_name // .id) + "  scope=" + (.connectivity_scope // "COMMUNITY (API default)") +
    "  group=" + ((.group // "not returned") | split("/") | last)' <<< "$cache"

  # Resolve the configured network span name.
  span_path=$(jq -r '.span.span_path // empty' <<< "$tgw")
  if [[ -n "$span_path" ]]; then
    span=$(nsx_get "/policy/api/v1$span_path")
    print_value 'Span name' "$(jq -r '.display_name // .id' <<< "$span")"
  fi

  subheading 'Transit gateway routing' 
  print_value 'Configured TGW static routes' "$(jq '.routes.results | length' <<< "$cache")"
  jq -r '.routes.results[]? | (.network // "?") + " via " +
    ([.next_hops[]? | .ip_address + (if .admin_distance != null then " (distance " + (.admin_distance | tostring) + ")" else "" end)] | join(", "))' <<< "$cache"
  report_route_table 'TGW DR routing table' "$(jq '.routing' <<< "$cache")"
  # Check the returned JSON before using its data.
  if jq -e '(.routing.report_unavailable == null and .forwarding.report_unavailable == null) and
    (all(.routing.results[]; .status == "SUCCESS")) and (all(.forwarding.results[]; .status == "SUCCESS")) and
    (([.routing.results[].route_entries[]?] | unique) == ([.forwarding.results[].route_entries[]?] | unique))' <<< "$cache" >/dev/null; then
    print_value 'TGW DR forwarding table' 'Matches routing table above'
  else
    report_route_table 'TGW DR forwarding table' "$(jq '.forwarding' <<< "$cache")"
  fi
  print_value 'TGW NAT rules' "$(jq '.nat.results | length' <<< "$cache")"
  jq -r '.nat.results[]? | (.action // "unknown") + "  " + (.source_network // "any") + " -> " +
    (.translated_network // "unchanged") + "  enabled=" + (if .enabled == null then "not returned" else .enabled | tostring end)' <<< "$cache"

  subheading 'Transit gateway external connectivity'
  print_value 'External attachments' "$(jq '.attachments.results | length' <<< "$cache")"
  attachment_rows=$(jq -c '.attachments.results[]' <<< "$cache")
  # Process all returned records or continuation pages.
  while IFS= read -r attachment; do
    [[ -n "$attachment" ]] || continue
    connection_path=$(jq -r '.connection_path // empty' <<< "$attachment")
    connection=$(jq --arg path "$connection_path" '[.results[] | select(.path == $path)][0] // {}' <<< "$EXTERNAL_CONNECTIONS")
    print_value 'External attachment' "$(jq -r '.display_name // .id' <<< "$attachment")"
    print_value 'External connection' "$(jq -r --arg path "$connection_path" '.display_name // .id // ("Unresolved reference: " + $path)' <<< "$connection")"
    jq -r '["Reverse-path filtering",.urpf_mode],
      ["Route advertisements",([.route_advertisement_rules[]?.route_advertisement_type] | join(", "))]
      | select(.[1] != null and .[1] != "") | @tsv' <<< "$attachment" | print_fields
    jq -r '["Connection type",.resource_type], ["External VLAN",.vlan_id],
      ["External gateways",((.gateway_addresses // []) | join(", "))],
      ["Subnet extension",.subnet_extension_connection],
      ["Upstream Tier-0",.tier0_path],
      ["Inbound remote networks",((.inbound_remote_networks // []) | join(", "))],
      ["Aggregate routes",((.aggregate_routes // []) | join(", "))],
      ["EVPN connectivity",.connectivity_type], ["L3 VNI",.l3_vni],
      ["Route distinguisher",.route_distinguisher], ["Direct path",.direct_path],
      ["Route controller",((.route_controller_path // "") | split("/") | last)]
      | select(.[1] != null and .[1] != "") | @tsv' <<< "$connection" | print_fields
    # Less common settings remain readable, one scalar per line; no JSON dump.
    jq -r '{nat_config,advertise_outbound_networks,route_targets,restricted_availability} |
      paths(scalars) as $p | getpath($p) as $value | select($value != null) |
      ($p | map(tostring | gsub("_";" ")) | join(" / ")) + ": " + ($value | tostring)' <<< "$connection"
  done <<< "$attachment_rows"
  print_issues "$cache"
}

# Report gateway NAT and load-balancer configuration.
report_gateway_services() {
  local nat routes lbs virtual_servers pools gw_rules dfw_rules
  # Read nat for this network scope.
  nat=$(collect_rules "$VPC_BASE/nat" 'nat-rules')
  # Read routes for this network scope.
  routes=$(nsx_list "$VPC_BASE/static-routes")
  # Read lbs for this network scope.
  lbs=$(nsx_list "$VPC_BASE/vpc-lbs")
  # Read virtual servers for this network scope.
  virtual_servers=$(nsx_list "$VPC_BASE/vpc-lb-virtual-servers")
  # Read pools for this network scope.
  pools=$(nsx_list "$VPC_BASE/vpc-lb-pools")
  # Read gw rules for this network scope.
  gw_rules=$(collect_rules "$VPC_BASE/gateway-policies" 'rules')
  # Read dfw rules for this network scope.
  dfw_rules=$(collect_rules "$VPC_BASE/security-policies" 'rules')
  subheading 'Services for VPC gateway'
  print_value 'Gateway' "$VPC_NAME"
  print_value 'NAT rules' "$(jq '.results | length' <<< "$nat")"
  print_value 'Load balancers' "$(jq '.results | length' <<< "$lbs")"
  print_value 'Virtual servers' "$(jq '.results | length' <<< "$virtual_servers")"
  print_value 'Backend pools' "$(jq '.results | length' <<< "$pools")"
  print_value 'Gateway firewall rules' "$(jq '.results | length' <<< "$gw_rules")"
  print_value 'Static routes' "$(jq '.results | length' <<< "$routes")"

  subheading 'Gateway NAT rules'
  render_nat_rules "$nat"

  subheading 'Gateway load balancers'
  render_load_balancers "$lbs" "$virtual_servers" "$pools"

  subheading 'VPC static routes'
  missing_advice "$routes" 'No explicit static routes were returned for this VPC.'
  jq -r '.results[] | ["Network", .network],
    ["Next hops", ([.next_hops[]? | .ip_address +
      (if .admin_distance != null then " (distance " + (.admin_distance | tostring) + ")" else "" end)] | join(", "))]
    | @tsv' <<< "$routes" | print_fields
  subheading 'Gateway firewall'
  missing_advice "$gw_rules" 'Check gateway policy requirements; an empty rule list does not establish effective access.'
  print_value 'Gateway firewall rules' "$(jq '.results | length' <<< "$gw_rules")"
  render_rules "$gw_rules"
  subheading 'Distributed security'
  print_value 'Distributed firewall rules' "$(jq '.results | length' <<< "$dfw_rules")"
  missing_advice "$dfw_rules" 'Check distributed policy requirements and inherited rules.'
  render_rules "$dfw_rules"
}

# Show each NAT rule with its complete match and translation direction.
render_nat_rules() {
  local rows rule
  rows=$(jq -c '.results | sort_by(.report_policy, .sequence_number // .rule_priority // 0, .id) | .[]' <<< "$1")
  if [[ -z "$rows" ]]; then print_value 'NAT rules' 'None returned'; return; fi
  while IFS= read -r rule; do
    printf '\n'
    jq -r '
      ["Rule", (.display_name // .id)], ["NAT section", .report_policy],
      ["Action", (.action // "Not returned")],
      ["Enabled", (if .enabled == null then "Not returned" else (.enabled | tostring) end)],
      ["Priority / sequence", (.sequence_number // .rule_priority // "Not returned")],
      ["Source", (.source_network // "Any")],
      ["Destination", (.destination_network // "Any")],
      ["Service match", (.service // "Any")],
      ["Translated address", (.translated_network // "No translation returned")],
      ["Translated ports", (.translated_ports // "Not returned")],
      ["Firewall match", (.firewall_match // "Not returned")]
      | @tsv' <<< "$rule" | print_fields
  done <<< "$rows"
}

# Resolve listener ownership and backend pools by exact API path, retaining orphan references.
render_load_balancers() {
  local lbs="$1" listeners="$2" pools="$3" rows record
  print_value 'Load balancer services' "$(jq '.results | length' <<< "$lbs")"
  rows=$(jq -c '.results | sort_by(.display_name // .id) | .[]' <<< "$lbs")
  while IFS= read -r record; do
    [[ -n "$record" ]] || continue
    printf '\n'
    jq -r '["Load balancer", (.display_name // .id)], ["Size", (.size // "Not returned")],
      ["Enabled", (if .enabled == null then "Not returned" else (.enabled | tostring) end)],
      ["Connectivity path", (.connectivity_path // "Not returned")] | @tsv' <<< "$record" | print_fields
  done <<< "$rows"
  print_value 'Virtual servers' "$(jq '.results | length' <<< "$listeners")"
  rows=$(jq -c --argjson lbs "$lbs" --argjson pools "$pools" '
    .results | sort_by(.lb_service_path, .display_name // .id) | .[] | . as $vs |
    . + {report_lb: ([$lbs.results[] | select(.path == $vs.lb_service_path)][0] // {}),
         report_pool: ([$pools.results[] | select(.path == $vs.pool_path)][0] // {})}' <<< "$listeners")
  while IFS= read -r record; do
    [[ -n "$record" ]] || continue
    printf '\n'
    jq -r '["Virtual server", (.display_name // .id)],
      ["Load balancer", (.report_lb.display_name // .report_lb.id // ("Unresolved: " + (.lb_service_path // "Not returned")))],
      ["VIP address", (.ip_address // "Unassigned")],
      ["Listener ports", ((.ports // []) | map(tostring) | join(", "))],
      ["Enabled", (if .enabled == null then "Not returned" else (.enabled | tostring) end)],
      ["Backend pool", (.report_pool.display_name // .report_pool.id // ("Unresolved: " + (.pool_path // "Not assigned")))]
      | @tsv' <<< "$record" | print_fields
  done <<< "$rows"
  print_value 'Backend pools' "$(jq '.results | length' <<< "$pools")"
  rows=$(jq -c '.results | sort_by(.display_name // .id) | .[]' <<< "$pools")
  while IFS= read -r record; do
    [[ -n "$record" ]] || continue
    printf '\n'
    jq -r '["Pool", (.display_name // .id)], ["Algorithm", (.algorithm // "Not returned")],
      ["Member group", (.member_group.group_path // "Not returned")],
      ["Static members", ((.members // []) | length)],
      (.members[]? | ["Backend", ((.ip_address // "Not returned") + ":" +
        ((.port // "Not returned") | tostring) + " / " + (.admin_state // "State not returned"))])
      | @tsv' <<< "$record" | print_fields
  done <<< "$rows"
  printf '\nConfigured objects and member settings do not establish runtime service health.\n'
}

# Format firewall rules and their match criteria.
render_rules() {
  jq -r '.results[] | .report_policy + " / " + (.display_name // .id) +
    "  " + (.action // "unknown") + "  direction=" + (.direction // "not returned") +
    "  disabled=" + (if .disabled == null then "not returned" else .disabled | tostring end),
    "Sources: " + ((.source_groups // []) | join(", ")) +
    "  Destinations: " + ((.destination_groups // []) | join(", ")) +
    "  Services: " + ((.services // []) | join(", "))' <<< "$1"
}

# Report discovered subnets, address ranges, and ports.
report_subnets() {
  local data rows subnet id subnet_status ports kind profile_path profile category
  profile_path=$(jq -r '.vpc_service_profile // empty' <<< "$VPC_CONFIG")
  profile=$(jq --arg path "$profile_path" '[.results[] | select(.path == $path)][0] // {}' <<< "$SERVICE_PROFILES")
  subheading 'VPC networks and subnet services'
  print_value 'VPC service profile' "$(jq -r --arg path "$profile_path" '.display_name // .id // (if $path == "" then "Not assigned" else "Unresolved reference: " + $path end)' <<< "$profile")"
  jq -r '["Distributed DHCP", .dhcp_config.dhcp_server_config.advanced_config.is_distributed_dhcp],
    ["DHCP lease (seconds)", .dhcp_config.dhcp_server_config.lease_time],
    ["Service subnet ranges", ((.service_subnet_cidrs // []) | join(", "))]
    | select(.[1] != null and .[1] != "") | @tsv' <<< "$profile" | print_fields
  # Read data for this network scope.
  data="$VPC_SUBNETS"
  SUBNET_COUNT=$((SUBNET_COUNT + $(jq '.results | length' <<< "$data")))
  # _services is the system service-subnet ID; do not classify by display name/CIDR.
  for category in workload service private_gateway; do
    case "$category" in
      workload) kind='VPC workload networks' ;;
      service) kind='Service subnet' ;;
      private_gateway) kind='Private gateway subnets (Private_TGW)' ;;
    esac
    subheading "$kind"
    rows=$(jq -c --arg category "$category" '.results | sort_by(.display_name // .id) | .[] |
      select(if $category == "service" then .id == "_services"
        elif $category == "private_gateway" then .id != "_services" and .access_mode == "Private_TGW"
        else .id != "_services" and .access_mode != "Private_TGW" end)' <<< "$data")
    if [[ -z "$rows" ]]; then print_value 'Subnets' 'None returned'; continue; fi
    # Process all returned records or continuation pages.
    while IFS= read -r subnet; do
      [[ -n "$subnet" ]] || continue
      id=$(jq -er '.id' <<< "$subnet")
      if [[ "$id" == '_services' ]]; then
        SERVICE_SUBNET_COUNT=$((SERVICE_SUBNET_COUNT + 1))
      fi
      if [[ "$category" == private_gateway ]]; then
        PRIVATE_GATEWAY_SUBNET_COUNT=$((PRIVATE_GATEWAY_SUBNET_COUNT + 1))
      fi
      printf '\n'
      print_value 'Subnet' "$(jq -r '.display_name // .id' <<< "$subnet")"
      # Read subnet status for this network scope.
      subnet_status=$(nsx_get "$VPC_BASE/subnets/$(uri_encode "$id")/status")
      # Read ports for this network scope.
      ports=$(nsx_list "$VPC_BASE/subnets/$(uri_encode "$id")/ports")
      jq -r '["Access mode", .access_mode],
        ["Configured networks", ((.ip_addresses // []) | join(", "))],
        ["Connectivity", .advanced_config.connectivity_state],
        ["DHCP mode", (.subnet_dhcp_config.mode // .dhcp_config.mode)],
        ["Static IP allocation", .advanced_config.static_ip_allocation.enabled]
        | select(.[1] != null and .[1] != "") | @tsv' <<< "$subnet" | print_fields
      print_value 'Realization' "$(jq -r '.status // "UNKNOWN"' <<< "$subnet_status")"
      jq -r '.results[]? |
        ["Realized network", .network_address], ["Gateway", .gateway_address],
        ["DHCP server", .dhcp_server_address], ["DHCP range", .dhcp_ranges],
        ["Static IP range", .static_ip_pool_range]
        | select(.[1] != null and .[1] != "") | @tsv' <<< "$subnet_status" | print_fields
      print_value 'Connected ports' "$(jq '.results | length' <<< "$ports")"
      jq -r '.results[] | (.display_name // .id) + "  admin=" + (.admin_state // "not returned")' <<< "$ports"
      print_issues "$subnet_status"
    done <<< "$rows"
  done
}

# Discover shared external network connections.
collect_external_connections() {
  local collection data
  EXTERNAL_CONNECTIONS='{"results":[]}'
  # Process each value in the discovered collection.
  for collection in distributed-vlan-connections distributed-vxlan-connections gateway-connections; do
    # Read the external connection inventory used by transit gateway attachments.
    data=$(nsx_list "/policy/api/v1/infra/$collection")
    EXTERNAL_CONNECTIONS=$(printf '%s\n%s' "$EXTERNAL_CONNECTIONS" "$data" |
      jq -cs '{results:(.[0].results + .[1].results)}')
  done
}

# Collect and report the configuration of one VPC.
report_vpc() {
  local vpc="$1" org="$2" project="$3" VPC_INDEX="$4" SUBSECTION_NUMBER=0 VPC_NAME
  local gateway_rows gateway
  VPC_NAME=$(jq -r '.display_name // .id' <<< "$vpc")
  VPC_CONFIG="$vpc"
  VPC_BASE="$project_base/vpcs/$(uri_encode "$(jq -er '.id' <<< "$vpc")")"
  print_section 'VPC OVERVIEW'
  print_value 'VPC name' "$(jq -r '.display_name // .id' <<< "$vpc")"
  print_value 'Organization / Project' "$(jq -r '.display_name // .id' <<< "$org") / $(jq -r '.display_name // .id' <<< "$project")"
  # Report the namespace recorded by the NSX operator.
  print_value 'Namespace' "$(jq -r '[.tags[]? | select(.scope == "nsx-op/namespace") | .tag] | join(", ")' <<< "$vpc")"
  print_value 'Configured VPC CIDRs'  "$(jq -r '(.private_ips // []) | join(", ")' <<< "$vpc")"
  # Read service placement and runtime network stack.
  VPC_STATE=$(nsx_get "$VPC_BASE/state")
  # Read VPC realization status.
  VPC_STATUS=$(nsx_get "$VPC_BASE/status")
  # GET VPC subnets: use one paginated inventory for the overview and detailed sections.
  VPC_SUBNETS=$(nsx_list "$VPC_BASE/subnets")
  print_value 'VPC subnet CIDRs used' "$(jq -r '[.results[].ip_addresses[]?] | unique | join(", ")' <<< "$VPC_SUBNETS")"
  print_value 'VPC networks' "$(jq '.results | length' <<< "$VPC_SUBNETS")"
  print_value 'Realization' "$(jq -r '.status // "Not returned"' <<< "$VPC_STATUS")"
  report_subnets
  CONNECTED_GATEWAYS='[]'
  report_gateways
  report_gateway_services
  gateway_rows=$(jq -c '.[]' <<< "$CONNECTED_GATEWAYS")
  while IFS= read -r gateway; do
    [[ -n "$gateway" ]] || continue
    report_transit_gateway "$gateway"
  done <<< "$gateway_rows"
}

# Report the VPCs belonging to one discovered project.
report_project() {
  local org="$1" project="$2" entries="$3" project_base rows entry
  project_base="/policy/api/v1/orgs/$(uri_encode "$(jq -er '.id' <<< "$org")")/projects/$(uri_encode "$(jq -er '.id' <<< "$project")")"
  rows=$(jq -c 'sort_by(.index) | .[]' <<< "$entries")
  # Read connectivity profiles to resolve VPC attachments.
  CONNECTIVITY_PROFILES=$(nsx_list "$project_base/vpc-connectivity-profiles")
  # Read service profiles to resolve DHCP and service CIDRs.
  SERVICE_PROFILES=$(nsx_list "$project_base/vpc-service-profiles")
  # Read transit gateways available within the project.
  TRANSIT_GATEWAYS=$(nsx_list "$project_base/transit-gateways")
  # Process all returned records or continuation pages.
  while IFS= read -r entry; do
    [[ -n "$entry" ]] || continue
    report_vpc "$(jq -c '.vpc' <<< "$entry")" "$org" "$project" "$(jq -r '.index' <<< "$entry")"
  done <<< "$rows"
}

# Discover projects and VPCs with stable report indexes.
discover_vpcs() {
  local orgs org_rows org projects project_rows project base vpcs
  : > "$WORK_DIR/vpcs.jsonl"
  # Discover accessible organizations.
  orgs=$(nsx_list '/policy/api/v1/orgs')
  org_rows=$(jq -c '.results[]' <<< "$orgs")
  # Process all returned records or continuation pages.
  while IFS= read -r org; do
    [[ -n "$org" ]] || continue
    # Discover projects belonging to this organization.
    projects=$(nsx_list "/policy/api/v1/orgs/$(uri_encode "$(jq -er '.id' <<< "$org")")/projects")
    project_rows=$(jq -c '.results[]' <<< "$projects")
    # Process all returned records or continuation pages.
    while IFS= read -r project; do
      [[ -n "$project" ]] || continue
      base="/policy/api/v1/orgs/$(uri_encode "$(jq -er '.id' <<< "$org")")/projects/$(uri_encode "$(jq -er '.id' <<< "$project")")"
      # Discover VPC configurations for the summary and subsequent documentation.
      vpcs=$(nsx_list "$base/vpcs")
      jq -c --argjson org "$org" --argjson project "$project" \
        '.results[] | {org:$org,project:$project,vpc:.}' <<< "$vpcs" >> "$WORK_DIR/vpcs.jsonl"
    done <<< "$project_rows"
  done <<< "$org_rows"
  jq -s 'sort_by(.org.display_name // .org.id, .org.id,
    .project.display_name // .project.id, .project.id,
    .vpc.display_name // .vpc.id, .vpc.id) |
    to_entries | map(.value + {index:(.key + 1)})' "$WORK_DIR/vpcs.jsonl" > "$WORK_DIR/vpcs.json"
  VPC_COUNT=$(jq length "$WORK_DIR/vpcs.json")
}

# Summarize the discovered VPC inventory.
report_vpc_summary() {
  print_section 'VPC SUMMARY'
  local rows entry
  rows=$(jq -c '.[]' "$WORK_DIR/vpcs.json")
  while IFS= read -r entry; do
    [[ -n "$entry" ]] || continue
    printf '\n'
    print_value "VPC $(jq -r '.index' <<< "$entry")" "$(jq -r '.vpc.display_name // .vpc.id' <<< "$entry")"
    print_value 'Organization / Project' "$(jq -r '(.org.display_name // .org.id) + " / " + (.project.display_name // .project.id)' <<< "$entry")"
    print_value 'Configured private CIDRs' "$(jq -r '(.vpc.private_ips // []) | join(", ")' <<< "$entry")"
  done <<< "$rows"
  printf '\nSections follow each VPC: networks, gateway services, then upstream transit details.\n'

}

# Collect live data and print the report with its final status.
generate_report() {
  local groups entries org project
  VPC_INDEX=0 SUBSECTION_NUMBER=0 VPC_COUNT=0 SUBNET_COUNT=0 SERVICE_SUBNET_COUNT=0 PRIVATE_GATEWAY_SUBNET_COUNT=0
  TGW_CACHE='{}'
  # Query live NSX and vCenter versions.
  local tls_args=() nsx_version vcenter_version
  [[ "$API_INSECURE_TLS" == false ]] || tls_args=(--insecure)
  nsx_version=$(curl -fsS "${tls_args[@]}" \
    --connect-timeout "$API_CONNECT_TIMEOUT_SECONDS" --max-time "$API_MAX_TIME_SECONDS" \
    --user "$NSX_USER:$NSX_PASS" "https://${NSX_MANAGER#https://}/api/v1/node" |
    jq -er '.product_version // .node_version')

  # Read anonymous vCenter ServiceInstance metadata.
  vcenter_version=$(curl -fsS "${tls_args[@]}" \
    --connect-timeout "$API_CONNECT_TIMEOUT_SECONDS" --max-time "$API_MAX_TIME_SECONDS" \
    "https://${VCENTER#https://}/sdk/vim25/9.1.1.0/ServiceInstance/ServiceInstance/content" |
    jq -er '.about | select(.version != null and .build != null) | "\(.version) (build \(.build))"')

  # Print the common report header.
  printf 'NSX CONFIGURATION REPORT\n\n'
  printf '%-15s : %s\n' 'Started' "$REPORT_GENERATED_AT"
  printf '%-15s : %s\n' 'NSX' "$NSX_MANAGER"
  printf '%-15s : %s\n' 'vCenter' "$VCENTER"
  printf '%-15s : %s\n' 'NSX version' "$nsx_version"
  printf '%-15s : %s\n' 'vCenter version' "$vcenter_version"
  discover_vpcs
  report_vpc_summary
  collect_external_connections
  groups=$(jq -c 'group_by([.org.id,.project.id]) | sort_by(.[0].index) | .[]' "$WORK_DIR/vpcs.json")
  # Process all returned records or continuation pages.
  while IFS= read -r entries; do
    [[ -n "$entries" ]] || continue
    org=$(jq -c '.[0].org' <<< "$entries")
    project=$(jq -c '.[0].project' <<< "$entries")
    report_project "$org" "$project" "$entries"
  done <<< "$groups"
  print_section 'COLLECTION SUMMARY'
  print_value 'VPCs' "$VPC_COUNT"
  print_value 'Service subnets' "$SERVICE_SUBNET_COUNT"
  print_value 'Private gateway subnets' "$PRIVATE_GATEWAY_SUBNET_COUNT"
  print_value 'Other workload subnets' "$((SUBNET_COUNT - SERVICE_SUBNET_COUNT - PRIVATE_GATEWAY_SUBNET_COUNT))"
  if [[ "$VPC_COUNT" == 0 ]]; then
    printf 'No VPCs found in accessible organizations and projects.\n'
    printf 'Advice: verify organization/project visibility and expected VPC provisioning.\n'
  fi
  print_section 'REPORT STATUS'
  if [[ -s "$LIMITATIONS_FILE" ]]; then
    printf 'Completed with coverage limitations:\n'
    sort -u "$LIMITATIONS_FILE"
  else
    printf 'Completed.\n'
  fi
}

# Validate settings, then publish only a completed report.

# Release temporary resources and preserve the report exit status.
cleanup() {
  local status=$?
  rm -rf "$WORK_DIR"
  if [[ "$status" != 0 ]]; then
    printf 'Incomplete report; exit status %s. Partial output: %s\n' "$status" "$PARTIAL_FILE" >&2
  fi
}

# Verify authenticated NSX Policy access before creating any report files.
check_nsx_access() {
  local response http_code body
  local tls_args=()
  [[ "$API_INSECURE_TLS" == false ]] || tls_args+=(--insecure)

  # Read one Policy inventory page with a short overall timeout and no retries.
  if ! response=$(curl --silent --show-error "${tls_args[@]}" \
    --connect-timeout "$API_CONNECT_TIMEOUT_SECONDS" --max-time "$NSX_PREFLIGHT_TIMEOUT_SECONDS" \
    --user "$NSX_USER:$NSX_PASS" -H 'Accept: application/json' \
    --write-out $'\n%{http_code}' "$NSX_BASE_URL/policy/api/v1/infra/sites?page_size=1"); then
    printf '\nERROR: Cannot connect to NSX Manager "%s".\n' "$NSX_MANAGER" >&2
    printf 'Check NSX connectivity and TLS settings, then rerun this script. Report not generated.\n' >&2
    return 1
  fi

  # Require successful authentication and a valid inventory response.
  http_code="${response##*$'\n'}"
  body="${response%$'\n'*}"
  if [[ "$http_code" != 200 ]]; then
    printf 'ERROR: NSX access check returned HTTP %s from "%s".\n' "$http_code" "$NSX_MANAGER" >&2
    printf 'Check NSX credentials, API permissions, and service availability. Report not generated.\n' >&2
    return 1
  fi
  if ! jq -e 'type == "object" and (has("error_code") | not) and (.results | type == "array")' \
    <<< "$body" >/dev/null 2>&1; then
    printf 'ERROR: NSX access check returned an invalid inventory response. Report not generated.\n' >&2
    return 1
  fi
}

# Check dependencies and prepare connections and output files.
initialize_runtime() {
  local tool setting timeout
  # Check the required commands.
  for tool in curl jq tee fold tr sort column; do require_bin "$tool"; done
  # Process each value in the discovered collection.
  for setting in NSX_MANAGER NSX_USER NSX_PASS; do
    [[ -n "${!setting:-}" ]] || { echo "ERROR: Set $setting at the top of this script." >&2; exit 1; }
  done
  normalize_nsx_url
  [[ "$API_INSECURE_TLS" == true || "$API_INSECURE_TLS" == false ]] || { echo 'ERROR: API_INSECURE_TLS must be true or false.' >&2; exit 1; }
  # Check that API timeouts are positive numbers.
  for timeout in "$API_CONNECT_TIMEOUT_SECONDS" "$API_MAX_TIME_SECONDS"; do
    [[ "$timeout" =~ ^[1-9][0-9]*$ ]] || { echo 'ERROR: Timeouts must be positive integer seconds.' >&2; exit 1; }
  done
  # Stop before producing output if NSX login or connectivity is unavailable.
  check_nsx_access || exit 1
  WORK_DIR=$(mktemp -d)
  LIMITATIONS_FILE="$WORK_DIR/limitations.txt"
  : > "$LIMITATIONS_FILE"
}

# Handle command-line arguments and run the report.
main() {
  # Handle the supported argument or address forms.
  case "$#:$*" in
    0:) ;;
    1:-h|1:--help) printf 'Usage: %s [--help]\n' "${0##*/}"; return 0 ;;
    *) printf 'ERROR: Unexpected arguments. Use --help.\n' >&2; exit 1 ;;
  esac
  initialize_runtime
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  mkdir -p "$OUTPUT_DIR"
  generate_report 2>&1 | tee "$PARTIAL_FILE"
  mv "$PARTIAL_FILE" "$OUTPUT_FILE"
}

# Run only when invoked directly, so sourcing does not start API collection.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
