#!/usr/bin/env bash
#-------------+--------------------------------------------------------------------+
# Script Name | 01-document-nsx-configuration.sh                                   |
# Updated     | 2026-12-03                                                         |
# Version     | 7.16                                                                |
# VCF Version | 9.1.1.0-545627-2026-09                                             |
# Description | Document NSX, VNA appliances, Edge gateways, and Tier-0 BGP peers. |
#-------------+--------------------------------------------------------------------+

#-------------+--------------------------------------------------------------------+
# Requirement | Details                                                            |
#-------------+--------------------------------------------------------------------+
# Runtime     | Bash 3.2+ on macOS or Unix.                                        |
# Tools       | curl, jq 1.6+, column, tee, and standard Unix utilities.           |
# Access      | NSX inventory read access.                                         |
# Output      | Write access to output-YYYY-MM-DD beside this script.              |
#-------------+--------------------------------------------------------------------+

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

NSX_EDGE_CLUSTER_NAME=""
NSX_T0_GATEWAY_NAME=""

# Resolve paths relative to this script.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Output paths use the local date and time captured at script startup.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)
REPORT_GENERATED_AT=$(date -u '+%Y-%m-%d %H:%M:%S GMT')
OUTPUT_DIR="$SCRIPT_DIR/output-${RUN_TIMESTAMP:0:10}"
OUTPUT_FILE="$OUTPUT_DIR/01-nsx-configuration-report-$RUN_TIMESTAMP.txt"
PARTIAL_FILE="$OUTPUT_FILE.partial"
INVENTORY_OUTPUT_FILE="$OUTPUT_DIR/01-nsx-network-inventory-$RUN_TIMESTAMP.json"
INVENTORY_FILE="$INVENTORY_OUTPUT_FILE.partial"

# Limit the initial NSX access check to 15 seconds.
NSX_PREFLIGHT_TIMEOUT_SECONDS="15"

# Runtime state.
NSX_AUTHORITY=""
NSX_BASE_URL=""
CURL_OPTIONS=()
WORK_DIR=""
OBJECTS=""
COLLECTIONS=""
ISSUES=""
COLLECTED='[]'

# Release temporary resources and preserve the report exit status.
cleanup() {
  local status=$?
  if [[ "$status" != 0 && -f "$PARTIAL_FILE" ]]; then
    printf 'Report incomplete. Partial output: %s\n' "$PARTIAL_FILE" >&2
  fi
  [[ -z "$WORK_DIR" ]] || rm -rf "$WORK_DIR"
}

# Encode an object identifier for an API URL.
uri() {
  jq -rn --arg value "$1" '$value | @uri'
}

# Record an API failure for the collection summary.
api_issue() {
  local path="$1" state="$2" detail="$3"
  jq -cn --arg path "$path" --arg state "$state" --arg detail "$detail" \
    '{path:$path,state:$state,detail:$detail}' >> "$ISSUES"
  jq -cn --arg state "$state" --arg detail "$detail" '{report_state:$state,report_error:$detail}'
}

# Read an API object and check the response.
get_json() {
  local path="$1" optional="$2" response code body
  # Read one NSX API response without requesting sensitive data or retrying writes.
  if ! response=$(curl "${CURL_OPTIONS[@]}" --user "$NSX_USER:$NSX_PASS" \
    -H 'Accept: application/json' --write-out $'\n%{http_code}' "$NSX_BASE_URL$path"); then
    api_issue "$path" 'READ FAILED' 'Transport failure'
    return
  fi
  code="${response##*$'\n'}"
  body="${response%$'\n'*}"
  # Handle unsuccessful HTTP responses explicitly.
  if [[ "$code" != 200 ]]; then
    # Handle unsuccessful HTTP responses explicitly.
    if [[ "$optional" == true && ( "$code" == 404 || "$code" == 405 || "$code" == 501 ) ]]; then
      api_issue "$path" 'UNAVAILABLE' "HTTP $code; this collection is not available from this API"
    else
      api_issue "$path" 'READ FAILED' "HTTP $code"
    fi
    return
  fi
  # Handle unsuccessful HTTP responses explicitly.
  if ! jq -e 'type == "object" and (has("error_code") | not)' <<< "$body" >/dev/null 2>&1; then
    api_issue "$path" 'READ FAILED' 'Invalid JSON object or API error response'
    return
  fi
  # Redact credentials before retaining or passing any API object to a collector.
  jq 'walk(if type == "object" then with_entries(
    if (.key | test("password|secret|private_key|passphrase|token|credential"; "i")) and (.value | type != "boolean")
    then .value = "[redacted]" else . end) else . end)' <<< "$body"
}

# Collect every page of an API collection.
list_json() {
  local path="$1" optional="$2" page cursor='' encoded seen='|' separator='?' merged='[]'
  [[ "$path" != *\?* ]] || separator='&'
  # Process all returned records or continuation pages.
  while :; do
    encoded=$(uri "$cursor")
    # Read every page, including an empty page with a continuation cursor.
    page=$(get_json "$path${separator}page_size=200${cursor:+&cursor=$encoded}" "$optional")
    # Preserve the collection error instead of treating it as missing data.
    if jq -e '.report_error != null' <<< "$page" >/dev/null; then printf '%s\n' "$page"; return; fi
    # Check the returned JSON before using its data.
    if ! jq -e '.results | type == "array"' <<< "$page" >/dev/null; then
      api_issue "$path" 'READ FAILED' 'Response has no results array'
      return
    fi
    merged=$(jq -c --argjson page "$page" '. + $page.results' <<< "$merged")
    cursor=$(jq -r '.cursor // empty' <<< "$page")
    [[ -n "$cursor" ]] || break
    encoded=$(uri "$cursor")
    # Reject a pagination cursor that has already been processed.
    if [[ "$seen" == *"|$encoded|"* ]]; then
      api_issue "$path" 'READ FAILED' 'Repeated pagination cursor'
      return
    fi
    seen+="$encoded|"
  done
  jq -c '{results:.}' <<< "$merged"
}

# Store discovered objects and their collection status.
collect() {
  local category="$1" path="$2" owner="$3" kind="$4" optional="${5:-false}" selector="${6:-}"
  local data state count
  if [[ "$kind" == list ]]; then
    # Read the full named collection.
    data=$(list_json "$path" "$optional")
  else
    # Read configuration or operational state for one discovered object.
    data=$(get_json "$path" "$optional")
  fi
  # Preserve the collection error instead of treating it as missing data.
  if [[ -n "$selector" ]] && ! jq -e '.report_error != null' <<< "$data" >/dev/null; then
    data=$(jq --arg selector "$selector" '{results:[.results[] | select(.id == $selector or .display_name == $selector)]}' <<< "$data")
    # Check the returned JSON before using its data.
    if [[ $(jq '.results | length' <<< "$data") != 1 ]]; then
      data=$(api_issue "$path" 'READ FAILED' "Selector '$selector' did not match exactly one object")
    fi
  fi
  state=$(jq -r '.report_state // "AVAILABLE"' <<< "$data")
  count=0
  if [[ "$state" == AVAILABLE ]]; then
    if [[ "$kind" == list ]]; then
      count=$(jq '.results | length' <<< "$data")
      COLLECTED=$(jq -c '.results' <<< "$data")
    else
      count=1
      COLLECTED=$(jq -c '[.]' <<< "$data")
    fi
    [[ "$count" != 0 ]] || state='NOT CONFIGURED'
    jq -c --arg category "$category" --arg owner "$owner" --arg path "$path" \
      '.[] | {category:$category,owner:$owner,api_path:$path,config:.}' <<< "$COLLECTED" >> "$OBJECTS"
  else
    COLLECTED='[]'
  fi
  jq -cn --arg category "$category" --arg owner "$owner" --arg path "$path" \
    --arg state "$state" --argjson count "$count" \
    '{category:$category,owner:$owner,path:$path,state:$state,count:$count}' >> "$COLLECTIONS"
}

# Network collection follows discovered objects through a short, explicit tree.
# Follow object references to collect related network configuration.
collect_tree() {
  local category="$1" path="$2" owner="$3" optional="${4:-true}" rows object child name id base
  # Read this network collection and record whether it exists or is unavailable.
  collect "$category" "$path" "$owner" list "$optional"
  rows=$(jq -c '.[]' <<< "$COLLECTED")
  # Process all returned records or continuation pages.
  while IFS= read -r object; do
    [[ -n "$object" ]] || continue
    id=$(jq -r '.id // empty' <<< "$object")
    # Check the discovered API path before following it.
    if [[ -z "$id" ]]; then api_issue "$path" 'READ FAILED' 'Object is missing its ID' >/dev/null; continue; fi
    base="$path/$(uri "$id")"
    name="$owner / $(jq -r '.display_name // .id' <<< "$object")"
    # Handle the supported argument or address forms.
    case "$category" in
      Organizations)
        # Read projects within this organization.
        collect_tree Projects "$base/projects" "$name"
        ;;
      Projects)
        # Read project connectivity profiles.
        collect_tree 'Connectivity Profiles' "$base/vpc-connectivity-profiles" "$name"
        # Read project service profiles.
        collect_tree 'Service Profiles' "$base/vpc-service-profiles" "$name"
        # Read project transit gateways.
        collect_tree 'Transit Gateways' "$base/transit-gateways" "$name"
        # Read project VPCs.
        collect_tree VPCs "$base/vpcs" "$name"
        ;;
      'Transit Gateways'|VPCs)
        # Read gateway operational state.
        collect "$category State" "$base/state" "$name" object
        # Read connectivity attachments.
        collect_tree "$category Attachments" "$base/attachments" "$name"
        # Read configured static routes.
        collect_tree 'Static Routes' "$base/static-routes" "$name"
        # Read NAT sections and their rules.
        collect_tree 'NAT Sections' "$base/nat" "$name"
        if [[ "$category" == 'Transit Gateways' ]]; then
          # Read centralized gateway configuration.
          collect_tree 'TGW Centralized Configuration' "$base/centralized-configs" "$name"
          # Read TGW connectivity policies.
          collect_tree 'TGW Connectivity Policies' "$base/connectivity-policies" "$name"
          # Read VPN services and their endpoints/sessions.
          collect_tree 'VPN Services' "$base/ipsec-vpn-services" "$name"
        else
          # Read workload and system-service subnets.
          collect_tree Subnets "$base/subnets" "$name"
          # Read allocated external addresses and CIDRs.
          collect_tree 'IP Allocations' "$base/ip-address-allocations" "$name"
          # Read security groups.
          collect_tree Groups "$base/groups" "$name"
          # Read distributed firewall policies and rules.
          collect_tree 'Security Policies' "$base/security-policies" "$name"
          # Read gateway firewall policies and rules.
          collect_tree 'Gateway Policies' "$base/gateway-policies" "$name"
          # Process each value in the discovered collection.
          for child in vpc-lbs vpc-lb-virtual-servers vpc-lb-pools vpc-lb-app-profiles vpc-lb-monitor-profiles vpc-lb-persistence-profiles vpc-lb-client-ssl-profiles vpc-lb-server-ssl-profiles; do
            # Read LB services, listeners, pools, and profiles.
            collect_tree "$child" "$base/$child" "$name"
          done
        fi
        ;;
      Subnets)
        # Read realized subnet CIDRs, gateways, and DHCP ranges.
        collect 'Subnet Addresses' "$base/status" "$name" object
        # Process each value in the discovered collection.
        for child in ports dhcp-static-binding-configs ip-pools subnet-connection-binding-maps bridge-connections; do
          # Read subnet attachments and address allocation settings.
          collect_tree "Subnet $child" "$base/$child" "$name"
        done
        ;;
      'NAT Sections')
        # Read the rules in this NAT section.
        collect_tree 'NAT Rules' "$base/nat-rules" "$name"
        ;;
      'Security Policies'|'Gateway Policies')
        # Read the rules in this firewall policy.
        collect_tree "$category Rules" "$base/rules" "$name"
        ;;
      'VPN Services')
        # Read VPN endpoint configuration.
        collect_tree 'VPN Endpoints' "$base/local-endpoints" "$name"
        # Read VPN sessions without requesting sensitive data.
        collect_tree 'VPN Sessions' "$base/sessions" "$name"
        ;;
    esac
  done <<< "$rows"
}

# Discover VNA infrastructure across Policy sites.
collect_vna() {
  local sites site eps ep clusters cluster appliances appliance base cluster_base cluster_path name
  # Read all Policy sites.
  collect Sites /policy/api/v1/infra/sites Infrastructure list
  sites=$(jq -r '.[].id' <<< "$COLLECTED")
  # Process all returned records or continuation pages.
  while IFS= read -r site; do
    [[ -n "$site" ]] || continue
    base="/policy/api/v1/infra/sites/$(uri "$site")/enforcement-points"
    # Read enforcement points for the site.
    collect 'Enforcement Points' "$base" "$site" list
    eps=$(jq -r '.[].id' <<< "$COLLECTED")
    # Process all returned records or continuation pages.
    while IFS= read -r ep; do
      [[ -n "$ep" ]] || continue
      cluster_base="$base/$(uri "$ep")/virtual-network-appliance-clusters"
      # Read VNA clusters independently of the classic Edge inventory.
      collect 'VNA Clusters' "$cluster_base" "$site / $ep" list true
      clusters=$(jq -c '.[]' <<< "$COLLECTED")
      # Process all returned records or continuation pages.
      while IFS= read -r cluster; do
        [[ -n "$cluster" ]] || continue
        name=$(jq -r '.display_name // .id' <<< "$cluster")
        cluster_path="$cluster_base/$(uri "$(jq -r '.id' <<< "$cluster")")"
        # Read full VNA cluster configuration.
        collect 'VNA Configuration' "$cluster_path" "$name" object
        # Read VNA realization and publication state.
        collect 'VNA State' "$cluster_path/state" "$name" object
        # Read VNA member health.
        collect 'VNA Health' "$cluster_path/status" "$name" object
        # Read VNA active/standby service allocation.
        collect 'VNA Allocation' "$cluster_path/allocation/status" "$name" object
        # Read appliance inventory for this VNA cluster.
        collect 'VNA Appliance List' "$cluster_path/virtual-network-appliances" "$name" list
        appliances=$(jq -r '.[].id' <<< "$COLLECTED")
        # Process all returned records or continuation pages.
        while IFS= read -r appliance; do
          [[ -n "$appliance" ]] || continue
          # Read appliance networking and placement; credentials are redacted immediately.
          collect 'VNA Appliances' "$cluster_path/virtual-network-appliances/$(uri "$appliance")" "$name" object
          # Read realized appliance placement and management addresses.
          collect 'VNA Appliance State' "$cluster_path/virtual-network-appliances/$(uri "$appliance")/state" "$name / $appliance" object
        done <<< "$appliances"
      done <<< "$clusters"
    done <<< "$eps"
  done <<< "$sites"
}

# Classic Edge/Tier-0 collection remains visible even when these lists are empty.
# Discover classic Edge clusters and Tier-0 gateways.
collect_classic() {
  local rows object path name ids id services service locale_path
  # Read classic Edge clusters, optionally narrowed by the configured selector.
  collect 'Edge Clusters' /api/v1/edge-clusters Infrastructure list false "$NSX_EDGE_CLUSTER_NAME"
  rows=$(jq -c '.[]' <<< "$COLLECTED")
  # Process all returned records or continuation pages.
  while IFS= read -r object; do
    [[ -n "$object" ]] || continue
    name=$(jq -r '.display_name // .id' <<< "$object")
    # Read complete cluster membership.
    collect 'Edge Configuration' "/api/v1/edge-clusters/$(uri "$(jq -r '.id' <<< "$object")")" "$name" object
    ids=$(jq -r '.[].members[]?.transport_node_id' <<< "$COLLECTED")
    # Process all returned records or continuation pages.
    while IFS= read -r id; do
      [[ -n "$id" ]] || continue
      # Read classic Edge transport-node configuration.
      collect 'Edge Nodes' "/api/v1/transport-nodes/$(uri "$id")" "$name" object
      # Read transport-node deployment state.
      collect 'Edge Node State' "/api/v1/transport-nodes/$(uri "$id")/state" "$name / $id" object
    done <<< "$ids"
  done <<< "$rows"
  # Read Tier-0 gateways, optionally narrowed by the configured selector.
  collect 'Tier-0 Gateways' /policy/api/v1/infra/tier-0s Infrastructure list false "$NSX_T0_GATEWAY_NAME"
  rows=$(jq -c '.[]' <<< "$COLLECTED")
  # Process all returned records or continuation pages.
  while IFS= read -r object; do
    [[ -n "$object" ]] || continue
    name=$(jq -r '.display_name // .id' <<< "$object")
    path="/policy/api/v1/infra/tier-0s/$(uri "$(jq -r '.id' <<< "$object")")"
    # Read all Tier-0 locale services.
    collect 'Tier-0 Locale Services' "$path/locale-services" "$name" list
    services=$(jq -r '.[].id' <<< "$COLLECTED")
    # Process all returned records or continuation pages.
    while IFS= read -r service; do
      [[ -n "$service" ]] || continue
      # Resolve the locale service on this gateway.
      locale_path="$path/locale-services/$(uri "$service")"

      # Read BGP configuration, configured neighbors, and operational peer state.
      collect 'Tier-0 BGP' "$locale_path/bgp" "$name / $service" object true
      collect 'Tier-0 BGP Neighbors' "$locale_path/bgp/neighbors" "$name / $service" list true
      collect 'Tier-0 BGP Status' "$locale_path/bgp/neighbors/status?source=realtime" "$name / $service" list true

      # Read every interface in this locale service.
      collect 'Tier-0 Interfaces' "$locale_path/interfaces" "$name / $service" list
    done <<< "$services"
    # Read configured Tier-0 static routes.
    collect 'Tier-0 Routes' "$path/static-routes" "$name" list
  done <<< "$rows"
}

# Assemble the network inventory from discovered infrastructure.
collect_inventory() {
  local kind refs ref encoded
  # Read Manager node/version information.
  collect Manager /api/v1/node Infrastructure object
  # Read overlay and VLAN transport zones.
  collect 'Transport Zones' /api/v1/transport-zones Infrastructure list
  collect_vna
  collect_classic
  # Read both VLAN and overlay segments.
  collect Segments /policy/api/v1/infra/segments Infrastructure list
  # Process each value in the discovered collection.
  for kind in distributed-vlan-connections distributed-vxlan-connections gateway-connections; do
    # Read external network connections.
    collect_tree 'External Connections' "/policy/api/v1/infra/$kind" Infrastructure
  done
  # Read shared address blocks.
  collect_tree 'IP Blocks' /policy/api/v1/infra/ip-blocks Infrastructure
  # Discover organization/project networking and recurse through its objects.
  collect_tree Organizations /policy/api/v1/orgs Infrastructure
  refs=$(jq -sr '[.[] | .config | .. | strings |
    select(test("^/infra/(network-spans|ip-discovery-profiles|mac-discovery-profiles|qos-profiles|segment-security-profiles|spoofguard-profiles|lb-app-profiles|lb-monitor-profiles|lb-persistence-profiles|lb-client-ssl-profiles|lb-server-ssl-profiles)/[^/?#]+$"))] | unique[]' "$OBJECTS")
  # Process all returned records or continuation pages.
  while IFS= read -r ref; do
    [[ -n "$ref" ]] || continue
    encoded=$(jq -rn --arg ref "$ref" '$ref | split("/") | map(@uri) | join("/")')
    # Read the referenced infrastructure profile or network span once.
    collect 'Referenced Profiles' "/policy/api/v1$encoded" Infrastructure object true
  done <<< "$refs"
  # Resolve the HA profile referenced by each VNA cluster.
  refs=$(jq -sr '[.[] | select(.category == "VNA Configuration") |
    .config.advanced_configuration.high_availability_profile // empty] | unique[]' "$OBJECTS")
  while IFS= read -r ref; do
    [[ -n "$ref" ]] || continue
    collect 'VNA HA Profiles' "/policy/api/v1$ref" Infrastructure object
  done <<< "$refs"
  jq -n --slurpfile objects "$OBJECTS" --slurpfile collections "$COLLECTIONS" --slurpfile issues "$ISSUES" \
    '{objects:$objects,collections:$collections,issues:$issues}' > "$INVENTORY_FILE"
}

# Print a scoped heading within a 91-character border.
section() {
  local border='+-----------------------------------------------------------------------------------------+'
  printf '\n%s\n| %-87s |\n%s\n' "$border" "$1" "$border"
}

# Render one inventory category as an aligned table.
show() {
  local categories="$1" headings="$2" filter="$3" rows state
  rows=$(jq -c --arg categories "$categories" '
    def name: .display_name // .id;
    (reduce .objects[].config as $object ({};
      if $object.path != null and $object.display_name != null
      then .[$object.path] = $object.display_name else . end)) as $names |
    def reference: . as $path | $names[$path] // ($path | split("/") | last);
    def short: if type == "array" then map(if type == "string" then reference else . end)
      elif type == "string" then reference else . end;
    ($categories | split("|")) as $categories |
    .objects[] | select(.category as $category | $categories | index($category)) |
    .owner |= sub("^Infrastructure / "; "") |
    '"$filter" "$INVENTORY_FILE" | jq -s '.')
  state=$(jq -r --arg categories "$categories" '
    ($categories | split("|")) as $categories |
    [.collections[] | select(.category as $category | $categories | index($category))] |
    if any(.[]; .state == "READ FAILED" or .state == "UNAVAILABLE") then "UNAVAILABLE"
    elif length == 0 then "NO PARENT OBJECTS" else "NOT CONFIGURED" end' "$INVENTORY_FILE")
  # Check the returned JSON before using its data.
  if [[ $(jq length <<< "$rows") == 0 ]]; then
    printf '\n%s\n' "${categories//|/, }"
    # Handle the supported argument or address forms.
    case "$state" in
      UNAVAILABLE) printf 'Unavailable or incomplete: a collection could not be read. See REPORT STATUS.\n' ;;
      'NO PARENT OBJECTS') printf 'Not collected: no available parent objects were discovered.\n' ;;
      *) printf 'Not configured: no matching objects were returned.\n' ;;
    esac
    return
  fi
  {
    printf '%s\n' "$headings"
    jq -r '.[] | map(
      if . == null or . == "" or . == [] then "<none>"
      elif type == "array" then map(select(. != null and . != "") | tostring) |
        if length == 0 then "<none>" else join(", ") end
      elif type == "object" then tojson else . end) | @tsv' <<< "$rows"
  } | column -t -s $'\t'
  if [[ "$state" == UNAVAILABLE ]]; then
    printf 'Partial table: additional scopes were unavailable. See REPORT STATUS.\n'
  fi
}

# Render the collected configuration as readable report sections.
render_report() {
  local health_rows
  section '1. NSX MANAGER AND TRANSPORT ZONES'
  show Manager $'MANAGER\tVERSION\tHOSTNAME' \
    '.config | [(.display_name // .node_type), (.product_version // .node_version), .hostname]'
  printf '\nTransport zones\n'
  show 'Transport Zones' $'TRANSPORT-ZONE\tTYPE\tID' \
    '.config | [name,.transport_type,.id]'

  section '2. VNA CLUSTERS AND HEALTH'
  show 'VNA Configuration' $'CLUSTER\tFORM-FACTOR\tSERVICE-TYPE\tMEMBERS\tHA-OVER-MANAGEMENT' \
    '.config | [name,.appliance_form_factor,.service_type,(.members | length),.advanced_configuration.ha_over_management_interface]'
  show 'VNA Configuration' $'CLUSTER\tHA-PROFILE\tOVERLAY-TRANSPORT-ZONE' \
    '.config | [name,(.advanced_configuration.high_availability_profile | short),
      (.advanced_configuration.overlay_transport_zone_path | short)]'
  printf '\nCluster realization and publication\n' 
  show 'VNA State' $'CLUSTER\tREALIZATION\tPUBLICATION' \
    '[.owner,.config.consolidated_status,.config.publish_state.state]'
  printf '\nMember health\n'
  show 'VNA Health' $'CLUSTER\tHEALTH\tMEMBER\tMEMBER-HEALTH\tTEP\tSTORAGE\tPEERS' \
    '.owner as $owner | .config | .status as $status | .member_status[]? |
      [$owner,$status,(.display_name // (.appliance_path | short)),.status,.vtep_state,.storage_state,
       [.peer_node_status[]? | "\(.display_name // (.appliance_path | short)):\(.status)"]]'

  section '3. VNA APPLIANCES AND SERVICE ALLOCATION'
  show 'VNA Appliances' $'CLUSTER\tAPPLIANCE\tHOSTNAME\tMANAGEMENT-IP/PREFIX\tGATEWAY\tDATASTORE' \
    '.owner as $owner | .config | [$owner,name,.hostname,
      [.management_interface.ip_assignment_specs[]?.management_port_subnets[]? |
        .prefix_length as $prefix | .ip_addresses[]? + "/" + ($prefix | tostring)],
      [.management_interface.ip_assignment_specs[]?.default_gateway[]?],.vm_deployment_config.datastore_id]'
  show 'VNA Appliances' $'APPLIANCE\tCOMPUTE-MANAGER\tCOMPUTE-CLUSTER\tMANAGEMENT-PORT-GROUP' \
    '.config | [name,.vm_deployment_config.compute_manager_id,
      .vm_deployment_config.cluster_or_resource_pool_id,.management_interface.network_id]'
  printf '\nRealized placement\n' 
  show 'VNA Appliance State' $'APPLIANCE\tREALIZED-IP/PREFIX\tHOST\tFORM-FACTOR\tREALIZATION\tMAINTENANCE' \
    '[.owner,[.config.management_interface_state.realized_ips[]? | "\(.ip)/\(.prefix_length)"],
      .config.virtual_network_appliance_state.vm_placement_state.host_moref,
      .config.virtual_network_appliance_state.vm_placement_state.form_factor,
      .config.virtual_network_appliance_state.configuration_state.consolidated_status,
      .config.virtual_network_appliance_state.maintenance_mode_state]'
  printf '\nAllocated services\n'
  show 'VNA Allocation' $'CLUSTER\tAPPLIANCE\tHA-ROLE\tSERVICE' \
    '.owner as $owner | .config.members[]? | (.display_name // (.appliance_path | short)) as $member |
      .allocated_services[]? | [$owner,$member,.high_availability_status,
      (.service_reference.target_display_name // (.service_reference.path | short))]'
  printf '\nAllocation capacity\n'
  show 'VNA Allocation' $'CLUSTER\tAPPLIANCE\tPOOL\tUSED-PERCENT\tAVAILABLE-CREDITS' \
    '.owner as $owner | .config.members[]? | (.display_name // (.appliance_path | short)) as $member |
      .allocation_pools[]?.sub_pools[]? | [$owner,$member,.sub_pool_type,.usage_percentage,.remaining_credit_number]'

  section '4. CLASSIC EDGE CLUSTERS AND TRANSPORT NODES'
  show 'Edge Clusters' $'EDGE-CLUSTER\tMEMBERS\tTRANSPORT-NODE-IDs' \
    '.config | [name,(.members | length),[.members[]?.transport_node_id]]'
  show 'Edge Nodes' $'CLUSTER\tNODE\tMAINTENANCE\tHOST-SWITCHES\tFAILURE-DOMAIN' \
    '[.owner,.config.display_name,.config.maintenance_mode,(.config.host_switch_spec.host_switches | length),.config.failure_domain_id]'
  show 'Edge Node State' $'NODE\tDEPLOYMENT-STATE' \
    '[.owner,.config.node_deployment_state.state]'

  section '5. TIER-0 GATEWAYS, INTERFACES, AND ROUTES'
  show 'Tier-0 Gateways' $'TIER-0\tHA-MODE\tFAILOVER\tFIREWALL-DISABLED\tTRANSIT-CIDRs' \
    '.config | [name,.ha_mode,.failover_mode,.disable_firewall,.transit_subnets]'
  show 'Tier-0 Locale Services' $'GATEWAY\tLOCALE-SERVICE\tEDGE-CLUSTER\tHA-VIP-CONFIGURATION' \
    '[.owner,.config.id,(.config.edge_cluster_path | short),
      [.config.ha_vip_configs[]? | .vip_subnets[]? | .prefix_len as $prefix | .ip_addresses[]? + "/" + ($prefix | tostring)]]'
  show 'Tier-0 Interfaces' $'GATEWAY / LOCALE\tINTERFACE\tTYPE\tIPs/PREFIX\tSEGMENT\tEDGE' \
    '[.owner,.config.display_name,.config.type,
      [.config.subnets[]? | .prefix_len as $prefix | .ip_addresses[]? + "/" + ($prefix | tostring)],
      (.config.segment_path | short),(.config.edge_path | short)]'
  show 'Tier-0 Routes' $'GATEWAY\tROUTE\tDESTINATION\tNEXT-HOPS\tADMIN-DISTANCES' \
    '[.owner,.config.display_name,.config.network,[.config.next_hops[]?.ip_address],[.config.next_hops[]?.admin_distance]]'

  printf '\nTier-0 BGP configuration and peers\n'
  show 'Tier-0 BGP' $'TIER-0 / LOCALE\tENABLED\tLOCAL-AS\tECMP\tINTER-SR-IBGP\tMULTIPATH-RELAX\tGR-MODE\tEBGP-DISTANCE\tIBGP-DISTANCE' \
    '[.owner,.config.enabled,.config.local_as_num,.config.ecmp,.config.inter_sr_ibgp,
      .config.multipath_relax,.config.graceful_restart_config.mode,.config.ebgp_admin_distance,.config.ibgp_admin_distance]'
  show 'Tier-0 BGP Neighbors' $'TIER-0 / LOCALE\tNEIGHBOR\tPEER-IP\tREMOTE-AS\tENABLED\tSOURCE-IPs\tHOLD-s\tKEEPALIVE-s\tMAX-HOPS\tBFD\tBFD-ms\tBFD-MULTIPLIER' \
    '[.owner,.config.display_name,.config.neighbor_address,.config.remote_as_num,.config.enabled,
      .config.source_addresses,.config.hold_down_time,.config.keep_alive_time,.config.maximum_hop_limit,
      .config.bfd.enabled,.config.bfd.interval,.config.bfd.multiple]'
  show 'Tier-0 BGP Status' $'TIER-0 / LOCALE\tEDGE\tSOURCE-IP\tPEER-IP\tREMOTE-AS\tSESSION-STATE\tPREFIXES-IN\tPREFIXES-OUT\tUPTIME-s' \
    '[.owner,(.config.edge_path | short),.config.source_address,.config.neighbor_address,
      .config.remote_as_number,(.config.connection_state // .config.connection_status),
      .config.total_in_prefix_count,.config.total_out_prefix_count,.config.time_since_established]'

  section '6. SEGMENTS'
  show Segments $'SEGMENT\tTYPE\tVLANs\tTRANSPORT-ZONE\tGATEWAY-CIDRs\tCONNECTIVITY' \
    '.config | [name,.type,.vlan_ids,(.transport_zone_path | short),[.subnets[]?.gateway_address],(.connectivity_path | short)]'

  section '7. EXTERNAL NETWORK CONNECTIONS'
  show 'External Connections' $'CONNECTION\tTYPE\tVLAN\tGATEWAYS\tUPSTREAM-TIER0\tREMOTE-NETWORKS\tSUBNET-EXTENSION' \
    '.config | [name,.resource_type,.vlan_id,.gateway_addresses,(.tier0_path | short),.inbound_remote_networks,.subnet_extension_connection]'

  section '8. IP ADDRESS BLOCKS'
  show 'IP Blocks' $'SCOPE\tIP-BLOCK\tVISIBILITY\tCIDRs\tRANGES\tEXCLUDED-IPs' \
    '[.owner,.config.display_name,.config.visibility,(.config.cidrs // [.config.cidr]),
      [.config.ranges[]? | "\(.start)-\(.end)"],[.config.excluded_ips[]? | "\(.start)-\(.end)"]]'

  section '9. VPC CONNECTIVITY AND SERVICE PROFILES'
  show 'Connectivity Profiles' $'PROJECT\tPROFILE\tTRANSIT-GATEWAY\tEXTERNAL-BLOCKS\tPRIVATE-TGW-BLOCKS\tSERVICE-GATEWAY\tDEFAULT-SNAT' \
    '[.owner,.config.display_name,(.config.transit_gateway_path | short),(.config.external_ip_blocks | short),
      (.config.private_tgw_ip_blocks | short),.config.service_gateway.enable,.config.service_gateway.nat_config.enable_default_snat]'
  show 'Connectivity Profiles' $'PROFILE\tVNA-CLUSTERS\tDEFAULT-SNAT-BLOCK' \
    '.config | [name,(.service_gateway.edge_cluster_paths | short),
      (.service_gateway.nat_config.auto_snat_ip_block | short)]'
  show 'Service Profiles'  $'PROJECT\tPROFILE\tSERVICE-CIDRs\tDISTRIBUTED-DHCP\tLEASE-SECONDS' \
    '[.owner,.config.display_name,.config.service_subnet_cidrs,
      .config.dhcp_config.dhcp_server_config.advanced_config.is_distributed_dhcp,.config.dhcp_config.dhcp_server_config.lease_time]'

  section '10. TRANSIT GATEWAYS AND ATTACHMENTS'
  show 'Transit Gateways' $'PROJECT\tGATEWAY\tTRANSIT-CIDRs\tEXTERNAL-SIGNALING\tSPAN' \
    '[.owner,.config.display_name,.config.transit_subnets,.config.external_ip_signaling_mode,(.config.span.span_path | short)]'
  show 'Transit Gateways Attachments' $'GATEWAY\tATTACHMENT\tEXTERNAL-CONNECTION\tREVERSE-PATH-FILTER' \
    '[.owner,.config.display_name,(.config.connection_path | short),.config.urpf_mode]'
  show 'TGW Centralized Configuration' $'GATEWAY\tCONFIGURATION\tHA-MODE\tAPPLIANCE-CLUSTERS' \
    '[.owner,.config.display_name,.config.ha_mode,(.config.edge_cluster_paths | short)]'

  section '11. VIRTUAL PRIVATE CLOUDS'
  show VPCs $'PROJECT\tVPC\tPRIVATE-CIDRs\tSERVICE-PROFILE\tAUTO-SNAT-OVERRIDE' \
    '[.owner,.config.display_name,.config.private_ips,(.config.vpc_service_profile | short),.config.service_gateway.auto_snat]'
  show 'VPCs Attachments' $'VPC\tATTACHMENT\tCONNECTIVITY-PROFILE' \
    '[.owner,.config.display_name,(.config.vpc_connectivity_profile | short)]'
  show 'VPCs State|Transit Gateways State' $'OBJECT\tNETWORK-STACK\tAPPLIANCE\tHA-ROLE\tSERVICE-IP/PREFIX' \
    '.owner as $owner | .config | .network_stack as $stack | .per_node_status[]? |
      [$owner,$stack,(.edge_path | short),.high_availability_status,.service_instance_status.service_interface_ip]'

  section '12. VPC SUBNETS AND REALIZED ADDRESSES'
  show Subnets $'VPC\tSUBNET\tACCESS\tCIDRs\tDHCP-MODE\tCONNECTIVITY' \
    '[.owner,.config.display_name,.config.access_mode,.config.ip_addresses,
      .config.subnet_dhcp_config.mode,.config.advanced_config.connectivity_state]'
  show 'Subnet Addresses' $'SUBNET\tSTATUS\tNETWORK\tGATEWAY\tDHCP-SERVER\tDHCP-RANGE\tSTATIC-RANGE' \
    '.owner as $owner | .config | .status as $status | .results[]? |
      [$owner,$status,.network_address,.gateway_address,.dhcp_server_address,.dhcp_ranges,.static_ip_pool_range]'

  section '13. SUBNET PORTS AND IP ALLOCATIONS'
  show 'Subnet ports' $'SUBNET\tPORT\tADMIN-STATE\tATTACHMENT-TYPE' \
    '[.owner,.config.display_name,.config.admin_state,.config.attachment.type]'
  show 'IP Allocations' $'VPC\tALLOCATION\tIPs / CIDRs\tVISIBILITY\tIP-BLOCK' \
    '[.owner,.config.display_name,(.config.allocation_ips // .config.allocation_ip),.config.ip_address_block_visibility,(.config.ip_block | short)]'

  section '14. NAT RULES AND CONFIGURED STATIC ROUTES'
  show 'NAT Rules' $'SCOPE / SECTION\tRULE\tACTION\tSOURCE\tDESTINATION\tTRANSLATED\tPORTS\tENABLED\tPRIORITY' \
    '[.owner,.config.display_name,.config.action,(.config.source_network // "ANY"),
      (.config.destination_network // "ANY"),.config.translated_network,.config.translated_ports,.config.enabled,.config.sequence_number]'
  show 'Static Routes' $'SCOPE\tROUTE\tDESTINATION\tNEXT-HOPS\tADMIN-DISTANCES' \
    '[.owner,.config.display_name,.config.network,[.config.next_hops[]?.ip_address],[.config.next_hops[]?.admin_distance]]'

  section '15. LOAD BALANCERS, LISTENERS, AND BACKENDS'
  show vpc-lbs $'VPC\tLB-SERVICE\tSIZE\tENABLED' \
    '[.owner,.config.display_name,.config.size,.config.enabled]'
  show vpc-lb-virtual-servers $'VPC\tVIRTUAL-SERVER\tVIP\tPORTS\tENABLED\tPOOL' \
    '[.owner,.config.display_name,.config.ip_address,.config.ports,.config.enabled,(.config.pool_path | short)]'
  show vpc-lb-pools $'VPC\tPOOL\tALGORITHM\tSNAT-MODE\tBACKEND-IP:PORT\tADMIN-STATES' \
    '[.owner,.config.display_name,.config.algorithm,.config.snat_translation.type,
      [.config.members[]? | "\(.ip_address):\(.port)"],[.config.members[]?.admin_state]]'

  section '16. FIREWALL AND CONNECTIVITY POLICIES'
  show 'Gateway Policies Rules|Security Policies Rules' $'SCOPE / POLICY\tRULE\tACTION\tDIRECTION\tSOURCES\tDESTINATIONS\tSERVICES\tDISABLED' \
    '[.owner,.config.display_name,.config.action,.config.direction,
      (.config.source_groups | short),(.config.destination_groups | short),(.config.services | short),.config.disabled]'
  show 'TGW Connectivity Policies' $'GATEWAY\tPOLICY\tCONNECTIVITY-SCOPE\tGROUP' \
    '[.owner,.config.display_name,.config.connectivity_scope,(.config.group | short)]'

  section '17. VPN CONFIGURATION'
  show 'VPN Services' $'GATEWAY\tVPN-SERVICE\tENABLED' \
    '[.owner,.config.display_name,.config.enabled]'
  show 'VPN Endpoints' $'SCOPE\tENDPOINT\tLOCAL-ADDRESS' \
    '[.owner,.config.display_name,.config.local_address]'
  show 'VPN Sessions' $'SCOPE\tSESSION\tPEER-ADDRESS\tENABLED' \
    '[.owner,.config.display_name,.config.peer_address,.config.enabled]'

  section '18. COLLECTION SUMMARY'
  jq -r '["OBJECT-TYPE","COLLECTED"],
    (.objects | group_by(.category)[] | [.[0].category,length]) | @tsv' "$INVENTORY_FILE" | column -t -s $'\t'
  printf 'Additional profiles, subnet settings, and full collected fields are in the JSON inventory.\n'

  section '19. MISSING NETWORK OBJECTS'
  jq -r '["OBJECT-TYPE","EMPTY-SCOPES"],
    ([.collections[] | select(.state == "NOT CONFIGURED")] | group_by(.category)[] |
      [.[0].category,length]) | @tsv' "$INVENTORY_FILE" | column -t -s $'\t'
  printf 'These counts describe successful empty API lists, not failed reads.\n'
  printf 'The JSON inventory identifies every empty scope; absence alone is not a deployment failure.\n'

  section '20. REALIZATION AND HEALTH ISSUES'
  health_rows=$(jq -r '
    (.objects[] | .category as $category | .owner as $owner | .config | paths(scalars) as $p |
      getpath($p) as $value |
      select((($p[-1] | tostring | test("^(failure_message|error_message|failure_code|error_code)$")) and
        $value != "" and $value != 0 and $value != null) or
        (($p[-1] | tostring | test("^(status|state|consolidated_status)$")) and
          ($value | tostring | test("^(DOWN|ERROR|FAILED|FAILURE|DEGRADED|OUT_OF_SYNC|PARTIALLY_SUCCESSFUL)$")))) |
      [$category,$owner,($p | map(tostring) | join(".")),$value]) | @tsv' "$INVENTORY_FILE")
  if [[ -n "$health_rows" ]]; then
    { printf 'OBJECT-TYPE\tSCOPE\tFIELD\tVALUE\n'; printf '%s\n' "$health_rows"; } | column -t -s $'\t'
  else
    printf 'No failure or degraded state was found in the collected health fields.\n'
  fi
}

# Produce the same header, bordered sections, dated filename, and saved output
# Collect live data and print the report with its final status.
generate_report() {
  local status=0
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
  collect_inventory
  render_report
  section 'REPORT STATUS'
  # Check the returned JSON before using its data.
  if jq -e 'any(.issues[]; .state == "READ FAILED")' "$INVENTORY_FILE" >/dev/null; then
    printf 'Incomplete: one or more API reads failed. Details below.\n'
    status=1
  elif jq -e '.issues | length > 0' "$INVENTORY_FILE" >/dev/null; then
    printf 'Completed with coverage limitations. Details below.\n'
    status=0
  else
    printf 'Completed.\n'
    status=0
  fi
  # Check the returned JSON before using its data.
  if jq -e '.issues | length > 0' "$INVENTORY_FILE" >/dev/null; then
    jq -r '["STATE","API","DETAIL"],(.issues[] | [.state,.path,.detail]) | @tsv' \
      "$INVENTORY_FILE" | column -t -s $'\t'
  fi
  printf '\nNetwork inventory: %s\n' "$INVENTORY_OUTPUT_FILE"
  return "$status"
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
  local tool setting

  # Process each discovered object in this collection.
  for tool in curl jq column tee; do
    command -v "$tool" >/dev/null 2>&1 || { printf 'ERROR: %s is required.\n' "$tool" >&2; exit 1; }
  done
  # Process each value in the discovered collection.
  for setting in NSX_MANAGER NSX_USER NSX_PASS; do
    [[ -n "${!setting}" ]] || { printf 'ERROR: Set %s at the top of this script.\n' "$setting" >&2; exit 1; }
  done
  NSX_AUTHORITY="${NSX_MANAGER#https://}"
  # Process all returned records or continuation pages.
  while [[ "$NSX_AUTHORITY" == */ ]]; do NSX_AUTHORITY="${NSX_AUTHORITY%/}"; done
  # Handle the supported argument or address forms.
  case "$NSX_AUTHORITY" in
    ''|*/*|*\?*|*\#*|*@*|*[[:space:]]*) printf 'ERROR: NSX_MANAGER must be a hostname or HTTPS origin.\n' >&2; exit 1 ;;
  esac
  [[ "$API_INSECURE_TLS" == true || "$API_INSECURE_TLS" == false ]] || { printf 'ERROR: Invalid TLS setting.\n' >&2; exit 1; }
  # Check that API timeouts are positive numbers.
  for setting in "$API_CONNECT_TIMEOUT_SECONDS" "$API_MAX_TIME_SECONDS"; do
    [[ "$setting" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: Timeouts must be positive integer seconds.\n' >&2; exit 1; }
  done
  NSX_BASE_URL="https://$NSX_AUTHORITY"
  CURL_OPTIONS=(--silent --show-error --connect-timeout "$API_CONNECT_TIMEOUT_SECONDS" --max-time "$API_MAX_TIME_SECONDS")
  [[ "$API_INSECURE_TLS" == false ]] || CURL_OPTIONS+=(--insecure)
  # Stop before producing output if NSX login or connectivity is unavailable.
  check_nsx_access || exit 1
  mkdir -p "$OUTPUT_DIR"
  WORK_DIR=$(mktemp -d)
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  OBJECTS="$WORK_DIR/objects.jsonl"
  COLLECTIONS="$WORK_DIR/collections.jsonl"
  ISSUES="$WORK_DIR/issues.jsonl"
  : > "$OBJECTS"
  : > "$COLLECTIONS"
  : > "$ISSUES"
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
  # Publish normal filenames only after collection and transcript writing succeed.
  generate_report 2>&1 | tee "$PARTIAL_FILE"
  mv "$INVENTORY_FILE" "$INVENTORY_OUTPUT_FILE"
  mv "$PARTIAL_FILE" "$OUTPUT_FILE"
}

# Run only when invoked directly, so sourcing does not start API collection.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
