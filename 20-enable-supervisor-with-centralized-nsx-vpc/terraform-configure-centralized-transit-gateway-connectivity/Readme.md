<!-- date: 2026-11-21; description: Centralized connectivity Terraform deployment and debugging; language: en -->
# Configure NSX VPC Networking with a Dedicated Centralized Transit Gateway

`terraform-configure-centralized-transit-gateway-connectivity` is the mixed native/REST VCF 9.1.1 implementation. It uses `vmware/nsxt` 3.12.1, `vmware/vsphere` 2.17.1, `Mastercard/restapi` 2.0.1 and `hashicorp/external` 2.3.5. Python helpers discover resource references and save JSON. The [native project](../terraform-configure-centralized-transit-gateway-connectivity-native/Readme.md) is a separate native-only implementation with its own backend and output scripts.

**Historical run before the dedicated-gateway change:** deployment and destroy completed on 2026-11-09; all 21 cleanup checks passed at that time. Its managed state was empty and shared gateway/profile objects were retained. These historical results do not establish current resource availability or validate the dedicated-gateway configuration. Do not apply this mixed project over resources managed by the native project's state.

## Contents

- [Project files](#project-files)
- [Prerequisites](#prerequisites)
- [Configure deployment inputs](#configure-deployment-inputs)
- [Dedicated transit gateway](#dedicated-transit-gateway)
- [Provider comparison: mixed and native Terraform](#provider-comparison-mixed-and-native-terraform)
- [Automated alternatives](#automated-alternatives)
- [Run Terraform and produce output](#run-terraform-and-produce-output)
- [Verify the deployment](#verify-the-deployment)
- [Historical verification on 2026-11-09](#historical-verification-on-2026-11-09)
- [Troubleshooting](#troubleshooting)
- [What is not working or missing](#what-is-not-working-or-missing)
- [Output](#output)
- [Destroy and debugging results — 2026-11-09](#destroy-and-debugging-results--2026-11-09)
- [Destroy the current deployment](#destroy-the-current-deployment)
- [References](#references)

## Project files

| File | Purpose |
|---|---|
| `providers.tf` | Provider versions and authentication |
| `variables.tf`, `terraform.tfvars` | Input declarations and editable environment settings |
| `main.tf` | Infrastructure resources and output capture resources |
| `outputs.tf` | Deployed references and output location |
| `discover-nsx.py` | Paginated inventory discovery with unique-match checks |
| `save-payloads.py` | Save private JSON artifacts |
| `terraform.tfstate` | Local deployment state, created when Terraform writes state; preserve it |
| [Deployment-Inputs.md](Deployment-Inputs.md) | Grouped input reference with lab examples |
| [Deployment-Inputs.txt](Deployment-Inputs.txt) | Plain-text input reference |

## Prerequisites

| Requirement | Details |
|---|---|
| Workstation | macOS/Linux with Bash, Terraform >= 1.7 and < 2.0, Python 3, jq and tee. |
| Access | HTTPS access to vCenter and NSX, with permissions to discover inventory and manage the deployment resources. |
| vSphere foundation | Existing datacenter, compute cluster, datastore, distributed switch and Edge management port group. |
| NSX foundation | Registered vCenter, organization/project, site/enforcement point, host TEP IP pool, overlay and VLAN transport zones, and the named Edge HA profile. |
| Network preparation | Management IPs, DNS/NTP services, TEP VLAN 204, external VLAN 206 and upstream BGP peering must suit the target environment. |
| Local files | Review `terraform.tfvars`; retain `.terraform.lock.hcl` and the local `terraform.tfstate` when present. |

## Configure deployment inputs

Edit [terraform.tfvars](terraform.tfvars) using [Deployment-Inputs.md](Deployment-Inputs.md). The supplied addresses and names are lab examples. Review management access, placement, IP blocks, port groups, Edge addresses, routing and scope selectors together.

The Edge cluster selects `nsx-default-edge-high-availability-profile` by default. To select a different existing profile, add this top-level input to `terraform.tfvars` with its exact display name:

```hcl
edge_ha_profile_name = "nsx-default-edge-high-availability-profile"
```

The native NSX data source resolves the profile and verifies that it belongs to the discovered enforcement point. The REST cluster payload uses its path as `edge_cluster_profile`.

## Dedicated transit gateway

Set these desired values in the existing `names` object in `terraform.tfvars`:

```hcl
  transit_gateway    = "Centralized TGW"
  transit_gateway_id = "mgmt-vpc-centralized-tgw"
```

Terraform creates this gateway in the discovered project, configures its centralized child, attaches the gateway connection, and points the named VPC connectivity profile to it. It configures `TGW_STATIC` redistribution and explicit SNAT allocation. The default gateway and default connectivity profile receive no writes from the new configuration. Select the named profile when creating VPCs that need this connectivity.

The discovery helper resolves existing foundation resources only. It does not query transit gateways or connectivity profiles. The `scopes` object selects the organization, project, site and enforcement point; configure the new gateway name and ID under `names`.

Both implementations can express the dedicated gateway and centralized configuration with `ACTIVE_STANDBY`; gateway creation alone is not a reason to use REST. This implementation retains REST for the additional settings described below, explicit project paths and the existing hierarchical child cleanup. Terraform removes the attachment and named profile before the centralized child and dedicated gateway, then removes their remaining dependencies.

This is a greenfield configuration change, not an automatic migration of existing VPCs or Terraform state. If an older state contains `restapi_object.default_profile` or `restapi_object.centralized_config` targeting the default gateway, review its cleanup and dependencies before applying. Do not apply an old saved plan. 

## Provider comparison: mixed and native Terraform

This project uses **four providers**. The [native project](../terraform-configure-centralized-transit-gateway-connectivity-native/Readme.md) uses **two**.

| Provider | This project | Native project | Role |
|---|---|---|---|
| `vmware/vsphere` 2.17.1 | Used | Used | Discover vSphere inventory and create Edge uplink distributed port groups. |
| `vmware/nsxt` 3.12.1 | Used | Used | Manage NSX through typed Terraform resources and data sources. |
| `Mastercard/restapi` 2.0.1 | Used | Not used | Manage selected NSX objects through API paths and JSON payloads. |
| `hashicorp/external` 2.3.5 | Used | Not used | Run Python discovery to resolve existing NSX resource references. |

Python is a runtime dependency, not a provider. This project also uses Terraform's built-in `terraform_data` resources to invoke its payload-saving helper.

### Which provider manages the infrastructure?

| Resource or operation | This project | Native project |
|---|---|---|
| vSphere inventory and Edge uplink port groups | `vmware/vsphere` | `vmware/vsphere` |
| NSX inventory discovery | `hashicorp/external` with Python | `vmware/nsxt` data sources |
| IP blocks, uplink profile and VLAN segment | `vmware/nsxt` | `vmware/nsxt` |
| Edge transport nodes and Edge cluster | `Mastercard/restapi` | `vmware/nsxt` |
| Tier-0, locale service and BGP configuration | `Mastercard/restapi` | `vmware/nsxt` |
| Tier-0 external interfaces and BGP neighbor | `vmware/nsxt` | `vmware/nsxt` |
| Gateway connection and transit-gateway attachment | `vmware/nsxt` | `vmware/nsxt` |
| Dedicated transit gateway and centralized configuration | `Mastercard/restapi` | `vmware/nsxt` |
| VPC connectivity profile | `Mastercard/restapi` | `vmware/nsxt` |
| Edge and external router-port realization waits | `vmware/nsxt` data sources | `vmware/nsxt` data sources |

### What configuration differs?

Both projects target the same topology and use matching lab network values. These are the differences in the configuration they manage:

| Setting | This project | Native project |
|---|---|---|
| Transit-route redistribution into BGP | Configures `TGW_STATIC` through the REST locale-service payload. | Does not configure the rule; ignores `redistribution_config`. |
| Edge NTP servers | Configured through REST. | Not configured. |
| Edge DNS search domains | Configured through REST. | Not configured. |
| Default outbound SNAT | Enabled; explicitly selects the external IP block with `auto_snat_ip_block`. | Enabled; does not explicitly select the SNAT allocation block. |

Both projects select `nsx-default-edge-high-availability-profile` by name and wait for external router-port realization before creating the BGP neighbor. These settings match.

### Why use REST resources here?

The REST provider lets this project manage the redistribution rule, Edge NTP/search domains and SNAT allocation block in Terraform. The project supplies the API paths, JSON fields and custom cleanup requests. Terraform tracks these resources in state.

The native project delegates NSX configuration and deletion to the NSX provider. It has fewer dependencies and typed resource configuration, but leaves transit-route redistribution, Edge NTP/search domains and explicit SNAT block selection unmanaged. A successful native apply does not create those missing settings.

The projects use separate state files: `terraform.tfstate` here and `terraform-native.tfstate` in the native directory. Their current inputs target the same infrastructure, so changing implementations requires an explicit state and ownership migration.

## Automated alternatives

Use the existing scripts from this directory after reviewing `terraform.tfvars`:

| Script | What it does | Run from this directory |
|---|---|---|
| [01-plan.sh](01-plan.sh) | Saves a plan and JSON resource values | `bash ./01-plan.sh` |
| [02-apply.sh](02-apply.sh) | Applies the reviewed same-day plan without another prompt | `bash ./02-apply.sh` |
| [03-destroy.sh](03-destroy.sh) | Saves and immediately applies a destroy plan, including the dedicated gateway | `bash ./03-destroy.sh` |

The scripts create their dated output directories automatically. Script 02 applies the reviewed same-day plan without another prompt. Script 03 saves and immediately applies a destroy plan. Same-day runs overwrite matching files; keep plans and state private because they can contain credentials.

## Run Terraform and produce output

Run these commands from this directory using Bash on macOS/Linux. Review `terraform.tfvars` first and preserve `terraform.tfstate` and `.terraform.lock.hcl`.

### 1. Initialize and validate

```bash
# Initialize the local backend and pinned providers.
terraform init -input=false

# Check Terraform formatting.
terraform fmt -check

# Validate against provider schemas.
terraform validate
```

This directory does not currently contain Terraform test files, so `terraform test` is not included as a validation step. Schema validation does not test live networking or resource lifecycle behavior.

### 2. Review a fresh plan

```bash
# Save the current deployment plan.
bash ./01-plan.sh
```

Inspect `output-YYYY-MM-DD/01-plan/plan.txt`. For a new deployment, expect creation of the dedicated gateway and references to it from the attachment and profile. Do not apply unexpected changes to shared objects. Discard old saved plans after changing this configuration. Plan and apply on the same local date; if the date changes, generate and review a fresh plan.

### 3. Apply and inspect

```bash
# Apply the reviewed same-day plan and export results.
bash ./02-apply.sh
```

Inspect `apply.txt`, `state.json` and `outputs.json` under `output-YYYY-MM-DD/02-apply/`. The `transit_gateway_path` output must identify `mgmt-vpc-centralized-tgw`; verify that the named profile and attachment reference that path. Python payload captures are written automatically under `output-YYYY-MM-DD/terraform-centralized-connectivity/`.

If apply fails, inspect `apply.txt`, preserve the active state, resolve the cause, and generate a fresh plan before retrying. Terraform may already have changed infrastructure. A successful apply does not establish BGP, route redistribution, SNAT or workload reachability. Repeat plans may still show the REST response and capture-timestamp changes described below.

## Verify the deployment

After a successful apply, inspect the declared resource paths:

```bash
# Display the dedicated transit gateway path.
terraform output -raw transit_gateway_path

# Display the named VPC connectivity profile path.
terraform output -raw connectivity_profile_path

# Display the Edge cluster path.
terraform output -raw edge_cluster_path
```

| Check | Expected result |
|---|---|
| Transit gateway and profile | Gateway path ends in `mgmt-vpc-centralized-tgw`; the named profile and attachment reference that gateway. |
| Edge cluster HA profile | Cluster uses the path resolved for `edge_ha_profile_name`. |
| Edge readiness | Both appliances have management addresses and TEP addresses, and the Edge cluster is healthy. |
| External interfaces | Both router ports reach `REALIZED`; Terraform waits for this before creating the BGP neighbor. |
| BGP and routing | Sessions establish on both Edges; `TGW_STATIC` redistribution is configured and expected workload routes are advertised when present. |
| SNAT | The profile enables default SNAT and references the external block; verify egress from a workload using this profile. |

Terraform outputs identify resources recorded in state. Use NSX operational views to verify current Edge, routing and NAT status.

## Historical verification on 2026-11-09

These results describe the earlier default-gateway implementation, not the current dedicated-gateway code.

| Check | Result |
|---|---|
| Initialization and schema validation | Passed |
| Live infrastructure apply after recovery | Passed |
| Both Edge transport nodes | NSX reported NODE_READY, SUCCESS, configuration complete at 100% |
| Both BGP sessions | ESTABLISHED; one received prefix each; zero advertised prefixes at inspection |
| Output captures | 22 JSON artifacts parsed successfully before the subsequent BGP status capture |
| Existing gateway | Reused; no parent gateway deletion |
| Second apply | 17 added, 9 changed, 9 destroyed; all nine destroyed objects were local capture records, not infrastructure |

BGP establishment does not prove live BFD, workload NAT, TEP reachability or end-to-end workload traffic. Zero advertised prefixes alone is not treated as a failure. Those operational checks remain outstanding.

## Troubleshooting

| Issue | Diagnosis and resolution |
|---|---|
| Plan failed on deleted port groups `dvportgroup-62` and `dvportgroup-63` | Copied historical state referenced objects vCenter confirmed deleted. Backed up state and removed only the two stale port-group entries. Terraform recreated the groups as `dvportgroup-125` and `dvportgroup-126`. |
| First apply returned many `Provider produced inconsistent final plan` errors | Whole provider objects were copied into `terraform_data.input`; optional fields changed from null to empty values during creation. Infrastructure creation completed, but several output capture resources failed. |
| Capture failure corrected | Changed the eight native provider-value captures to JSON strings before storing them in `terraform_data.input`, and wrote those strings directly through the saver. Incremented `main.tf` version and backed it up. Validation and recovery apply succeeded. |
| Edge realization appeared to wait | Both nodes spent several minutes registering. NSX first reported 55% registration progress, then 100% SUCCESS; this was deployment progress, not a hang. |
| Restricted execution prevented provider loading | A sandboxed `terraform show` could not start provider plugins. It succeeded with the required execution permissions; no provider reinstall was needed. |
| Deprecated `edge_cluster_member_index` warning | The interface capture now exports explicit supported fields and omits the deprecated attribute. Interface deployment settings are unchanged; regenerate saved plans to use the corrected capture. |
| Historical verification plan was not a no-op | It proposed nine REST updates and replacement of 17 local capture records. REST state includes server-added/default fields absent from desired JSON; capture timestamps also intentionally change every run. This plan was inspected, not applied again. |
| Earlier README no longer matched the directory | It documented native-only providers, a different backend and wrapper files absent from the renamed mixed-provider copy. Replaced with this current record; prior document retained in the backup folder. |

### Earlier related issues and their applicability

These incidents occurred before the successful mixed-provider run. They are retained as history and must not be interpreted as current failures in the deployed configuration.

| Earlier issue | Outcome and relevance |
|---|---|
| Script 15 BGP readiness timed out after 60 seconds with curl 28 / HTTP 000 | The earlier check was inconclusive. The latest Terraform debugging run separately retrieved two ESTABLISHED sessions; it does not establish that every earlier timeout cause was resolved. |
| Script 15 returned HTTP 503 with `MANAGER:DOWN` | NSX reported a service-availability problem; later requests in that earlier log succeeded. Do not treat such responses as payload mismatches. |
| Native-only rewrite lacked TGW_STATIC/INTER_VRF_STATIC, Edge NTP/search domains and explicit SNAT block selection | Those were limits of the pinned native-resource approach. The current mixed implementation uses REST for additional configuration; native-only validation results do not establish coverage for this directory. |
| Native transport-zone type validation rejected `OVERLAY` | Native lookup validation was adjusted to the installed enum. The current Python helper filters the API's `transport_zone_type` field instead; do not copy native enum checks into that API field. |
| Native Edge cluster required an HA profile path | The native rewrite added HA-profile discovery. The current REST cluster workflow also discovers the named HA profile and includes its path in the payload. |
| Native transit-gateway HA mode rejected `ACTIVE` | The installed provider required `ACTIVE_ACTIVE` or `ACTIVE_STANDBY`; the native rewrite used `ACTIVE_STANDBY`. Current REST payloads use the configured HA mode. |
| Mock import failed, followed by unknown-value errors | Explicit imported-resource and Edge-cluster overrides made the earlier native mock test pass. These were test-fixture problems, not live NSX failures. That test suite is absent from this renamed copy. |
| Backend reconfiguration left the earlier legacy state file empty | Both legacy files were restored and verified byte-for-byte from the preserved copy. That occurred during the native rewrite. The current directory uses its active default local state and must not follow the earlier separate-backend instructions. |
| Raw API payloads were unavailable from native resource outputs | Still relevant: provider-value exports are not exact HTTP payloads. REST captures are configured bodies, potentially augmented by provider revision handling. |
| Git-based change review was unavailable | The working directory was not a Git repository. Direct inspection and adjacent backups were used. |
| Python `__pycache__` appeared | It contained generated bytecode and was removed. It may be regenerated by Python and is not a Terraform state or configuration file. |
| Shell heredoc failed in the read-only execution sandbox | The authoring environment could not create its temporary file. Retried with the required permissions; this was not an infrastructure or Terraform configuration error. |

## What is not working or missing

- Clean repeat plans: REST response normalization and timestamp-triggered capture replacement still produce changes. Configuration drift detection has not been disabled to conceal this.
- Tests proving greenfield output capture behavior after the fix: recovery succeeded against already-created resources; a fresh deployment was not repeated.
- A portable automated test suite in this renamed directory: no test directory is currently present.
- Comprehensive live verification of BFD, NAT, physical VLAN/MTU, TEP and workload traffic.
- Automatic structured completion/failure manifests and failed-apply state exports. Script 02 exports state only after a successful apply. Script 03 records a completion marker after successful cleanup and state export.
- Native provider captures are provider values, not exact HTTP request bodies. REST captures contain configured request data; revision handling and provider behavior may affect the wire request.
- A fully automatic wait for asynchronous Edge VM deletion before port-group removal. Teardown succeeded with the documented retry; the final verification passed 21 checks.

## Output

The scripts and Python helper create the following files under `output-YYYY-MM-DD/`. No manual output-directory preparation is needed.

| Directory | Files | Purpose |
|---|---|---|
| `01-plan/` | `plan.txt`, `plan.tfplan`, `plan.json`, `provider-values.json` | Reviewable deployment plan and resource input values |
| `02-apply/` | `apply.txt`, `state.json`, `outputs.json` | Apply log and exports produced after a successful apply |
| `03-destroy/` | `state-before.json`, `destroy-plan.txt`, `destroy.tfplan`, `destroy-plan.json`, `destroy.txt`, `state-after.json`, `completed.txt` | State snapshots, cleanup plan and log; completion marker written after successful cleanup and state export |
| `terraform-centralized-connectivity/` | `*-data.json`, `*-destroy_data.json`, `*-provider-values.json` | Configured REST bodies and native provider-value captures from the Python helper |


## References

| Reference | What it covers |
|---|---|
| [Broadcom PolicyEdgeCluster API](https://developer.broadcom.com/xapis/nsx-t-data-center-rest-api/latest/types_PolicyEdgeCluster.html) | Edge cluster fields, including `edge_cluster_profile`; this API reference follows the latest published documentation. |
