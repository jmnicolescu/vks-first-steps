#!/usr/bin/env bash
#-------------+-------------------------------------------------------------------------------------+
# Script Name | 15-verify-supervisor-enablement.sh                                                  |
# Updated     | 2026-12-03                                                                          |
# Version     | 1.8                                                                                 |
# VCF Version | 9.1.1                                                                               |
# Description | Verify the accepted VDS Supervisor, cluster placement and Foundation Load Balancer. |
#-------------+-------------------------------------------------------------------------------------+

#-------------+-------------------------------------------------------------------------------------+
# Requirement | Details                                                                             |
#-------------+-------------------------------------------------------------------------------------+
# Runtime     | Bash 3.2+, curl, jq 1.6+ and tee; macOS or Linux.                                   |
# Inputs      | Saved VDS script 13 or 14 payload JSON and matching acceptance report.              |
# Usage       | ./15-verify-supervisor-enablement.sh [13|14] [YYYY-MM-DD]                           |
# Selection   | Uses today's evidence by default. Select 13 or 14 if both exist.                    |
# Access      | vCenter HTTPS 443; System.Read and Namespaces.Manage.                               |
# Output      | Script-named TXT and summary JSON directly in output-YYYY-MM-DD/.                   |
# TLS         | curl -k accepts the lab appliance certificate.                                      |
# Identity    | Accepted Supervisor ID must match the configured name and live cluster topology.    |
#-------------+-------------------------------------------------------------------------------------+

# Stop when a command fails.
set -e

# Return failure if a verification check or the report pipeline fails.
set -o pipefail

# vCenter connection and cluster selectors for this lab.
VCENTER=mgmt-vcsa.platformlab.vcf
VC_USER=administrator@vsphere.local
VC_PASS='XXXXXXXXXXXXXXXX'

CONNECT_TIMEOUT=10
REQUEST_TIMEOUT=60

DATACENTER_NAME=platformlab-dc01
CLUSTER_NAME=platformlab-cl01
SUPERVISOR_NAME=lab-supervisor

# Protect saved verification output.
umask 077

# Resolve the script directory independently of the working directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Use the requested date for deployment evidence and today for the verification reports.
DATE=$(date +%Y-%m-%d)
OUTPUT_DIR=${SCRIPT_DIR}/output-${DATE}
EVIDENCE_DATE=${2:-${DATE}}
EVIDENCE_DIR=${SCRIPT_DIR}/output-${EVIDENCE_DATE}
DEPLOYMENT_SCRIPT=${1:-auto}

# Create the private report directory.
mkdir -p -m 700 "${OUTPUT_DIR}"

REPORT_FILE=${OUTPUT_DIR}/15-verify-supervisor-enablement.txt
SUMMARY_FILE=${OUTPUT_DIR}/15-verify-supervisor-enablement-summary.json

# Capture verification output and errors in the text report.
(
    # Clear the previous summary before reading the evidence.
    printf '{"complete":false,"verified":false}\n' > "${SUMMARY_FILE}"

    # Require a deployment number and a local date in the documented format.
    if [ "$#" -gt 2 ] || [[ ! ${EVIDENCE_DATE} =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
        printf 'ERROR  Usage: %s [13|14] [YYYY-MM-DD]\n' "${0##*/}" >&2
        exit 1
    fi

    ZONE_EVIDENCE=${EVIDENCE_DIR}/13-enable-supervisor-on-zones
    CLUSTER_EVIDENCE=${EVIDENCE_DIR}/14-enable-supervisor-on-cluster

    # Select the only deployment with saved evidence when no script number is supplied.
    if [ "${DEPLOYMENT_SCRIPT}" = auto ]; then
        if [ -e "${ZONE_EVIDENCE}-payload.json" ] || [ -e "${ZONE_EVIDENCE}.txt" ]; then
            DEPLOYMENT_SCRIPT=13
        fi
        if [ -e "${CLUSTER_EVIDENCE}-payload.json" ] || [ -e "${CLUSTER_EVIDENCE}.txt" ]; then
            if [ "${DEPLOYMENT_SCRIPT}" = 13 ]; then
                printf 'ERROR  Both scripts have output in %s. Select 13 or 14.\n' "${EVIDENCE_DIR}" >&2
                exit 1
            fi
            DEPLOYMENT_SCRIPT=14
        fi
    fi

    # Select the matching report and payload.
    case ${DEPLOYMENT_SCRIPT} in
        13) EVIDENCE_PREFIX=${ZONE_EVIDENCE} ;;
        14) EVIDENCE_PREFIX=${CLUSTER_EVIDENCE} ;;
        auto)
            printf 'ERROR  No Supervisor enablement output in %s.\n' "${EVIDENCE_DIR}" >&2
            exit 1
            ;;
        *)
            printf 'ERROR  Usage: %s [13|14] [YYYY-MM-DD]\n' "${0##*/}" >&2
            exit 1
            ;;
    esac

    PAYLOAD_FILE=${EVIDENCE_PREFIX}-payload.json
    DEPLOYMENT_REPORT=${EVIDENCE_PREFIX}.txt

    # Record the input files selected for verification.
    printf 'Supervisor enablement verification: script %s\nPayload: %s\nReport: %s\nStarted: %s\n' \
        "${DEPLOYMENT_SCRIPT}" "${PAYLOAD_FILE}" "${DEPLOYMENT_REPORT}" "$(date +%Y-%m-%d-%H-%M-%S)"

    # Load exactly one Supervisor payload for the selected enablement method.
    REQUESTED_SETTINGS=$(jq -ces --arg mode "${DEPLOYMENT_SCRIPT}" --arg name "${SUPERVISOR_NAME}" '
        def named: type == "string" and length > 0;
        select(length == 1) | .[0] |
        select(type == "object" and .name == $name) |
        select(.workloads.network.network_type == "VSPHERE"
            and (.workloads.network.vsphere.dvpg | named)
            and .workloads.edge.provider == "VSPHERE_FOUNDATION"
            and (.workloads.edge.id | named)) |
        if $mode == "13" then
            select((.zones | length) == 1 and (.zones[0] | named))
        else
            select(.zones == null and .zone == null)
        end' "${PAYLOAD_FILE}") || {
        printf 'ERROR  Missing or invalid enablement payload: %s\n' "${PAYLOAD_FILE}" >&2
        exit 1
    }

    # Require the exact Supervisor ID accepted in the corresponding terminal report.
    SUPERVISOR_ID=$(jq -Rers '
        [split("\n")[] | capture("^Supervisor enablement accepted: (?<id>[^[:space:]]+?)(?:\\. Deployment is asynchronous;.*)?$") | .id]
        | select(length == 1) | .[0]' "${DEPLOYMENT_REPORT}") || {
        printf 'ERROR  Supervisor acceptance was not recorded in %s.\n' "${DEPLOYMENT_REPORT}" >&2
        exit 1
    }

    # Open a vCenter session before the read-only inventory checks.
    TOKEN=$(curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -u "${VC_USER}:${VC_PASS}" -X POST https://${VCENTER}/api/session | \
        jq -er 'select(type == "string" and length > 0)')

    # Close the vCenter session when verification ends, including on a failed read.
    trap 'curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
        -H "vmware-api-session-id: ${TOKEN}" -X DELETE https://${VCENTER}/api/session >/dev/null' EXIT

    # Read JSON from the same vCenter session throughout verification.
    get_json() {
        curl -fkSs --connect-timeout ${CONNECT_TIMEOUT} --max-time ${REQUEST_TIMEOUT} \
            -H "vmware-api-session-id: ${TOKEN}" "$@"
    }

    # Resolve the target datacenter before locating its compute cluster.
    DATACENTER_ID=$(get_json https://${VCENTER}/api/vcenter/datacenter | jq -er --arg name "${DATACENTER_NAME}" '
        [.[] | select(.name == $name)] | select(length == 1) | .[0].datacenter | select(type == "string" and length > 0)') || {
        printf 'ERROR  Could not resolve datacenter %s.\n' "${DATACENTER_NAME}" >&2
        exit 1
    }

    # Resolve the expected cluster within the selected datacenter.
    CLUSTER_ID=$(get_json --get https://${VCENTER}/api/vcenter/cluster --data-urlencode "datacenters=${DATACENTER_ID}" | \
        jq -er --arg name "${CLUSTER_NAME}" '
        [.[] | select(.name == $name)] | select(length == 1) | .[0].cluster | select(type == "string" and length > 0)') || {
        printf 'ERROR  Could not resolve cluster %s in %s.\n' "${CLUSTER_NAME}" "${DATACENTER_NAME}" >&2
        exit 1
    }

    # Encode the exact Supervisor and cluster IDs used by the read-back requests.
    SUPERVISOR_URL_ID=$(jq -rn --arg id "${SUPERVISOR_ID}" '$id | @uri')
    CLUSTER_URL_ID=$(jq -rn --arg id "${CLUSTER_ID}" '$id | @uri')
    BASE_URL=https://${VCENTER}/api/vcenter/namespace-management
    SUPERVISOR_URL=${BASE_URL}/supervisors/${SUPERVISOR_URL_ID}

    # Read Supervisor readiness and normalize the API endpoint field for reporting.
    SUPERVISOR_SUMMARY=$(get_json "${SUPERVISOR_URL}/summary" | jq -ce '.apiendpoint = (.APIEndpoint // .apiendpoint)')

    # Require the accepted Supervisor ID to identify the configured Supervisor name.
    jq -e --arg name "${SUPERVISOR_NAME}" '.name == $name' <<< "${SUPERVISOR_SUMMARY}" >/dev/null || {
        printf 'ERROR  Accepted Supervisor %s does not match configured name %s.\n' "${SUPERVISOR_ID}" "${SUPERVISOR_NAME}" >&2
        exit 1
    }

    # Read the topology of this exact Supervisor before inspecting its configuration.
    TOPOLOGY=$(get_json "${SUPERVISOR_URL}/topology")

    # Require one zone containing only the resolved cluster, matching script 13 when selected.
    jq -e --arg cluster "${CLUSTER_ID}" --argjson requested "${REQUESTED_SETTINGS}" '
        type == "array" and length == 1 and .[0].clusters == [$cluster]
        and (.[0].zone | type == "string" and length > 0)
        and ($requested.zones == null or [.[0].zone] == $requested.zones)' <<< "${TOPOLOGY}" >/dev/null || {
        printf 'ERROR  Supervisor %s does not match cluster %s in datacenter %s or the requested zone.\n' \
            "${SUPERVISOR_ID}" "${CLUSTER_NAME}" "${DATACENTER_NAME}" >&2
        exit 1
    }

    # Display the verified target and its current readiness.
    printf 'Supervisor ID: %s | Datacenter: %s | Cluster: %s (%s)\n' \
        "${SUPERVISOR_ID}" "${DATACENTER_NAME}" "${CLUSTER_NAME}" "${CLUSTER_ID}"
    jq -r '"Supervisor: \(.name) | Configuration: \(.config_status) | Kubernetes: \(.kubernetes_status) | API endpoint: \(.apiendpoint // "-")"' \
        <<< "${SUPERVISOR_SUMMARY}"

    # Use the requested zone or the sole zone returned for a cluster deployment.
    ZONE_ID=$(jq -nr --argjson payload "${REQUESTED_SETTINGS}" --argjson topology "${TOPOLOGY}" '
        $payload.zones[0] // (if ($topology | length) == 1 then $topology[0].zone else null end) // empty')
    ZONE_CLUSTERS=null
    if [ -n "${ZONE_ID}" ]; then
        # Verify the actual vSphere zone association independently of the Supervisor topology.
        ZONE_URL_ID=$(jq -rn --arg id "${ZONE_ID}" '$id | @uri')
        ZONE_CLUSTERS=$(get_json "https://${VCENTER}/api/vcenter/consumption-domains/zones/cluster/${ZONE_URL_ID}/associations")
    fi

    # Read the configuration conditions reported by vCenter.
    CONDITIONS=$(get_json "${SUPERVISOR_URL}/conditions" | jq -ce '
        select(type == "array") | map({type,status,reason,severity})')

    # Read control-plane size and count using the vSphere 9.1 Supervisor settings.
    CONTROL_PLANE=$(get_json "${SUPERVISOR_URL}/control-plane/settings" | jq -ce '
        select(type == "object") | {size:.size.identifier,count:(.count // 3)}')

    # Read the default control-plane storage policy.
    CONTROL_STORAGE=$(get_json "${SUPERVISOR_URL}/control-plane/storage/policies" | jq -ce 'select(type == "object") | .default_policy')

    # Read the workload storage policies.
    WORKLOAD_STORAGE=$(get_json "${SUPERVISOR_URL}/workloads/storage/policies" | jq -ce '
        select(type == "object") | {ephemeral_storage_policy,image_storage_policy}')

    # Read the configured DNS names for the Kubernetes API certificate.
    CERT_DNS=$(get_json "${SUPERVISOR_URL}/workloads/kube-api-server-settings" | jq -ce '
        select(type == "object") | (.certificate_dns_names // [])')

    # Read the backing cluster settings for VDS, management, DNS, NTP and service IP checks.
    CLUSTER_SETTINGS=$(get_json "${BASE_URL}/clusters/${CLUSTER_URL_ID}" | jq -ce '
        select(type == "object") | {
            network_provider, supervisor_primary_workload_network, service_cidr, master_management_network,
            master_dns: (.master_dns // .master_DNS),
            master_dns_search_domains: (.master_dns_search_domains // .master_DNS_search_domains),
            master_ntp_servers: (.master_ntp_servers // .master_NTP_servers),
            worker_dns: (.worker_dns // .worker_DNS),
            workload_ntp_servers
        }')

    # Resolve the primary workload network reference from the verified cluster.
    WORKLOAD_NETWORK_ID=$(jq -er '.supervisor_primary_workload_network | select(type == "string" and length > 0)' \
        <<< "${CLUSTER_SETTINGS}")

    # Encode the workload network identifier for the Supervisor-scoped API.
    WORKLOAD_NETWORK_URL_ID=$(jq -rn --arg id "${WORKLOAD_NETWORK_ID}" '$id | @uri')

    # Read the primary VDS workload network belonging to this Supervisor.
    WORKLOAD_NETWORK=$(get_json "${SUPERVISOR_URL}/networks/${WORKLOAD_NETWORK_URL_ID}")

    # Read load balancers belonging to this exact Supervisor.
    EDGES=$(get_json "${SUPERVISOR_URL}/networks/edges")

    # Keep the configured edge only; a missing edge fails the checks below.
    EDGE=$(jq -ce --argjson requested "${REQUESTED_SETTINGS}" '
        [.edges[] | select(.edge == $requested.workloads.edge.id)] |
        if length == 1 then .[0] elif length == 0 then {}
        else error("Ambiguous Foundation Load Balancer ID") end' <<< "${EDGES}")

    # Compare the saved request with vCenter and write the same-day results.
    jq -n --arg mode "${DEPLOYMENT_SCRIPT}" --arg evidence "${EVIDENCE_PREFIX}" --arg id "${SUPERVISOR_ID}" \
        --arg datacenter "${DATACENTER_NAME}" --arg cluster_name "${CLUSTER_NAME}" --arg cluster_id "${CLUSTER_ID}" --arg zone_id "${ZONE_ID}" \
        --argjson requested "${REQUESTED_SETTINGS}" --argjson supervisor "${SUPERVISOR_SUMMARY}" --argjson topology "${TOPOLOGY}" \
        --argjson zone_clusters "${ZONE_CLUSTERS}" --argjson conditions "${CONDITIONS}" \
        --argjson control_plane "${CONTROL_PLANE}" --argjson control_storage "${CONTROL_STORAGE}" \
        --argjson workload_storage "${WORKLOAD_STORAGE}" --argjson certificate_dns "${CERT_DNS}" --argjson cluster "${CLUSTER_SETTINGS}" \
        --argjson network "${WORKLOAD_NETWORK}" --argjson edge "${EDGE}" '
        def check($name; $expected; $observed):
            {
                name: $name,
                status: (if $expected == null then "ERROR"
                         elif $observed == $expected then "PASS"
                         else "FAIL" end),
                expected: $expected,
                observed: $observed
            };

        def sorted_array: if type == "array" then sort else null end;
        def subnet_mask($prefix):
            [range(0; 4) as $octet
             | ($prefix - 8 * $octet | [0, .] | max | [8, .] | min) as $bits
             | 256 - pow(2; 8 - $bits)] | join(".");

        # Name the settings used by the comparisons below.
        $requested.control_plane.network as $management |
        $requested.workloads.network as $workload |
        $requested.workloads.edge.foundation as $flb |
        ($workload.ip_management.gateway_address | split("/")) as $workload_gateway |
        ($management.ip_management.gateway_address | split("/")) as $gateway |
        ($management.ip_management.ip_assignments | map(select(.assignee == "NODE")) | .[0].ranges[0]) as $requested_node_range |
        ($workload.ip_management.ip_assignments | map(select(.assignee == "SERVICE")) | .[0].ranges[0]) as $requested_service_range |
        $cluster.master_management_network as $cluster_management |
        ($cluster.service_cidr | if (.prefix | type) == "number"
            then {address, count: pow(2; 32 - .prefix)} else null end) as $cluster_service_range |
        ($cluster_management.network_segment.networks // (if $cluster_management.network == null
            then null else [$cluster_management.network] end)) as $cluster_management_networks |

        [
            # Supervisor readiness and placement.
            check("Supervisor name"; $requested.name; $supervisor.name),
            check("Supervisor configuration"; "RUNNING"; $supervisor.config_status),
            check("Kubernetes readiness"; "READY"; $supervisor.kubernetes_status),
            check("Supervisor API endpoint assigned"; true; ($supervisor.apiendpoint | type == "string" and length > 0)),
            check("Supervisor placement"; [{zone:$zone_id,clusters:[$cluster_id]}]; ($topology | map({zone,clusters}))),
            check("Zone cluster association"; [$cluster_id]; $zone_clusters),
            # Deployment conditions, with details on failures.
            ([
                "InfrastructureInitialized",
                "ControlPlaneVMsDeployed",
                "ControlPlaneVMsConfigured",
                "CoreServicesConfigured",
                "LoadbalancerConfigured"
            ][] as $stage |
                [$conditions[] | select(.type == $stage)] as $observed |
                check($stage; ["TRUE"]; ($observed | map(.status))) |
                if .status == "PASS" then . else . + {conditions:$observed} end),

            # Control-plane sizing and management network.
            check("Control-plane size"; $requested.control_plane.size_v2; $control_plane.size),
            check("Control-plane VM count"; $requested.control_plane.count; $control_plane.count),
            check("Management network backing"; ($management.backing.network_segment.networks | sorted_array);
                ($cluster_management_networks | sorted_array)),
            check("Management IP assignment"; "STATICRANGE"; $cluster_management.mode),
            check("Management IP start"; $requested_node_range.address;
                $cluster_management.address_range.starting_address),
            check("Management IP count"; $requested_node_range.count; $cluster_management.address_range.address_count),
            check("Management gateway"; $gateway[0]; $cluster_management.address_range.gateway),
            check("Management subnet mask"; subnet_mask($gateway[1] | tonumber);
                $cluster_management.address_range.subnet_mask),

            # Management and workload DNS and NTP.
            check("Management DNS servers"; ($management.services.dns.servers | sorted_array);
                ($cluster.master_dns | sorted_array)),
            check("Management DNS search domains"; ($management.services.dns.search_domains | sorted_array);
                ($cluster.master_dns_search_domains | sorted_array)),
            check("Management NTP servers"; ($management.services.ntp.servers | sorted_array);
                ($cluster.master_ntp_servers | sorted_array)),
            check("Workload DNS servers"; ($workload.services.dns.servers | sorted_array);
                ($cluster.worker_dns | sorted_array)),
            check("Workload NTP servers"; ($workload.services.ntp.servers | sorted_array);
                ($cluster.workload_ntp_servers | sorted_array)),

            # VDS workload networking and Foundation Load Balancer.
            check("Workload network provider"; "VSPHERE_NETWORK"; $cluster.network_provider),
            check("Primary workload network provider"; "VSPHERE_NETWORK"; $network.network_provider),
            check("Workload distributed port group"; $workload.vsphere.dvpg; $network.vsphere_network.portgroup),
            check("Workload IP assignment"; "STATICRANGE"; ($network.vsphere_network.ip_assignment_mode // "STATICRANGE")),
            check("Workload IP ranges";
                ([$workload.ip_management.ip_assignments[] | select(.assignee == "NODE") | .ranges[]] | sort_by(.address));
                ($network.vsphere_network.address_ranges | sort_by(.address))),
            check("Workload gateway"; $workload_gateway[0]; $network.vsphere_network.gateway),
            check("Workload subnet mask"; subnet_mask($workload_gateway[1] | tonumber); $network.vsphere_network.subnet_mask),
            check("Kubernetes service IP range"; $requested_service_range; $cluster_service_range),
            check("Foundation Load Balancer ID"; $requested.workloads.edge.id; $edge.edge),
            check("Foundation Load Balancer provider"; "VSPHERE_FOUNDATION"; $edge.provider),
            check("Foundation Load Balancer size"; $flb.deployment_target.deployment_size; $edge.foundation.size),
            check("Foundation Load Balancer availability"; $flb.deployment_target.availability; $edge.foundation.availability),
            check("Foundation Load Balancer zone"; [$zone_id]; $edge.foundation.zones),
            check("Foundation Load Balancer storage"; $flb.deployment_target.storage_policy; $edge.foundation.storage_policy),
            check("Foundation Load Balancer VIP ranges";
                ($requested.workloads.edge.load_balancer_address_ranges | sort_by(.address));
                ($edge.foundation.vip_ranges | if type == "array" then sort_by(.address) else null end)),
            check("Foundation Load Balancer DNS"; ($flb.network_services.dns.servers | sorted_array);
                ($edge.foundation.dns_servers | sorted_array)),
            check("Foundation Load Balancer search domains"; ($flb.network_services.dns.search_domains | sorted_array);
                ($edge.foundation.dns_search_domains | sorted_array)),
            check("Foundation Load Balancer NTP"; ($flb.network_services.ntp.servers | sorted_array);
                ($edge.foundation.ntp_servers | sorted_array)),
            check("Foundation Load Balancer health"; ["TRUE"];
                [$edge.foundation.runtime.conditions[]? | select(.type == "HEALTHY") | .status]),

            # Storage and API certificate settings.
            check("Control-plane storage policy"; $requested.control_plane.storage_policy; $control_storage),
            check("Workload storage policies"; $requested.workloads.storage; $workload_storage),
            check("Kubernetes API certificate DNS names";
                ($requested.workloads.kube_api_server_options.security.certificate_dns_names | sorted_array);
                ($certificate_dns | sorted_array))
        ] as $checks |
        {
            complete: true,
            deployment_script: ($mode | tonumber),
            source: $evidence,
            supervisor_id: $id,
            datacenter: $datacenter,
            cluster: {name:$cluster_name,id:$cluster_id},
            zone: $zone_id,
            supervisor: ($supervisor | {name,config_status,kubernetes_status,apiendpoint,messages}),
            pass: ([$checks[] | select(.status == "PASS")] | length),
            fail: ([$checks[] | select(.status == "FAIL")] | length),
            error: ([$checks[] | select(.status == "ERROR")] | length),
            verified: all($checks[]; .status == "PASS"),
            checks: $checks
        }' \
        > "${SUMMARY_FILE}"

    # Print results and expected/observed values for checks that failed.
    jq -r '.checks[] | "\(.status)  \(.name)",
        (if .status != "PASS" then "  Expected: \(.expected | tojson)", "  Observed: \(.observed | tojson)",
            (.conditions[]? | "  Condition: \(.type) \(.status) \(.reason // "")") else empty end)' "${SUMMARY_FILE}"

    # Print the total for each check result.
    jq -r '"Summary: PASS=\(.pass) FAIL=\(.fail) ERROR=\(.error)"' "${SUMMARY_FILE}"

    # Return failure unless all checks passed.
    jq -e '.verified' "${SUMMARY_FILE}" >/dev/null
) 2>&1 | tee "${REPORT_FILE}"
