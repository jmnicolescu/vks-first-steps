<!-- date: 2026-11-09; description: Dedicated NSX centralized transit gateway with native Terraform providers; language: en -->
# Deploy NSX VPC centralized connectivity - Native NSX VPC Centralized Connectivity

This VCF 9.1.1 configuration uses the native NSX Terraform provider (`vmware/nsxt` 3.12.1) and the native vSphere Terraform provider for vCenter (`vmware/vsphere` 2.17.1). It creates a dedicated Centralized Transit Gateway named `Centralized TGW` with resource ID `mgmt-vpc-centralized-tgw`. The named connectivity profile and Tier-0 gateway attachment use that gateway. The Default Transit Gateway and default connectivity profile are not deployment targets.

The dedicated-gateway revision has not been deployed. Earlier shared-gateway deployment and cleanup observations are historical and do not validate this lifecycle.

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
| Dedicated gateway | Terraform owns its creation, centralized configuration and deletion. |
| Direct centralized configuration | Removes the optional service toggle and dynamic block. |
| Native resource relationships | The attachment, profile and output reference the dedicated gateway path. |
| Native cleanup | Direct Terraform destroy plan and apply; no Python helper or manual state removal. |
| Native discovery | Existing placement, project, zones, TEP pool and HA profile are resolved by name, with relationship checks. |

## What was added and why

`names.transit_gateway` replaces `discovery.transit_gateway_name`. Set the display name with `names.transit_gateway` in `terraform.tfvars`; the configured example is `Centralized TGW`. The separate `names.transit_gateway_id` retains the stable resource ID `mgmt-vpc-centralized-tgw`. The gateway uses the deployment Edge cluster and `routing.transit_gateway_ha_mode`. Default SNAT remains controlled by `default_outbound_nat_enabled`.

A `removed` block with `destroy = false` releases the old `nsxt_policy_transit_gateway.existing` address if it appears in legacy native state. This is a compatibility safeguard, not a migration of existing shared-gateway services or workloads. There is no gateway import or `prevent_destroy` rule in the new deployment.

## Automated alternatives

These example scripts run from this directory. Plan and apply are sequential; cleanup is separate.

| Script | What it does | Command |
|---|---|---|
| [01-plan.sh](01-plan.sh) | Save a reviewable plan and provider values | `bash ./01-plan.sh` |
| [02-apply.sh](02-apply.sh) | Apply the same-day saved plan and export state | `bash ./02-apply.sh` |
| [03-destroy.sh](03-destroy.sh) | Delete owned resources and save state | `bash ./03-destroy.sh` |

Apply and cleanup execute saved plans without an additional interactive confirmation.

## Requirements and files

| Requirement | Details |
|---|---|
| Target | VCF 9.1.1 / NSX 9.1; user-created transit gateways require NSX 9.1 or later. |
| Terraform | >= 1.7, < 2.0; providers pinned in `providers.tf`. |
| Native NSX provider | `vmware/nsxt` 3.12.1 manages NSX discovery, Edge infrastructure, Tier-0 routing, the transit gateway and connectivity profile. |
| Native vCenter provider | `vmware/vsphere` 2.17.1 discovers vSphere placement and networks and creates distributed port groups in vCenter. |
| Inventory | vSphere placement/network resources, registered vCenter, NSX project, transport zones, host TEP pool and Edge HA profile. |
| Access | NSX/vCenter deployment permissions; Edge cluster must be authorized for the selected project. |
| Runner | macOS/Linux Bash, jq and tee. |
| Local storage | Write access for provider initialization, state, backups and dated output. Plans and state may contain secrets. |

| File | Purpose |
|---|---|
| `providers.tf` | Provider settings and `terraform-native.tfstate` backend |
| `variables.tf`, `terraform.tfvars` | Typed inputs and editable deployment values |
| `main.tf`, `outputs.tf` | Discovery, resources and returned references |
| `tests/configuration.tftest.hcl` | Offline mocked dedicated-gateway lifecycle checks |

## Prepare the environment

Edit `terraform.tfvars` for credentials, placement, addresses, VLANs, BGP, resource names and discovery selectors. Keep discovered IDs and paths out of inputs. Transit subnets and span are omitted, leaving their defaults to NSX; verify the resulting span covers the intended workload clusters before attaching VPCs.

Use a new deployment or an already cleaned native state. Do not run the sibling Terraform root against the same objects with independent states. No active native state was present in this directory when this revision was prepared.

For an existing shared-gateway deployment, review its consumers and centralized child before migration. The compatibility block only forgets Terraform ownership; it does not remove the shared gateway's centralized child or move VPCs. Those references can still prevent Edge-cluster deletion. Never rename or move the shared gateway's state into the dedicated resource address. Preserve the old state and cleanup implementation in `.backup` for a separately reviewed migration.

## Run Terraform and produce output

### 1. Initialize and validate

```bash
# Initialize the local backend and pinned providers.
terraform init -input=false

# Check Terraform formatting.
terraform fmt -check

# Validate against provider schemas.
terraform validate

# Check dedicated-gateway relationships with mocked providers (no live apply).
terraform test
```

### 2. Review a fresh plan

```bash
# Save the current deployment plan.
bash ./01-plan.sh
```

Inspect `output-YYYY-MM-DD/01-plan/plan.txt`. Expect creation of the dedicated gateway and references to it from the attachment and profile. Do not apply unexpected changes to shared objects. Discard old saved plans after changing this configuration.

### 3. Apply and inspect

```bash
# Apply the reviewed same-day plan and export results.
bash ./02-apply.sh
```

The script reads today's saved plan. If the date changed, create and review a new plan. Verify Edge realization, gateway span, BGP/BFD sessions and workload/NAT behavior separately. A completed Terraform apply does not establish routed connectivity.

## What is working and what is missing

| Area | Boundary |
|---|---|
| Dedicated gateway | Native resource configuration; live creation and deletion remain unverified. |
| Route redistribution | `TGW_STATIC` / `INTER_VRF_STATIC` remain outside this pinned native configuration; Tier-0 redistribution uses `ignore_changes`. Routing still needs separate completion and verification. |
| Edge NTP/search domains | Not configured by the pinned Edge resource; DNS servers are configured. |
| Explicit SNAT block | Default SNAT enablement is configured; explicit `auto_snat_ip_block` selection is not. |
| Organization | Project discovery uses the provider's default organization scope. |
| Evidence | Provider values are not raw API request bodies; mock tests do not contact the lab. |

## Issues encountered

The former implementation imported the shared gateway. Its protected parent blocked full destroy, and removing only its centralized child hit a provider deletion-body error. The dedicated design uses whole-gateway deletion through the provider and no longer requires that child-only cleanup operation. It does not prove that asynchronous deletion races are resolved.

Earlier deployment notes recorded UP Edges, eventual Tier-0 realization success, zero BGP sessions and a stalled refresh at vSphere port groups. These remain historical observations, not results from the dedicated design. Prior mock tests and captured reports mentioned in older documentation are not present in this working copy.

## Cleanup

```bash
# Delete the owned deployment, including its dedicated gateway, and save state.
bash ./03-destroy.sh
```

The script saves the initial state and destroy plan, then applies native deletions. Terraform dependencies order profile/attachment deletion before the dedicated gateway and Edge infrastructure. The default gateway is outside this deployment's ownership.

Cleanup runs one saved destroy plan and stops on failure. Inspect `destroy.txt` and rerun the script after resolving the cause; each run creates a fresh plan for remaining resources. Delayed Edge VM deletion or gateway-reference cleanup may require waiting before rerunning.

`completed.txt` records successful Terraform apply and state export, not independent live inventory verification. Plain `terraform destroy` is also available, but does not produce the wrapper's reports. Remove downstream VPC consumers before deleting their gateway/profile.

## Improvement

Next validate a complete dedicated-gateway create, repeat-plan and destroy cycle, then verify upstream BGP, route redistribution and workload SNAT. Keep the provider limitations above separate from Terraform syntax and mock results.

## Output

Scripts use `output-YYYY-MM-DD/<script-name>/` and reuse matching same-day files.

| Directory | Main files |
|---|---|
| `01-plan/` | `plan.tfplan`, `plan.txt`, `plan.json`, `provider-values.json` |
| `02-apply/` | `apply.txt`, `state.json`, `outputs.json` |
| `03-destroy/` | `state-before.json`, `destroy.tfplan`, `destroy-plan.json`, `destroy.txt`, `state-after.json`, `completed.txt` |

Reports describe the current attempt; a resumed cleanup snapshots only remaining resources. `terraform-native.tfstate` remains authoritative. New artifacts use restrictive permissions, and plan/state exports may include credentials. Existing historical plans and logs are not evidence for this revision.

## References

- [NSX transit gateway resource](https://registry.terraform.io/providers/vmware/nsxt/latest/docs/resources/policy_transit_gateway) — registry retrieval redirected to latest; pinned 3.12.1 implementation was checked separately.
