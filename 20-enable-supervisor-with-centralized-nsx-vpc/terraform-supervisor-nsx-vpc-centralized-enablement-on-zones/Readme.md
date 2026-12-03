<!-- date: 2026-11-09; description: Enable an NSX VPC Supervisor with discovered infrastructure references and dated Terraform reports; language: en -->
# Enable an NSX VPC Supervisor with Terraform - Supervisor enablement on zones

This VCF 9.1.1 configuration creates a vSphere zone, associates it with the selected existing compute cluster, and enables a Supervisor on that zone. The native vSphere provider (`vmware/vsphere` 2.17.2) discovers vSphere inventory and creates the zone. The RESTful provider (`magodo/restful` 0.25.2) discovers NSX project/profile paths through vCenter and submits the required NSX VPC enablement payload.

This directory is a standalone Terraform root. It does not use the `vmware/vcf` provider or a reusable Terraform module. Terraform owns the zone and Supervisor; the existing cluster and NSX networking remain outside its ownership. The lookup revision passed formatting and schema validation; no live deployment of that revision was performed during this review.

## Contents

- [Why this version is improved](#why-this-version-is-improved)
- [What was added and why](#what-was-added-and-why)
- [Automated alternatives](#automated-alternatives)
- [Requirements and files](#requirements-and-files)
- [Prepare the environment](#prepare-the-environment)
- [Run Terraform and produce output](#run-terraform-and-produce-output)
- [What is working and what is missing](#what-is-working-and-what-is-missing)
- [Issues encountered](#issues-encountered)
- [Cleanup](#cleanup)
- [Improvement](#improvement)
- [Output](#output)
- [References](#references)

## Why this version is improved

| Change | Result |
|---|---|
| Dynamic infrastructure references | Existing vSphere IDs and NSX policy paths are discovered rather than copied into configuration. |
| Scoped NSX lookup | Exactly one project and one profile within that project must match; empty paths stop enablement. |
| Native zone creation | Creates the zone, associates the discovered cluster, and deletes the zone after Supervisor removal. |
| Explicit provider workaround | REST expresses the NSX VPC edge setting missing from the pinned native resource schema. |
| Dated reports | Plan, apply and cleanup scripts save reviewable artifacts in separate daily folders. |

## What was added and why

`nsx_project_name` and `vpc_profile_name` replace fixed policy-path inputs. The returned paths feed the Supervisor payload. Addresses and desired control-plane settings remain editable deployment inputs.

The three example runner scripts were copied from `../terraform-centralized-connectivity-native` and adapted for this root's requirements and Supervisor terminology. Their Terraform command flow and dated output behavior are preserved. The sibling `save-payloads.py` writer is also reused to save the Supervisor enablement body before submission.

| Component | Responsibility |
| --- | --- |
| Native `vmware/vsphere` provider | Reads the datacenter, cluster, management network and storage policy; creates and manages the zone. |
| `magodo/restful` provider | Reads NSX project/profile information through vCenter and submits the Supervisor enablement request. |
| Ephemeral REST session | Opens a vCenter session with the configured credentials and revokes it when Terraform closes its scope. The session token is ephemeral. |
| `terraform_data.capture_supervisor` | Writes the enablement body before the POST; capture refresh is separate from Supervisor replacement. |
| `terraform_data.configuration` | Tracks the desired payload and triggers replacement of the enablement operation when the payload changes. |

### Supervisor enablement options

Both endpoints use POST and are relative to `/api/vcenter/namespace-management`.

| Option | API endpoint | Placement |
|---|---|---|
| Zones — used here | `/supervisors?action=enable_on_zones` | Zones array in the payload; the API supports one or three zones. |
| Cluster — alternative | `/supervisors/{cluster}?action=enable_on_compute_cluster` | Cluster ID in the URL; automatically creates a zone if the cluster is not already associated with one. |

This root creates one zone named by `zone_name` and passes its returned ID to Supervisor enablement. It does not implement a cluster-mode switch or a three-zone input. The cluster endpoint cannot enable a cluster whose existing zone contains multiple clusters; use the zones endpoint for that placement.

### Why this configuration cannot use vsphere_supervisor_v2

**The `vmware/vsphere` 2.17.2 implementation supports NSX VPC workload-network configuration, but cannot build the required `workloads.edge.provider = "NSX_VPC"` setting.** This is a limitation of the pinned provider for this deployment, not a general statement that native Terraform cannot enable Supervisors.

| Setting | Native provider support |
|---|---|
| Workload network `NSX_VPC` | Yes |
| Edge provider `NSX_VPC` | Missing |
| Other edge providers | Foundation, HAProxy, NSX and NSX Advanced |

**Workload network `NSX_VPC` — Yes** means the native resource accepts a `workloads.network.nsx_vpc` block. Its `buildWorkloadNetwork()` function sets the API network type to `NSX_VPC` and fills in the selected NSX project, VPC connectivity profile and private CIDRs. These settings describe the networking used by Supervisor workloads. This row confirms support for that part of the request; it does not establish support for the complete Supervisor enablement payload.

**Edge provider `NSX_VPC` — Missing** refers to the separate `workloads.edge.provider` field. The code correctly builds the NSX VPC network, but its `buildEdge()` function has no branch that sets `NSX_VPC`. It also does not infer that value from the workload-network configuration. See the [version 2.17.2 provider implementation](https://github.com/vmware/terraform-provider-vsphere/blob/v2.17.2/vsphere/internal/helper/supervisor/supervisor_helper.go#L172-L283).

A missing schema argument alone would not prove this limitation: a provider can infer API values internally. Here, inspection of both the schema and the request-building functions confirms the missing NSX VPC edge handling.

The existing enablement payload contains both the workload network type and the edge provider:

```hcl
workloads = {
  network = {
    network_type = "NSX_VPC"
    nsx_vpc = {
      nsx_project              = local.nsx_project_path
      vpc_connectivity_profile = local.vpc_profile_path
      default_private_cidrs    = var.private_cidrs
    }
  }
  edge = { provider = "NSX_VPC" }
}
```

This is an excerpt from the REST payload, not a complete `vsphere_supervisor_v2` resource.

Inspection with `terraform providers schema -json` on 2026-11-09 showed that the native resource's `workloads.edge` block exposes only `id` as an attribute, alongside the `foundation`, `haproxy`, `lb_address_range`, `nsx` and `nsx_advanced` nested blocks. It has no configurable `provider` attribute. Setting the network type alone does not express the separate edge-provider requirement.

The [version 2.17.2 resource documentation](https://raw.githubusercontent.com/vmware/terraform-provider-vsphere/v2.17.2/docs/resources/supervisor_v2.md) shows vSphere workload networking with the Foundation Load Balancer, which is a different configuration from this NSX VPC deployment. Its example also includes an explicit edge `provider` argument that disagrees with the installed schema. The schema determines which arguments Terraform accepts. The same documentation also states that update and import are unsupported; those are additional lifecycle limitations, not the reason for the REST workaround.

The configuration therefore uses `restful_operation.supervisor` to send the required payload to `POST /api/vcenter/namespace-management/supervisors?action=enable_on_zones`. Reassess the native resource when evaluating a newer provider release, checking its installed schema and deployment behavior before migrating existing state.

## Automated alternatives

These example scripts run from this directory. Plan and apply are sequential; cleanup is separate.

| Script | What it does | Command |
|---|---|---|
| [01-plan.sh](01-plan.sh) | Save a reviewable plan and managed provider values | `bash ./01-plan.sh` |
| [02-apply.sh](02-apply.sh) | Apply the reviewed same-day plan and export state and outputs | `bash ./02-apply.sh` |
| [03-destroy.sh](03-destroy.sh) | Delete the managed Supervisor and zone, and save the deletion plan and state | `bash ./03-destroy.sh` |

Apply and cleanup execute saved plans without an additional interactive confirmation. Cleanup generates and applies its destroy plan in the same run.

## Requirements and files

| Requirement | Details |
| --- | --- |
| Platform | VCF 9.1.1 with vCenter and prepared NSX VPC centralized connectivity. |
| Terraform | Version >= 1.11.0 and < 2.0.0 on macOS, Linux or Windows. |
| Providers | `vmware/vsphere` 2.17.2 and `magodo/restful` 0.25.2, pinned in configuration and selected in the lock file. |
| Connectivity | HTTPS access to vCenter and provider download access during initialization, or an existing provider mirror/cache. |
| Account | vCenter inventory read access, zone create/delete and cluster-association permissions, and permission to enable Supervisor and use its dependencies. NSX project discovery requires `System.Read`. |
| Inventory | Existing datacenter, cluster, management port group and storage policy; Terraform creates the zone. |
| NSX networking | Existing project and centralized VPC connectivity profile with the required north/south services, SNAT and IP blocks. |
| Addressing | Reserved management addresses, reachable gateway/DNS/NTP, and suitable private VPC and Kubernetes service ranges. |
| Payload capture | Python 3 available as `python3` on PATH, including when running Terraform directly. |
| Runner | The example scripts require macOS/Linux Bash, jq, tee and standard utilities. Direct Terraform also supports Windows. |
| Local storage | Write access for downloaded providers, state and plans. Keep credentials, state and plan files private. |

| File | Purpose |
| --- | --- |
| [providers.tf](providers.tf) | Terraform requirements, provider versions and vCenter authentication. |
| [variables.tf](variables.tf) | Input types and descriptions; the password is marked sensitive. |
| [terraform.tfvars](terraform.tfvars) | Environment-specific connection details, inventory selectors and desired settings. |
| [main.tf](main.tf) | Inventory discovery, lookup checks, session handling, enablement payload and deletion behavior. |
| [outputs.tf](outputs.tf) | Zone ID, Supervisor ID and payload output directory. |
| [save-payloads.py](save-payloads.py) | Reused JSON writer; saves the enablement body with private permissions. |
| [.terraform.lock.hcl](.terraform.lock.hcl) | Selected provider versions and package checksums. |

The scripts use this root's default local `terraform.tfstate`; they do not use the sibling root's `terraform-native.tfstate`.

## Prepare the environment

Edit `terraform.tfvars` before planning. Its supplied values describe one lab; adjust them for your environment. Keep deployment values in this file rather than adding defaults to `variables.tf` or environment-specific constants to `main.tf`.

| Input | What to configure |
| --- | --- |
| `vcenter`, `username`, `password` | vCenter hostname and account credentials. |
| `allow_unverified_ssl` | Whether to skip certificate verification; set false when the vCenter certificate is trusted. |
| `datacenter_name`, `cluster_name` | Existing datacenter and cluster names. The cluster lookup is scoped to the datacenter. |
| `zone_name` | Name of the new zone; Terraform associates it with the discovered `cluster_name`. |
| `management_network_name` | Existing management network name within the selected datacenter. |
| `storage_policy_name` | Existing policy used for control-plane, ephemeral and image storage. |
| `nsx_project_name` | Existing NSX project display name. |
| `vpc_profile_name` | Existing connectivity profile display name within that project. |
| `supervisor_name` | Desired Supervisor name. |
| `control_plane_size`, `control_plane_count` | Desired control-plane size and VM count. |
| `management_first_ip`, `management_ip_count` | First address and size of the reserved management range, including upgrade capacity. |
| `management_gateway` | Management gateway address with CIDR prefix. |
| `mgmt_dns_servers`, `mgmt_ntp_servers` | DNS and NTP servers for the Supervisor control-plane management network. |
| `wkld_dns_servers`, `wkld_ntp_servers` | DNS and NTP servers for the Supervisor workload network. |
| `search_domains` | Shared DNS search domains for the management and workload networks. |
| `api_dns_names` | DNS names for the Supervisor API certificate. |
| `private_cidrs` | Desired private VPC ranges, expressed as objects with `address` and `prefix`. |
| `service_first_ip`, `service_ip_count` | First Kubernetes service address and range size. |

Resource names are selectors. Terraform discovers IDs and NSX policy paths from the environment. Do not replace the name inputs with copied IDs or paths. The NSX lookup requires exactly one project and exactly one matching profile within it; missing, duplicate or empty-path results stop enablement. IP ranges and desired sizing remain explicit deployment inputs.

From the parent networking directory:

```bash
# Enter this standalone Terraform root.
cd terraform-enable-supervisor
```

The native zone resource creates a new zone; it does not automatically adopt an existing zone with the same name. For a previous deployment that reused a zone, review the existing zone and Terraform state before applying this revision. Resolve ownership/adoption first rather than deleting an in-use zone or retrying a duplicate create. No state migration is performed by this code change.

Run the remaining commands here. Preserve existing state. A fresh state does not automatically adopt an already-enabled Supervisor. Do not manage the same Supervisor from independent Terraform states.

## Run Terraform and produce output

### 1. Initialize and validate

```bash
# Initialize the local backend and pinned providers.
terraform init -input=false

# Check Terraform formatting.
terraform fmt -check

# Validate against provider schemas.
terraform validate
```

These checks do not prove target inventory exists or that vCenter accepts the deployment settings. This root has no Terraform test suite.

### 2. Review a fresh plan

```bash
# Save the current Supervisor deployment plan.
bash ./01-plan.sh
```

Inspect `output-YYYY-MM-DD/01-plan/plan.txt`. Expect native zone creation for a new deployment. The new zone ID may remain unknown until apply; payload capture waits for zone creation before writing the complete JSON and enabling Supervisor. Check the zone, NSX paths, address ranges and resource actions. Changes to the tracked payload trigger replacement of the Supervisor operation, including deletion. Discard old saved plans after changing configuration and create a fresh plan. Each fresh plan refreshes the local capture resource; this alone does not replace the Supervisor. Only changes to the separate tracked enablement configuration trigger Supervisor replacement.

### 3. Apply and inspect

```bash
# Apply the reviewed same-day plan and export results.
bash ./02-apply.sh

# Display the recorded Supervisor and zone identifiers.
terraform output
```

The script reads today's saved plan. If the date changed, create and review a new plan. Terraform writes the payload before the enablement operation. A capture failure stops the dependent POST. Terraform records API acceptance and the returned Supervisor ID; it does not wait for creation readiness.

In vCenter Workload Management, locate the configured Supervisor and verify that configuration finishes and its status becomes Running. Check control-plane and embedded service health separately before deploying workloads.

Direct `terraform plan` and interactive `terraform apply` remain available, but do not produce the scripts' dated reports.

## What is working and what is missing

| Area | Boundary |
|---|---|
| Lookup and payload configuration | Formatting and schema validation passed on 2026-11-09; the revised lookup has not been validated with a live plan/apply. |
| Native Supervisor resource | Pinned 2.17.2 cannot express the required edge provider; REST is used for enablement. |
| Readiness | Apply records API acceptance; Supervisor and service readiness require separate checks. |
| Drift | The REST operation does not read remote Supervisor configuration to detect external changes. |
| Updates | Payload changes trigger replacement; this root is not an in-place upgrade or scaling workflow. |
| Adoption | Existing Supervisors are not automatically imported; preserve or recover the original state. |
| Native zone creation | Configured with `vsphere_zone`; creation and deletion have not been exercised live in this revision. |
| Payload capture | Runs during apply, including direct Terraform apply; planning resolves the location but does not write the payload. An unchanged Supervisor can receive a refreshed local capture without another POST. |
| Runner evidence | Shell syntax checks do not prove deployment or cleanup succeeds. |

## Issues encountered

The pinned native resource's documentation example includes an edge `provider` argument absent from its installed schema. The schema inspection and REST workaround are explained above. No new live deployment or cleanup result is claimed for the copied scripts.

| Symptom | Check or action |
| --- | --- |
| Project or profile lookup fails | Check display names and account visibility. The profile must belong to the selected project and each name must match exactly one result. |
| Zone creation or association fails | Check zone-name conflicts, cluster eligibility and zone-management permissions. |
| Zone deletion reports remaining cluster associations | Run `03-destroy.sh`; inspect `association-remove.json` for `failed_clusters`. Cleanup stops before zone deletion on an unsuccessful removal or nonempty membership. |
| Inventory lookup fails | Check resource names, datacenter scope and permissions. |
| Authentication or TLS error | Check vCenter hostname, credentials, certificate trust and `allow_unverified_ssl`. |
| Unsupported `provider` argument in the native resource | Confirm the installed provider version and schema; this root uses REST for the required NSX VPC edge setting. |
| Apply succeeds but Supervisor is configuring | Check vCenter status and service health; this root does not wait for creation readiness. |
| Plan proposes replacement | Inspect changes to the tracked payload; replacement deletes and recreates the Supervisor operation. |
| Supervisor already exists but state is missing | Inspect vCenter and recover the original state before retrying; this root does not automatically adopt it. |
| No-change plan after an external change | The REST operation does not read remote Supervisor configuration to detect drift. Verify live state separately. |

## Cleanup

```bash
# Delete the managed Supervisor and zone and save the deletion plan, log and state.
bash ./03-destroy.sh
```

The script saves the initial state, then creates and applies a targeted Supervisor destroy plan without another prompt. The REST resource deletes the recorded Supervisor and polls its summary until HTTP 404, treating HTTP 200 as pending. The Python helper `remove-zone-association.py` reads evaluated connection settings from the private plan export and the owned zone and cluster IDs from current Terraform state. It removes only managed cluster associations, checks `success` and `failed_clusters` even for HTTP 200, and verifies empty live membership. Only then does the script create and apply a fresh destroy plan for the remaining zone and local Terraform resources. The existing compute cluster, management network, storage policy and NSX dependencies are retained. Review downstream workloads before removing their Supervisor.

Cleanup stops on failure. Inspect its logs and resolve the cause before rerunning; a rerun creates a fresh plan for remaining resources. `completed.txt` records successful Terraform apply and state export, not independent live inventory verification. Use this runner for cleanup: plain `terraform destroy` bypasses the association response checks. The pinned provider can discard an association-removal failure returned inside an HTTP 200 response and then fail to delete the nonempty zone. A rerun also supports the partial-failure state where only the zone remains; no state removal or Supervisor recreation is needed.

## Improvement

Next validate the revised lookups with a live plan, then verify Supervisor readiness after an authorized deployment. Evaluate newer native provider releases for the missing edge-provider setting before considering a state migration. Keep these live checks separate from syntax and schema validation.

## Output

Scripts use UTC dates in `output-YYYY-MM-DD/<script-name>/`, relative to this Terraform root, and reuse matching same-day files. These are generated artifact locations, not evidence that the scripts have run.

| Directory | Main files |
|---|---|
| `terraform-enable-supervisor/` | `supervisor-enable.json` — full enablement request body, saved before POST during apply |
| `01-plan/` | `plan.tfplan`, `plan.txt`, `plan.json`, `provider-values.json` |
| `02-apply/` | `apply.txt`, `state.json`, `outputs.json` |
| `03-destroy/` | `state-before.json`, `supervisor-destroy.tfplan`, `supervisor-destroy-plan.txt`, `supervisor-destroy-plan.json`, `supervisor-destroy.txt`, `state-after-supervisor.json`, `association-cleanup.txt`, `association-before.json`, `association-remove.json` (when removal is needed), `association-after.json`, `destroy.tfplan`, `destroy-plan.txt`, `destroy-plan.json`, `destroy.txt`, `state-after.json`, `completed.txt` |

`provider-values.json` contains planned managed-resource values and unknown-value markers; it is not a capture of actual API requests. `outputs.json` contains `zone_id`, `supervisor_id` and `payload_output_directory`. Terraform's local `terraform.tfstate` remains authoritative; `.terraform/` stores initialization metadata and downloaded providers.

New artifacts use restrictive permissions and may contain credentials. The local `.gitignore` excludes `terraform.tfvars`, Terraform state, binary plans and all `output-*/` directories. Keep these files private when sharing the directory.

Plan/apply scripts clear their exports before each attempt. Cleanup clears `completed.txt` first; other artifacts from an earlier same-day cleanup may remain if a later run fails before rewriting them. Check logs and the completion marker before interpreting reports. No separate readiness report is generated.

The payload writer stores `output-YYYY-MM-DD/terraform-enable-supervisor/supervisor-enable.json` using the same JSON object supplied to the REST resource. It excludes session tokens and authentication headers. The UTC date is resolved once during planning with native `plantimestamp()` and `formatdate()` functions and retained by a saved plan; the same-day runner requires replanning after the date changes. Captures remain after destroy. A file proves capture, not successful submission or Supervisor readiness. DELETE has no request body, and this change does not add a separate deletion-request export.

## References

- [vSphere API: enable Supervisor on zones](https://developer.broadcom.com/xapis/vsphere-automation-api/latest/api/vcenter/namespace-management/supervisors__action=enable_on_zones/post/) — enablement endpoint and request contract. This online reference tracks the latest API; the implementation was also checked against the local VCF 9.1.1 specification.
- [vSphere API: enable Supervisor on a compute cluster](https://developer.broadcom.com/xapis/vsphere-automation-api/latest/api/vcenter/namespace-management/supervisors/cluster__action=enable_on_compute_cluster/post/) — cluster enablement endpoint and request contract. This online reference tracks the latest API; the endpoint behavior was also checked against the local VCF 9.1.1 specification.
- [VMware vSphere provider 2.17.2: vsphere_supervisor_v2 documentation](https://github.com/vmware/terraform-provider-vsphere/blob/v2.17.2/docs/resources/supervisor_v2.md) — resource configuration and lifecycle limitations; see the installed-schema discrepancy described above.
- [Terraform Registry: vsphere_supervisor_v2 (vSphere provider 2.17.2)](https://registry.terraform.io/providers/vmware/vsphere/2.17.2/docs/resources/supervisor_v2) — Terraform resource documentation and configuration reference.
