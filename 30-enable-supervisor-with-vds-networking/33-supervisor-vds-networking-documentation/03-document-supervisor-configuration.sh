#!/usr/bin/env bash
#-------------+------------------------------------------------------------------------------+
# Script Name | 03-document-supervisor-configuration.sh                                      |
# Updated     | 2026-12-03                                                                   |
# Version     | 2.21                                                                         |
# VCF Version | 9.1.1.0-545627-2026-09                                                       |
# Description | Document Supervisors, namespaces, and their NSX VPC networks.                |
#-------------+------------------------------------------------------------------------------+

#-------------+------------------------------------------------------------------------------+
# Requirement | Details                                                                      |
#-------------+------------------------------------------------------------------------------+
# Runtime     | Bash 3.2+ on macOS or Unix.                                                  |
# Tools       | curl, jq 1.6+, column, tee, fold, sort, openssl, and Unix utilities.         |
# Access      | vCenter Supervisor and namespace read access, and NSX inventory read access. |
# Output      | Write access to output-YYYY-MM-DD beside this script.                        |
#-------------+------------------------------------------------------------------------------+

# Stop on command and pipeline failures.
set -euo pipefail

# Restrict generated files to the current user.
umask 077

# Connection settings for this environment.
NSX_MANAGER=mgmt-nsx.platformlab.vcf
NSX_USER=admin
NSX_PASS='XXXXXXXXXXXXXXXX'

VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'

API_INSECURE_TLS=true
API_CONNECT_TIMEOUT_SECONDS=15
API_MAX_TIME_SECONDS=120

# Resolve paths relative to this script.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Output paths use the local date and time captured at script startup.
RUN_TIMESTAMP=$(date +%Y-%m-%d-%H-%M-%S)
REPORT_GENERATED_AT=$(date -u '+%Y-%m-%d %H:%M:%S GMT')
OUTPUT_DIR="$SCRIPT_DIR/output-${RUN_TIMESTAMP:0:10}"
OUTPUT_FILE="$OUTPUT_DIR/03-supervisor-configuration-report-$RUN_TIMESTAMP.txt"
PARTIAL_FILE="$OUTPUT_FILE.partial"

# Bound each initial API access request to 15 seconds.
NSX_PREFLIGHT_TIMEOUT_SECONDS="15"
VC_PREFLIGHT_TIMEOUT_SECONDS="15"

# Runtime state.
VC_BASE_URL=""
VC_SESSION=""
WORK_DIR=""

# Check that a required command is available.
require_bin() {
  command -v "$1" >/dev/null 2>&1 || { echo "ERROR: '$1' is required." >&2; exit 1; }
}
# Encode an object identifier for an API URL.
uri_encode() {
  jq -rn --arg value "$1" '$value | @uri'
}

# Normalize and check the configured vCenter address.
normalize_vcenter_url() {
  local authority="${VCENTER#https://}"
  # Process all returned records or continuation pages.
  while [[ "$authority" == */ ]]; do authority="${authority%/}"; done
  # Handle the supported argument or address forms.
  case "$authority" in
    ''|*/*|*\?*|*\#*|*@*|*[[:space:]]*) echo 'ERROR: VCENTER must be a hostname or HTTPS origin.' >&2; return 1 ;;
  esac
  VC_BASE_URL="https://${authority}"
}

# Send an authenticated vCenter request and check the response.
vc_request() {
  local method="$1" endpoint="$2" response status body
  local tls_args=() auth_args=()
  [[ "$API_INSECURE_TLS" == true ]] && tls_args=(--insecure)
  if [[ "$method" == POST ]]; then
    auth_args=(--user "${VC_USER}:${VC_PASS}")
  else
    auth_args=(-H "vmware-api-session-id: ${VC_SESSION}")
  fi
  # Send the documented vCenter request using bounded timeouts and the configured TLS policy.
  response=$(curl --silent --show-error --request "$method" --write-out $'\n%{http_code}' \
    --connect-timeout "$API_CONNECT_TIMEOUT_SECONDS" --max-time "$API_MAX_TIME_SECONDS" \
    "${tls_args[@]}" "${auth_args[@]}" -H 'Accept: application/json' "${VC_BASE_URL}${endpoint}") || {
    echo "ERROR: ${method} ${endpoint} failed; report is incomplete." >&2; return 1;
  }
  status="${response##*$'\n'}"; body="${response%$'\n'*}"
  [[ "$status" == 2?? ]] || { echo "ERROR: ${method} ${endpoint} returned HTTP ${status}." >&2; return 1; }
  [[ "$method" == DELETE ]] && return 0
  printf '%s' "$body" | jq -e 'type != "null"' >/dev/null || {
    echo "ERROR: ${method} ${endpoint} returned invalid JSON." >&2; return 1;
  }
  printf '%s\n' "$body"
}

# Release temporary resources and preserve the report exit status.
cleanup() {
  local result=$?
  # Release the authenticated session when one was created.
  if [[ -n "${VC_SESSION:-}" ]]; then
    # DELETE /api/session: release the reporting session, including after a failure.
    vc_request DELETE /api/session >/dev/null || echo 'WARNING: Could not close the vCenter session.' >&2
  fi
  [[ -z "${WORK_DIR:-}" ]] || rm -rf "$WORK_DIR"
  if [[ "$result" != 0 && -f "${PARTIAL_FILE:-}" ]]; then
    printf 'Incomplete report. Partial output: %s\n' "$PARTIAL_FILE" >&2
  fi
  return "$result"
}

# Read an API object and check the response.
get_json() {
  local endpoint="$1" target="$2" shape="${3:-object}" check='true'
  vc_request GET "$endpoint" > "$WORK_DIR/$target.json" || return 1
  jq -e --arg shape "$shape" 'type == $shape' "$WORK_DIR/$target.json" >/dev/null || {
    echo "ERROR: GET ${endpoint} returned an unexpected response shape." >&2; return 1;
  }
  # Handle the supported argument or address forms.
  case "$target" in
    supervisors) check='.items | type == "array" and all(.[]; (.supervisor | type == "string" and length > 0))' ;;
    namespaces) check='all(.[]; (.namespace | type == "string" and length > 0))' ;;
    enabled_clusters) check='all(.[]; (.cluster | type == "string" and length > 0))' ;;
    s-*-zones) check='.zones | type == "array" and all(.[]; (.zone | type == "string" and length > 0))' ;;
    s-*-services) check='.supervisor_services | type == "array" and all(.[]; (.supervisor_service | type == "string" and length > 0))' ;;
  esac
  jq -e "$check" "$WORK_DIR/$target.json" >/dev/null || {
    echo "ERROR: GET ${endpoint} returned an invalid collection." >&2; return 1;
  }
}

# Collect the vCenter inventories used by the report.
collect_configuration() {

  # GET /api/vcenter/namespace-management/supervisors/summaries: discover every Supervisor.
  get_json /api/vcenter/namespace-management/supervisors/summaries supervisors
  jq -e '.items | type == "array"' "$WORK_DIR/supervisors.json" >/dev/null
  # GET /api/vcenter/cluster: resolve backing cluster identifiers to names.
  get_json /api/vcenter/cluster clusters array
  # GET /api/vcenter/network: resolve management port groups to names.
  get_json /api/vcenter/network networks array
  # GET /api/vcenter/storage/policies: resolve storage policy identifiers to names.
  get_json /api/vcenter/storage/policies policies array
  # GET /api/vcenter/namespaces/instances/v2: discover namespaces by Supervisor UUID.
  get_json /api/vcenter/namespaces/instances/v2 namespaces array
  # GET /api/vcenter/namespace-management/clusters: discover enabled backing clusters.
  get_json /api/vcenter/namespace-management/clusters enabled_clusters array
  # Resolve datastore and datacenter names for live placement reporting.
  get_json /api/vcenter/datastore datastores array
  get_json /api/vcenter/datacenter datacenters array
  # Query cluster membership separately for each datacenter.
  local dc dc_index=0
  : > "$WORK_DIR/datacenter-clusters.jsonl"
  while IFS= read -r dc; do
    get_json "/api/vcenter/cluster?datacenters=$(uri_encode "$dc")" "dc-$dc_index-clusters" array
    jq --arg dc "$dc" '.[] | {datacenter:$dc,cluster:.cluster,name:.name}' \
      "$WORK_DIR/dc-$dc_index-clusters.json" >> "$WORK_DIR/datacenter-clusters.jsonl"
    dc_index=$((dc_index+1))
  done < <(jq -r '.[].datacenter' "$WORK_DIR/datacenters.json")
  collect_clusters
  # Read backup metadata once; an empty array means no archives were returned.
  get_json /api/vcenter/namespace-management/supervisors/recovery/backup/archives backups array
  collect_supervisors
  collect_namespaces
}

# Resolve discovered clusters and their placement.
collect_clusters() {
  local n=0 cid encoded
  n=0
  # Process all returned records or continuation pages.
  while IFS= read -r cid; do
    [[ -n "$cid" ]] || continue
    encoded=$(uri_encode "$cid")
    # GET /api/vcenter/namespace-management/clusters/{cluster}: collect network, DNS, NTP and storage configuration.
    get_json "/api/vcenter/namespace-management/clusters/$encoded" "cluster-$n"
    jq --arg id "$cid" --slurpfile names "$WORK_DIR/clusters.json" \
      '{id:$id, name:([$names[0][] | select(.cluster==$id) | .name][0] // $id), config:.}' \
      "$WORK_DIR/cluster-$n.json" > "$WORK_DIR/cluster-record-$n.json"
    n=$((n+1))
  done < <(jq -r '.[].cluster' "$WORK_DIR/enabled_clusters.json")
  # Check the returned JSON before using its data.
  if (( n )); then jq -s '.' "$WORK_DIR"/cluster-record-*.json > "$WORK_DIR/cluster_details.json"; else echo '[]' > "$WORK_DIR/cluster_details.json"; fi
}

# Collect each Supervisor and its associated services.
collect_supervisors() {
  local sid encoded index=0 zone zi service si base
  # Process all returned records or continuation pages.
  while IFS= read -r sid; do
    [[ -n "$sid" ]] || continue
    encoded=$(uri_encode "$sid")
    base="/api/vcenter/namespace-management/supervisors/$encoded"
    # GET /api/vcenter/namespace-management/software/supervisors/upgrades/{supervisor}: collect software version and upgrade state.
    get_json "/api/vcenter/namespace-management/software/supervisors/upgrades/$encoded" "s-$index-version"
    # Read observed conditions and validate certificate and capability collections.
    get_json "$base/conditions" "s-$index-conditions" array
    get_json "$base/certificates" "s-$index-certificates"
    jq -e '.certificates | type == "array" and all(.[]; (.endpoint|type=="string") and (.tls_endpoint_certificate|type=="string"))' "$WORK_DIR/s-$index-certificates.json" >/dev/null || { printf 'ERROR: Invalid Supervisor certificate inventory.\n' >&2; return 1; }
    get_json "$base/capabilities" "s-$index-capabilities"
    jq -e '.capabilities | type == "array" and all(.[]; (.name|type=="string") and (.status|type=="string"))' "$WORK_DIR/s-$index-capabilities.json" >/dev/null || { printf 'ERROR: Invalid Supervisor capabilities inventory.\n' >&2; return 1; }
    # GET .../control-plane/settings: collect control-plane VM size and count.
    get_json "$base/control-plane/settings" "s-$index-control"
    # GET .../control-plane/networks/settings: collect management networks, DNS, NTP and floating IP.
    get_json "$base/control-plane/networks/settings" "s-$index-network"
    # GET .../control-plane/storage/policies: collect the default control-plane storage policy.
    get_json "$base/control-plane/storage/policies" "s-$index-storage"
    # GET .../workloads/networks/settings: collect workload networking settings.
    get_json "$base/workloads/networks/settings" "s-$index-workload"
    # GET .../zones/bindings: identify Supervisor zones and their configuration state.
    get_json "$base/zones/bindings" "s-$index-zones"
    # Query API certificate DNS names from the current Supervisor API.
    get_json "$base/workloads/kube-api-server-settings" "s-$index-api-settings"
    zi=0
    # Process all returned records or continuation pages.
    while IFS= read -r zone; do
      [[ -n "$zone" ]] || continue
      # GET /api/vcenter/consumption-domains/zones/cluster/{zone}/associations: map each zone to its backing clusters.
      get_json "/api/vcenter/consumption-domains/zones/cluster/$(uri_encode "$zone")/associations" "s-$index-zone-$zi" array
      # Query the zone description.
      get_json "/api/vcenter/consumption-domains/zones/$(uri_encode "$zone")" "s-$index-zone-info-$zi"
      jq --slurpfile info "$WORK_DIR/s-$index-zone-info-$zi.json" --arg zone "$zone" '{zone:$zone,description:$info[0].description,associations:.}' "$WORK_DIR/s-$index-zone-$zi.json" > "$WORK_DIR/s-$index-zone-record-$zi.json"
      zi=$((zi+1))
    done < <(jq -r '.zones[].zone' "$WORK_DIR/s-$index-zones.json")
    # Check the returned JSON before using its data.
    if (( zi )); then jq -s '.' "$WORK_DIR"/s-$index-zone-record-*.json > "$WORK_DIR/s-$index-associations.json"; else echo '[]' > "$WORK_DIR/s-$index-associations.json"; fi
    # GET .../supervisor-services: discover the services installed on this Supervisor.
    get_json "$base/supervisor-services" "s-$index-services"
    si=0
    # Process all returned records or continuation pages.
    while IFS= read -r service; do
      [[ -n "$service" ]] || continue
      # GET .../supervisor-services/{service}: collect installed service version, namespace and status.
      get_json "$base/supervisor-services/$(uri_encode "$service")" "s-$index-service-$si"
      jq --arg id "$service" '. + {id:$id} | del(.yaml_service_config)' "$WORK_DIR/s-$index-service-$si.json" > "$WORK_DIR/s-$index-service-record-$si.json"
      si=$((si+1))
    done < <(jq -r '.supervisor_services[].supervisor_service' "$WORK_DIR/s-$index-services.json")
    # Check the returned JSON before using its data.
    if (( si )); then jq -s '.' "$WORK_DIR"/s-$index-service-record-*.json > "$WORK_DIR/s-$index-service_details.json"; else echo '[]' > "$WORK_DIR/s-$index-service_details.json"; fi
    jq -n --arg id "$sid" --slurpfile summaries "$WORK_DIR/supervisors.json" \
      --slurpfile version "$WORK_DIR/s-$index-version.json" --slurpfile control "$WORK_DIR/s-$index-control.json" --slurpfile network "$WORK_DIR/s-$index-network.json" \
      --slurpfile storage "$WORK_DIR/s-$index-storage.json" --slurpfile workload "$WORK_DIR/s-$index-workload.json" \
      --slurpfile zones "$WORK_DIR/s-$index-zones.json" --slurpfile associations "$WORK_DIR/s-$index-associations.json" \
      --slurpfile api "$WORK_DIR/s-$index-api-settings.json" \
      --slurpfile services "$WORK_DIR/s-$index-service_details.json" \
      '{id:$id, summary:([$summaries[0].items[] | select(.supervisor==$id) | .info][0]),
        version:$version[0],control:$control[0],network:$network[0],storage:$storage[0],workload:$workload[0],
        api:$api[0],zones:$zones[0],associations:$associations[0],services:$services[0]}' > "$WORK_DIR/supervisor-record-$index.json"
    index=$((index+1))
  done < <(jq -r '.items | sort_by(.info.name // .supervisor, .supervisor) | .[].supervisor' "$WORK_DIR/supervisors.json")
  # Check the returned JSON before using its data.
  if (( index )); then jq -s 'sort_by(.summary.name // .id, .id)' "$WORK_DIR"/supervisor-record-*.json > "$WORK_DIR/supervisor_details.json"; else echo '[]' > "$WORK_DIR/supervisor_details.json"; fi
}

# Read configuration for each discovered namespace.
collect_namespaces() {
  local n=0 ns
  n=0
  # Process all returned records or continuation pages.
  while IFS= read -r ns; do
    [[ -n "$ns" ]] || continue
    # GET /api/vcenter/namespaces/instances/v2/{namespace}: collect namespace networking, storage, permissions and resource limits.
    get_json "/api/vcenter/namespaces/instances/v2/$(uri_encode "$ns")" "namespace-$n"
    jq --arg name "$ns" '. + {name:$name}' "$WORK_DIR/namespace-$n.json" > "$WORK_DIR/namespace-record-$n.json"
    n=$((n+1))
  done < <(jq -r '.[].namespace' "$WORK_DIR/namespaces.json")
  # Check the returned JSON before using its data.
  if (( n )); then jq -s '.' "$WORK_DIR"/namespace-record-*.json > "$WORK_DIR/namespace_details.json"; else echo '[]' > "$WORK_DIR/namespace_details.json"; fi
}

# Print a scoped heading within a 91-character border.
section() {
  local border='+-----------------------------------------------------------------------------------------+' line
  printf '\n%s\n' "$border"
  # Process all returned records or continuation pages.
  while IFS= read -r line; do printf '| %-87s |\n' "$line"; done < <(printf '%s\n' "$1" | fold -s -w 87)
  printf '%s\n' "$border"
}

# Print inventory counts and placement summaries.
render_summary() {
  section 'SUPERVISOR SUMMARY'
  jq -r '["INDEX","SUPERVISOR","CONFIGURATION","KUBERNETES","API ENDPOINT"],
    (to_entries[] | [(.key+1), (.value.summary.name // .value.id),
      .value.summary.config_status, .value.summary.kubernetes_status,
      (.value.summary.APIEndpoint // .value.summary.apiendpoint)] |
      map(if . == null or . == "" then "<none>" else . end)) | @tsv' \
    "$WORK_DIR/supervisor_details.json" | column -t -s $'\t'
  # Check the returned JSON before using its data.
  if [[ $(jq length "$WORK_DIR/supervisor_details.json") == 0 ]]; then
    printf 'No Supervisors found. Advice: verify Supervisor enablement and account visibility.\n'
  fi
}

# Render the collected configuration as readable report sections.
render_report() {
  local line
  jq -nr --slurpfile supervisors "$WORK_DIR/supervisor_details.json" \
    --slurpfile clusters "$WORK_DIR/cluster_details.json" --slurpfile networks "$WORK_DIR/networks.json" \
    --slurpfile policies "$WORK_DIR/policies.json" --slurpfile namespaces "$WORK_DIR/namespace_details.json" '
    def textvalue: if . == null then "Not set" elif type == "array" then map(textvalue) | join(", ") else tostring end;
    def field($heading_text; $value):
      if $value == null or $value == "" or $value == [] or $value == {} then empty
      else ($heading_text + (" " * ([28-($heading_text|length),1]|max))) + " : " + ($value|textvalue|gsub("[\\r\\n\\t]";" ")) end;
    def section($heading_text): "\u001e" + $heading_text;
    def policy($id): [$policies[0][] | select(.policy==$id) | .name][0] // $id;
    def network($id): [$networks[0][] | select(.network==$id) | .name][0] // $id;
    def cidr: if type=="object" then "\(.address)/\(.prefix)" else tostring end;
    def message_text: if type=="string" then . elif type=="object" then
      (.default_message // .message // .details // .description // empty) | message_text else empty end;
    def messages: .[]? | . as $m | field((if ($m|type)=="object" then $m.severity // "Message" else "Message" end); message_text);
    def leaves($prefix):
      if type=="object" then to_entries[] | select(.value != null) | .key as $key | .value | leaves($prefix + (if $prefix=="" then "" else " / " end) + ($key|gsub("_";" ")))
      elif type=="array" then if all(.[]; type != "object" and type != "array") then field($prefix; .) else .[] | leaves($prefix) end
      else field($prefix; .) end;
    ($supervisors[0] | to_entries[] | (.key+1|tostring) as $index | .value | . as $s |
      (.summary.name // .id) as $name |
      section($index + ".1 SUPERVISOR OVERVIEW - " + $name),
      field("Supervisor"; $name),
      field("Software version"; .version.current_version), field("Upgrade state"; .version.state),
      field("Last upgraded"; .version.last_upgraded_date), (.version.messages|messages),
      field("Configuration status"; .summary.config_status), field("Kubernetes status"; .summary.kubernetes_status),
      field("API endpoint"; (.summary.APIEndpoint // .summary.apiendpoint)), (.summary.messages|messages),
      section($index + ".2 CONTROL PLANE AND NETWORKING - " + $name),
      field("VM size"; .control.size.identifier), field("VM count"; .control.count),
      field("Storage policy"; policy(.storage.default_policy)),
      field("Management networks"; [.network.network_segments_info.port_groups[]? | network(.)]),
      field("Floating IP"; .network.floating_ip_address),
      field("API certificate DNS names"; if (.api.certificate_dns_names // [] | length) == 0 then "<none>" else .api.certificate_dns_names end),
      (.network | leaves("Management settings")),
      (.workload | leaves("Workload settings")),
      (.network.network_segments_info.dns | leaves("DNS")),
      (.network.network_segments_info.ntp | leaves("NTP")),
      field("Client IP preservation"; (if .workload|has("client_IP_preservation_enabled") then .workload.client_IP_preservation_enabled else .workload.client_ip_preservation_enabled end)),
      section($index + ".3 ZONES AND BACKING CLUSTERS - " + $name),
      (if (.zones.zones|length)==0 then "No zones returned. Advice: verify zone bindings for this Supervisor." else empty end),
      (.zones.zones[]? | .zone as $zone | field("Zone"; .zone),
        field("Zone description"; [$s.associations[] | select(.zone==$zone) | .description | select(. != null and . != "")] | if length == 0 then "<empty>" else . end),
        field("Type / status"; [.type,.status]|map(select(.!=null and .!=""))|join(" / ")),
        field("Backing clusters"; [$s.associations[] | select(.zone==$zone) | .associations[] | . as $id | [$clusters[0][] | select(.id==$id) | .name][0] // $id]),
        field("Marked for removal"; .marked_for_removal), field("Namespaces"; .namespaces), (.resource_allocation|leaves("Allocation")), (.messages|messages)),
      section($index + ".4 INSTALLED SERVICES - " + $name),
      (if (.services|length)==0 then "None installed. Advice: check service provisioning only if Supervisor services are expected." else
        .services[] | field("Service"; .display_name // .id), field("Version / status"; [.current_version // .desired_version,.config_status]|map(select(.!=null))|join(" / ")),
        (if .desired_version != .current_version then field("Desired version"; .desired_version) else empty end),
        field("Namespace"; .service_namespace), (.messages|messages), "" end),
      section($index + ".5 NAMESPACE STORAGE ACCESS - " + $name),
      ([$namespaces[0][] | select(.supervisor==$s.id) | (.storage_specs // [] | sort_by(.policy))] | unique) as $storage_sets |
      (if ($storage_sets|length)==0 then "No namespace storage assignments."
      else $storage_sets | to_entries[] |
        field("Storage set"; (.key+1)),
        (if (.value|length)==0 then "No policies assigned to this set."
         else .value | sort_by(policy(.policy)) | .[] |
           field("Storage policy"; policy(.policy)), field("Limit (MiB)"; .limit) end), "" end),
      section($index + ".6 NAMESPACES - " + $name),
      ([$namespaces[0][] | select(.supervisor==$s.id)] | sort_by(.name) | if length==0 then "None configured. Advice: verify namespace provisioning if workloads are expected." else .[] |
        field("Namespace"; .name), field("Status"; .config_status), field("Description"; .description),
        field("Zones"; [.zones[]? | .zone]), field("Self-service"; .self_service_namespace),
        field("Network provider"; .network_spec.network_provider),
        field("VPC"; .network_spec.vpc_network.vpc | if . then split("/")[-1] else null end),
        field("Private CIDRs"; [.network_spec.vpc_network.vpc_config.private_cidrs[]? | cidr]),
        field("Default subnet prefix"; .network_spec.vpc_network.default_subnet_size),
        field("VPC automatically created"; .network_spec.vpc_network.auto_created),
        (.network_spec.vsphere_network|leaves("vSphere network")),
        field("Storage set"; (.storage_specs // [] | sort_by(.policy)) as $set |
          ($storage_sets | to_entries | map(select(.value == $set))[0].key) + 1),
        (.resource_spec|leaves("Limit")),
        field("VM classes"; .vm_service_spec.vm_classes), (.content_libraries|leaves("Content library")),
        (.access_list[]? | field("Access"; [.domain,.subject,.subject_type,.role]|map(select(.!=null))|join(" / "))),
        (.messages|messages), "" end)
    ),
    (if ($clusters[0]|length)==0 then section("BACKING CLUSTERS"), "No enabled backing clusters returned. Advice: verify Supervisor enablement and inventory visibility." else empty end),
    ($clusters[0][] | section("BACKING CLUSTER CONFIGURATION - " + .name), field("Cluster"; .name), (.config |
      field("Configuration / Kubernetes"; [.config_status,.kubernetes_status]|map(select(.!=null))|join(" / ")),
      field("Network provider"; .network_provider),
      field("Management API endpoint"; .api_server_management_endpoint), field("Workload API endpoint"; .api_server_cluster_endpoint),
      field("Control-plane IPs"; .api_servers),
      field("Management network"; network(.master_management_network.network)),
      field("IP assignment"; .master_management_network.mode),
      field("Management IP start"; .master_management_network.address_range.starting_address),
      field("Management IP count"; .master_management_network.address_range.address_count),
      field("Management subnet mask"; .master_management_network.address_range.subnet_mask),
      field("Management gateway"; .master_management_network.address_range.gateway),
      field("Control-plane DNS"; .master_DNS // .master_dns), field("DNS search domains"; .master_DNS_search_domains // .master_dns_search_domains),
      field("Control-plane NTP"; .master_NTP_servers // .master_ntp_servers), field("Workload DNS"; .worker_DNS // .worker_dns), field("Workload NTP"; .workload_ntp_servers),
      field("Service CIDR"; if .service_cidr then (.service_cidr|cidr) else null end),
      field("NSX project"; (.vpc_network.vpc_config.nsx_project_info.name // .vpc_network.nsx_project)),
      field("VPC connectivity profile"; (.vpc_network.vpc_config.vpc_connectivity_profile_info.name // .vpc_network.vpc_connectivity_profile)),
      field("Default private CIDRs"; [(.vpc_network.vpc_config.default_private_cidrs // .vpc_network.default_private_cidrs // [])[] | select((type != "object") or (.address != "" and .address != null)) | cidr]),
      field("Transit gateway"; .vpc_network.vpc_config.vpc_connectivity_profile_info.transit_gateway.name),
      field("Control-plane storage"; policy(.master_storage_policy)), field("Ephemeral storage"; policy(.ephemeral_storage_policy)),
      field("Image storage"; policy(.image_storage.storage_policy)),
      (.content_libraries|leaves("Content library")), field("Image source"; .supervisor_image_source.source_type),
      field("vSphere Pods enabled"; .vsphere_pods_enabled), field("Supervisor services enabled"; .supervisor_services_enabled),
      field("Image registry"; .default_image_registry.hostname), field("Image repository"; .default_image_repository),
      (.messages|messages), (.kubernetes_status_messages|messages), ""
    )),
    section("COLLECTION SUMMARY"),
    field("Supervisors"; $supervisors[0]|length),
    field("Installed services"; [$supervisors[0][].services[]] | length),
    field("Namespaces"; $namespaces[0]|length),
    "Scope: vCenter Supervisor configuration; use script 02 for VPC internals."' |
  # Process all returned records or continuation pages.
  while IFS= read -r line; do
    if [[ "$line" == $'\036'* ]]; then section "${line#$'\036'}"; else printf '%s\n' "$line"; fi
  done
}

# Namespace network summaries: exact VPC references, shared NSX cache, and
# Record a network collection failure for the final report status.
network_error() {
  printf '%s\n' "$1" >> "$WORK_DIR/namespace-network-errors.txt"
  printf '%s: %s\n' "$NAMESPACE_NAME" "$1" >> "$WORK_DIR/network-errors.txt"
}

# Read and cache a complete NSX object or paginated collection.
nsx_read() {
  local path="$1" kind="$2" cursor_key page cursor='' seen='|' url code body merged='[]'
  # Check the returned JSON before using its data.
  if jq -e --arg path "$path" 'has($path)' <<< "$NSX_DATA" >/dev/null; then return; fi
  # Check the returned JSON before using its data.
  if jq -e --arg path "$path" 'has($path)' <<< "$NSX_CACHE" >/dev/null; then
    body=$(jq -c --arg path "$path" '.[$path]' <<< "$NSX_CACHE")
    NSX_DATA=$(jq -c --arg path "$path" --argjson body "$body" '.[$path]=$body' <<< "$NSX_DATA")
    # Preserve the collection error instead of treating it as missing data.
    if jq -e '.report_error != null' <<< "$body" >/dev/null; then
      network_error "$(jq -r '.report_error' <<< "$body")"
    fi
    return
  fi
  # Handle the supported argument or address forms.
  case "$path" in
    /orgs/*|/infra/*) ;;
    *) network_error "Invalid NSX object path: $path"; return ;;
  esac
  # Process all returned records or continuation pages.
  while :; do
    url="$NSX_BASE_URL/policy/api/v1$path"
    if [[ "$kind" == list ]]; then
      # Check the discovered API path before following it.
      if [[ "$path" == *\?* ]]; then url+='&'; else url+='?'; fi
      url+='page_size=200'
      # Stop pagination when complete and reject repeated cursors.
      if [[ -n "$cursor" ]]; then
        url+="&cursor=$(jq -rn --arg value "$cursor" '$value | @uri')"
      fi
    fi
    # Read one NSX Policy page using the configured Manager credentials.
    if ! code=$(curl "${NSX_CURL_OPTIONS[@]}" --user "$NSX_USER:$NSX_PASS" \
      -H 'Accept: application/json' --output "$RESPONSE_FILE" --write-out '%{http_code}' "$url"); then
      body=$(jq -cn --arg path "$path" '{report_error:("Transport failure: " + $path)}')
      break
    fi
    # Handle unsuccessful HTTP responses explicitly.
    if [[ "$code" != 200 ]]; then
      body=$(jq -cn --arg code "$code" --arg path "$path" '{report_error:("HTTP " + $code + ": " + $path)}')
      break
    fi
    # Handle unsuccessful HTTP responses explicitly.
    if ! jq -e 'type == "object" and (has("error_code") | not)' "$RESPONSE_FILE" >/dev/null 2>&1; then
      body=$(jq -cn --arg path "$path" '{report_error:("Invalid or empty JSON response: " + $path)}')
      break
    fi
    # Omit NSX audit metadata from the saved network inventory.
    page=$(jq 'walk(if type == "object" then with_entries(select(.key | test("^_|password|secret|private_key|passphrase|token|credential"; "i") | not)) else . end)' "$RESPONSE_FILE")
    if [[ "$kind" == object ]]; then body="$page"; break; fi
    # Check the returned JSON before using its data.
    if ! jq -e '.results | type == "array"' <<< "$page" >/dev/null; then
      body=$(jq -cn --arg path "$path" '{report_error:("Missing results array: " + $path)}')
      break
    fi
    merged=$(jq -c --argjson page "$page" '. + $page.results' <<< "$merged")
    cursor=$(jq -r '.cursor // empty' <<< "$page")
    # Stop pagination when complete and reject repeated cursors.
    if [[ -z "$cursor" ]]; then
      body=$(jq -c '{results:.}' <<< "$merged")
      break
    fi
    cursor_key=$(jq -rn --arg value "$cursor" '$value | @uri')
    # Stop pagination when complete and reject repeated cursors.
    if [[ "$seen" == *"|$cursor_key|"* ]]; then
      body=$(jq -cn --arg path "$path" '{report_error:("Repeated pagination cursor: " + $path)}')
      break
    fi
    seen+="$cursor_key|"
  done
  # Check the discovered API path before following it.
  if [[ "$path" == */routing-table\?* || "$path" == */forwarding-table\?* ]]; then
    # Preserve the collection error instead of treating it as missing data.
    if jq -e '.report_error == null and ([.results[]?.route_entries[]?] | length == 0)' <<< "$body" >/dev/null; then
      body=$(jq '. + {report_error:"Operational route table unavailable: no route entries returned"}' <<< "$body")
    fi
  fi
  NSX_DATA=$(jq -c --arg path "$path" --argjson body "$body" '.[$path]=$body' <<< "$NSX_DATA")
  NSX_CACHE=$(jq -c --arg path "$path" --argjson body "$body" '.[$path]=$body' <<< "$NSX_CACHE")
  # Preserve the collection error instead of treating it as missing data.
  if jq -e '.report_error != null' <<< "$body" >/dev/null; then
    network_error "$(jq -r '.report_error' <<< "$body")"
  fi
}

# Read rules beneath every discovered NAT or security policy.
nsx_rules() {
  local parent="$1" child="$2" paths path
  # Read policy sections before retrieving their rules.
  nsx_read "$parent" list
  paths=$(jq -r --arg path "$parent" '.[$path].results[]?.path' <<< "$NSX_DATA")
  # Process all returned records or continuation pages.
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    # Read all rules in this NAT or security policy.
    nsx_read "$path/$child" list
  done <<< "$paths"
}

# Collect the NSX objects referenced by a namespace VPC.
collect_namespace_nsx() {
  local path paths
  # Read the VPC referenced by the namespace, never a display-name match.
  nsx_read "$VPC_PATH" object

  # Read the realized network stack for the namespace VPC.
  nsx_read "$VPC_PATH/state" object
  # Process each value in the discovered collection.
  for path in subnets attachments vpc-lb-virtual-servers; do
    # Read subnet CIDRs, connectivity profiles, and assigned listener addresses.
    nsx_read "$VPC_PATH/$path" list
  done
  # Read every NAT section, including the default SNAT rules.
  nsx_rules "$VPC_PATH/nat" nat-rules
  paths=$(jq -r --arg vpc "$VPC_PATH" '
    [.[$vpc + "/attachments"].results[]?.vpc_connectivity_profile] |
    map(select(type == "string" and length > 0)) | unique[]' <<< "$NSX_DATA")
  # Process all returned records or continuation pages.
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    # Read the exact attached connectivity profile.
    nsx_read "$path" object
  done <<< "$paths"
  paths=$(jq -r '[.[] | select(.resource_type == "VpcConnectivityProfile") |
    .external_ip_blocks[]?, .private_tgw_ip_blocks[]?,
    .service_gateway.nat_config.auto_snat_ip_block?, .transit_gateway_path?] |
    map(select(type == "string" and length > 0)) | unique[]' <<< "$NSX_DATA")
  # Process all returned records or continuation pages.
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    # Resolve infrastructure pools and the shared transit gateway CIDRs.
    nsx_read "$path" object
  done <<< "$paths"
}

# Summarize namespace CIDRs, pools, and assigned addresses.
render_namespace_network_table() {
  local sharing
jq -r --arg vpc "$VPC_PATH" --argjson nsx "$NSX_DATA" '
  {nsx:$nsx} |
  .nsx as $n |
  ["NETWORK", "CIDR / IP / RANGE", "SCOPE"],
  ["VPC private CIDRs", $n[$vpc].private_ips, "namespace address space"],
  ($n[$vpc + "/subnets"].results[]? |
    [(if .id == "_services" then "NSX service subnet" else "Workload subnet" end), .ip_addresses, .display_name]),
  ($n[] | select(.resource_type == "VpcConnectivityProfile") |
    (.external_ip_blocks[]? as $path |
      ["Ingress / LB pool", ($n[$path].cidrs // [$n[$path].cidr]), "shared backing pool"]),
    (.service_gateway.nat_config.auto_snat_ip_block? | select(. != null) as $path |
      ["Egress SNAT pool", ($n[$path].cidrs // [$n[$path].cidr]), "shared backing pool"]),
    (.private_tgw_ip_blocks[]? as $path |
      ["Private TGW pool", ($n[$path].cidrs // [$n[$path].cidr]), "shared backing pool"])),
  ["Ingress / LB VIPs", ([$n[$vpc + "/vpc-lb-virtual-servers"].results[]?.ip_address] | unique), "assigned VPC listeners"],
  ["Egress SNAT addresses", ([$n | to_entries[] | select(.key | startswith($vpc + "/nat/")) |
    .value.results[]? | select(.action == "SNAT") | .translated_network] | unique), "configured VPC SNAT rules"],
  ($n[] | select(.resource_type == "TransitGateway") |
    ["Transit networks", .transit_subnets, "shared transit gateway"])
  | map(if . == null or . == "" or . == [] then "<none>"
      elif type == "array" then map(select(. != null and . != "") | tostring) |
        if length == 0 then "<none>" else join(", ") end
      else . end) | @tsv' -n | column -t -s $'\t'
  sharing=$(jq -r --arg vpc "$VPC_PATH" '[.[] | select($vpc != "" and .network_spec.vpc_network.vpc == $vpc) | .name] |
    if length > 1 then join(", ") else empty end' "$WORK_DIR/namespace_details.json")
  if [[ -n "$sharing" ]]; then
    printf 'Shared VPC namespaces: %s\n' "$sharing"
    printf 'Subnet, listener, and SNAT rule rows describe this shared VPC.\n'
  fi
  printf 'Shared pools are available to attached VPCs; they are not allocated wholly to this namespace.\n'
  printf 'Ingress VIPs and SNAT IPs are assignments, not separately inferred CIDRs.\n'
  if [[ -s "$WORK_DIR/namespace-network-errors.txt" ]]; then
    printf '\nNetwork summary incomplete; missing values must not be treated as absent objects:\n'
    sort -u "$WORK_DIR/namespace-network-errors.txt"
  fi
}

# Discover and report network details for each namespace.
report_namespace_networks() {
  local rows namespace index=10 NSX_AUTHORITY
  local NSX_DATA VPC_PATH NAMESPACE_NAME NSX_CACHE='{}'
  local RESPONSE_FILE="$WORK_DIR/network-response.json" NSX_BASE_URL NSX_CURL_OPTIONS
  : > "$WORK_DIR/network-errors.txt"
  NSX_AUTHORITY="${NSX_MANAGER#https://}"
  # Process all returned records or continuation pages.
  while [[ "$NSX_AUTHORITY" == */ ]]; do NSX_AUTHORITY="${NSX_AUTHORITY%/}"; done
  # Handle the supported argument or address forms.
  case "$NSX_AUTHORITY" in
    ''|*/*|*\?*|*\#*|*@*|*[[:space:]]*) echo 'ERROR: Invalid NSX Manager origin.' >&2; return 1 ;;
  esac
  NSX_BASE_URL="https://$NSX_AUTHORITY"
  NSX_CURL_OPTIONS=(--silent --show-error --connect-timeout "$API_CONNECT_TIMEOUT_SECONDS" --max-time "$API_MAX_TIME_SECONDS")
  [[ "$API_INSECURE_TLS" == false ]] || NSX_CURL_OPTIONS+=(--insecure)
  # Discover VNA appliances and resolve their placement through vCenter inventory.
  NSX_DATA='{}'
  NAMESPACE_NAME='VNA placement'
  nsx_read /infra/sites list
  local sites eps clusters nodes site ep cluster node
  sites=$(jq -r '.["/infra/sites"].results[].path' <<< "$NSX_DATA")
  section 'VNA VCENTER PLACEMENT'
  for site in $sites; do
    nsx_read "$site/enforcement-points" list
    eps=$(jq -r --arg path "$site/enforcement-points" '.[$path].results[].path' <<< "$NSX_DATA")
    for ep in $eps; do
      nsx_read "$ep/virtual-network-appliance-clusters" list
      clusters=$(jq -r --arg path "$ep/virtual-network-appliance-clusters" '.[$path].results[].path' <<< "$NSX_DATA")
      for cluster in $clusters; do
        nsx_read "$cluster/virtual-network-appliances" list
        jq -r --arg path "$cluster/virtual-network-appliances" \
          --slurpfile clusters "$WORK_DIR/clusters.json" \
          --slurpfile datastores "$WORK_DIR/datastores.json" \
          --slurpfile networks "$WORK_DIR/networks.json" '
          .[$path].results[] |
          .vm_deployment_config.cluster_or_resource_pool_id as $cluster |
          .vm_deployment_config.datastore_id as $datastore |
          .management_interface.network_id as $network |
          "\nAppliance          \(.hostname)",
          "Compute cluster    \([$clusters[0][] | select(.cluster==$cluster) | .name] | join(", "))",
          "Datastore          \([$datastores[0][] | select(.datastore==$datastore) | .name] | join(", "))",
          "Management network \([$networks[0][] | select(.network==$network) | .name] | join(", "))"
        ' <<< "$NSX_DATA"
      done
    done
  done
  section 'VCENTER DATACENTER AND CLUSTER PLACEMENT'
  jq -sr --slurpfile datacenters "$WORK_DIR/datacenters.json" '
    .[] | .datacenter as $dc |
    [([$datacenters[0][] | select(.datacenter==$dc) | .name] | join(", ")),.name] | @tsv
  ' "$WORK_DIR/datacenter-clusters.jsonl" | column -t -s $'\t'
  rows=$(jq -c 'sort_by(.name)[]' "$WORK_DIR/namespace_details.json")
  if [[ -n "$rows" ]]; then
    printf '\nAdditional namespaces deployed on the Supervisors are documented below.\n'
    printf 'Each section shows the namespace network allocations and shared VPC resources.\n'
  fi
  # Process all returned records or continuation pages.
  while IFS= read -r namespace; do
    [[ -n "$namespace" ]] || continue
    NAMESPACE_NAME=$(jq -r '.name' <<< "$namespace")
    VPC_PATH=$(jq -r '.network_spec.vpc_network.vpc // empty' <<< "$namespace")
    NSX_DATA='{}'
    : > "$WORK_DIR/namespace-network-errors.txt"
    section "$index. NETWORK CIDR and IP SUMMARY - Namespace: $NAMESPACE_NAME"
    if [[ -n "$VPC_PATH" ]]; then
      collect_namespace_nsx
      # Display the NSX-reported network stack for this VPC.
      jq -r --arg path "$VPC_PATH/state" '"VPC network stack: " + (.[$path].network_stack // "Not returned")' <<< "$NSX_DATA"
    else
      printf 'No NSX VPC reference returned for this namespace. NSX VPC rows are not applicable.\n'
    fi
    render_namespace_network_table
    index=$((index+1))
  done <<< "$rows"
}

# Document conditions, endpoint certificates, backup archives, and advertised capabilities.
render_supervisor_details() {
  local index=0 sid name record endpoint certificate_count line certificate_line label
  while [[ -f "$WORK_DIR/supervisor-record-$index.json" ]]; do
    record=$(cat "$WORK_DIR/supervisor-record-$index.json")
    sid=$(jq -r '.id' <<< "$record")
    name=$(jq -r '.summary.name // .id' <<< "$record")

    # Report observed Supervisor conditions with their timestamps and messages.
    section "$((index+1)).7 SUPERVISOR CONDITIONS - $name"
    if [[ "$(jq length "$WORK_DIR/s-$index-conditions.json")" == 0 ]]; then
      printf 'No conditions returned by vCenter.\n'
    else
      jq -r '["CONDITION","STATUS","SEVERITY","LAST TRANSITION","REASON"],
        (.[] | [.type,.status,.severity,.last_transition_time,.reason]) |
        map(if . == null or . == "" then "<none>" else tostring end) | @tsv' \
        "$WORK_DIR/s-$index-conditions.json" | column -t -s $'\t'
      jq -r '.[] | "\n" + .type + ": " + (.description.localized // .description.default_message // ""),
        (.messages[]? | "  " + (.severity // "Message") + ": " + (.details.localized // .details.default_message // ""))' \
        "$WORK_DIR/s-$index-conditions.json" | fold -s -w 91
    fi

    # Decode endpoint leaf certificates locally without printing PEM data.
    section "$((index+1)).8 CONTROL-PLANE CERTIFICATES - $name"
    certificate_count=$(jq '.certificates | length' "$WORK_DIR/s-$index-certificates.json")
    if [[ "$certificate_count" == 0 ]]; then printf 'No endpoint certificates returned by vCenter.\n'; fi
    while IFS= read -r line; do
      endpoint=$(jq -r '.endpoint' <<< "$line")
      jq -r '.tls_endpoint_certificate' <<< "$line" > "$WORK_DIR/endpoint.pem"
      printf '\nEndpoint: %s\n' "$endpoint"
      openssl x509 -in "$WORK_DIR/endpoint.pem" -noout -subject -issuer -startdate -enddate -serial -sha256 -fingerprint \
        > "$WORK_DIR/certificate-details.txt" || return 1
      while IFS= read -r certificate_line; do
        label="${certificate_line%%=*}"
        case "$label" in
          subject) label='Subject' ;;
          issuer) label='Issuer' ;;
          notBefore) label='Valid from' ;;
          notAfter) label='Valid until' ;;
          serial) label='Serial number' ;;
          *Fingerprint) label='SHA-256 fingerprint' ;;
        esac
        printf '%-28s : %s\n' "$label" "${certificate_line#*=}"
      done < "$WORK_DIR/certificate-details.txt"
      printf '%-28s : %s\n' 'Chain certificates' "$(jq '[.tls_endpoint_certificate_chain // "" | scan("-----BEGIN CERTIFICATE-----")] | length' <<< "$line")"
      if openssl x509 -in "$WORK_DIR/endpoint.pem" -noout -checkend 0 >/dev/null; then
        printf '%-28s : %s\n' 'Expired' 'No'
      else
        printf '%-28s : %s\n' 'Expired' 'Yes'
      fi
    done < <(jq -c '.certificates[]' "$WORK_DIR/s-$index-certificates.json")

    # Show only archives associated with this Supervisor, including usability reasons.
    section "$((index+1)).9 SUPERVISOR BACKUP INVENTORY - $name"
    jq --arg sid "$sid" '[.[] | select(.supervisor == $sid)]' "$WORK_DIR/backups.json" > "$WORK_DIR/supervisor-backups.json"
    if [[ "$(jq length "$WORK_DIR/supervisor-backups.json")" == 0 ]]; then
      printf 'No backup archives returned for this Supervisor on the vCenter appliance.\n'
    else
      jq -r '.[] |
        ["Archive",.archive], ["Timestamp",.timestamp], ["Supervisor version",.supervisor_version],
        ["Location",.location], ["Usable",.usable], ["Namespaces",(.namespaces|join(", "))],
        ["Comment",.comment], ["Unusable reasons",([.unusable_reasons[]? | .localized // .default_message] | join("; "))], ["",""] |
        map(if . == null then "<none>" else tostring end) | @tsv' "$WORK_DIR/supervisor-backups.json" | column -t -s $'\t'
    fi

    # Preserve advertised capability states without treating unsupported features as errors.
    section "$((index+1)).10 SUPERVISOR CAPABILITIES - $name"
    printf 'Supervisor version: %s\n' "$(jq -r '.version' "$WORK_DIR/s-$index-capabilities.json")"
    if [[ "$(jq '.capabilities | length' "$WORK_DIR/s-$index-capabilities.json")" == 0 ]]; then
      printf 'No capabilities returned by vCenter.\n'
    else
      jq -r '["STATUS","COUNT"], (.capabilities | group_by(.status)[] | [.[0].status,length]) | @tsv' \
        "$WORK_DIR/s-$index-capabilities.json" | column -t -s $'\t'
      printf '\n'
      jq -r '["CAPABILITY","STATUS"], (.capabilities | sort_by(.name)[] | [.name,.status]) | @tsv' \
        "$WORK_DIR/s-$index-capabilities.json" | column -t -s $'\t'
      jq -r '.capabilities[] | .name as $name | .messages[]? | $name + ": " + (.localized // .default_message // "")' \
        "$WORK_DIR/s-$index-capabilities.json" | fold -s -w 91
    fi
    index=$((index+1))
  done
}

# Collect live data and print the report with its final status.
generate_report() {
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
  printf 'SUPERVISOR CONFIGURATION REPORT\n\n'
  printf '%-15s : %s\n' 'Started' "$REPORT_GENERATED_AT"
  printf '%-15s : %s\n' 'NSX' "$NSX_MANAGER"
  printf '%-15s : %s\n' 'vCenter' "$VCENTER"
  printf '%-15s : %s\n' 'NSX version' "$nsx_version"
  printf '%-15s : %s\n' 'vCenter version' "$vcenter_version"
  render_summary
  render_report
  render_supervisor_details
  report_namespace_networks
  section 'REPORT STATUS'
  if [[ -s "$WORK_DIR/network-errors.txt" ]]; then
    printf 'Incomplete: namespace network reads failed. See the affected sections.\n'
    return 1
  else
    printf 'Completed.\n'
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

# Verify vCenter login and namespace-read access before creating report output.
check_vcenter_access() {
  local response http_code body
  local tls_args=()
  [[ "$API_INSECURE_TLS" == false ]] || tls_args+=(--insecure)

  # Create the session once and reuse it for the report and normal cleanup.
  if ! response=$(curl --silent --show-error "${tls_args[@]}" \
    --connect-timeout "$API_CONNECT_TIMEOUT_SECONDS" --max-time "$VC_PREFLIGHT_TIMEOUT_SECONDS" \
    --user "$VC_USER:$VC_PASS" --request POST -H 'Accept: application/json' \
    --write-out $'\n%{http_code}' "$VC_BASE_URL/api/session"); then
    printf 'ERROR: Cannot connect to vCenter "%s". Check connectivity and TLS settings. Report not generated.\n' "$VCENTER" >&2
    return 1
  fi
  http_code="${response##*$'\n'}"
  body="${response%$'\n'*}"
  if [[ "$http_code" != 201 ]]; then
    printf 'ERROR: vCenter login returned HTTP %s. Check credentials and service availability. Report not generated.\n' "$http_code" >&2
    return 1
  fi
  if ! VC_SESSION=$(jq -er 'select(type == "string" and length > 0 and (test("[\u0000-\u001f]") | not))' <<< "$body" 2>/dev/null); then
    printf 'ERROR: vCenter returned an invalid login response. Report not generated.\n' >&2
    return 1
  fi

  # Confirm authenticated access to the namespace inventory used by both reports.
  if ! response=$(curl --silent --show-error "${tls_args[@]}" \
    --connect-timeout "$API_CONNECT_TIMEOUT_SECONDS" --max-time "$VC_PREFLIGHT_TIMEOUT_SECONDS" \
    -H "vmware-api-session-id: $VC_SESSION" -H 'Accept: application/json' \
    --write-out $'\n%{http_code}' "$VC_BASE_URL/api/vcenter/namespaces/instances"); then
    printf 'ERROR: Cannot read the vCenter namespace inventory. Check connectivity. Report not generated.\n' >&2
    return 1
  fi
  http_code="${response##*$'\n'}"
  body="${response%$'\n'*}"
  if [[ "$http_code" != 200 ]]; then
    printf 'ERROR: vCenter namespace access returned HTTP %s. Check API permissions and service availability. Report not generated.\n' "$http_code" >&2
    return 1
  fi
  if ! jq -e 'type == "array"' <<< "$body" >/dev/null 2>&1; then
    printf 'ERROR: vCenter returned an invalid namespace inventory. Report not generated.\n' >&2
    return 1
  fi
}

# Check dependencies and prepare connections and output files.
initialize_runtime() {
  local tool setting
  # Check the required commands.
  for tool in curl jq tee column fold sort openssl; do require_bin "$tool"; done
  # Process each value in the discovered collection.
  for setting in VCENTER VC_USER VC_PASS NSX_MANAGER NSX_USER NSX_PASS; do
    [[ -n "${!setting:-}" ]] || { printf 'ERROR: Set %s at the top of this script.\n' "$setting" >&2; return 1; }
  done
  [[ "$API_INSECURE_TLS" == true || "$API_INSECURE_TLS" == false ]] || { echo 'ERROR: Invalid TLS setting.' >&2; return 1; }
  # Check that API timeouts are positive numbers.
  for setting in "$API_CONNECT_TIMEOUT_SECONDS" "$API_MAX_TIME_SECONDS"; do
    [[ "$setting" =~ ^[1-9][0-9]*$ ]] || { echo 'ERROR: Timeouts must be positive integer seconds.' >&2; return 1; }
  done
  normalize_vcenter_url
  # Check NSX access before creating temporary work or report files.
  local NSX_BASE_URL="https://${NSX_MANAGER#https://}"
  NSX_BASE_URL="${NSX_BASE_URL%/}"
  check_nsx_access || exit 1
  WORK_DIR=$(mktemp -d)
  VC_SESSION=''
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  # Stop before report output if vCenter login or inventory access fails.
  check_vcenter_access || exit 1
  # Discover Supervisor and namespace configuration through vCenter before producing output.
  collect_configuration
  mkdir -p "$OUTPUT_DIR"
}

# Handle command-line arguments and run the report.
main() {
  # Handle the supported argument or address forms.
  case "$#:$*" in
    0:) ;;
    1:-h|1:--help) printf 'Usage: %s [--help]\n' "${0##*/}"; return ;;
    *) printf 'ERROR: Unexpected arguments. Use --help.\n' >&2; return 1 ;;
  esac
  initialize_runtime
  # Keep errexit active in collectors and retain incomplete output on failure.
  generate_report 2>&1 | tee "$PARTIAL_FILE"
  mv "$PARTIAL_FILE" "$OUTPUT_FILE"
}

# Run only when invoked directly, so sourcing does not start API collection.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
