#!/usr/bin/env bash
#-------------+-----------------------------------------------------------------------+
# Script Name | 03-destroy.sh                                                         |
# Updated     | 2026-11-30                                                            |
# Version     | 1.5                                                                   |
# VCF Version | 9.1.1                                                                 |
# Description | Destroy the resources managed by this Terraform project.              |
#-------------+-----------------------------------------------------------------------+

#-------------+-----------------------------------------------------------------------+
# Requirement | Details                                                               |
#-------------+-----------------------------------------------------------------------+
# Runtime     | Bash, Terraform and tee.                                              |
# Inputs      | terraform.tfvars and providers initialized with terraform init.       |
# Access      | Configured provider access and local write permissions.               |
# Output      | Private dated Terraform logs and state exports.                       |
# Effect      | Deletes resources managed by the current Terraform project.           |
#-------------+-----------------------------------------------------------------------+

# Stop on command and pipeline errors.
set -euo pipefail

# Restrict new captures containing state and configuration.
umask 077

# Resolve the Terraform root independently of the caller.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Use the current Terraform root for all commands.
cd "${SCRIPT_DIR}"

# Capture the UTC date once for this cleanup attempt.
RUN_TIMESTAMP=$(date -u +%Y-%m-%d-%H-%M-%S)

# Keep every cleanup artifact in this script's dated folder.
OUTPUT_DIR=${SCRIPT_DIR}/output-${RUN_TIMESTAMP:0:10}/03-destroy

# Create the output directory.
mkdir -p "${OUTPUT_DIR}"

# Protect reused output directories too.
chmod 700 "${OUTPUT_DIR}"

# Mark this attempt incomplete until Terraform cleanup finishes.
printf '' > "${OUTPUT_DIR}/completed.txt"

# Preserve the current state before deleting managed resources.
terraform state pull > "${OUTPUT_DIR}/state-before.json"

# List the built-in group instances still managed by this state.
SHARED_GROUPS=$(terraform state list vsphere_sso_group.shared)

# Release the built-in groups from state before deleting the lab resources.
if [[ -n "${SHARED_GROUPS}" ]]; then
    terraform state rm vsphere_sso_group.shared
fi

# Destroy the resources remaining in this project.
terraform destroy -auto-approve -input=false -no-color 2>&1 | tee "${OUTPUT_DIR}/destroy.txt"

# Export state after Terraform completes deletion.
terraform state pull > "${OUTPUT_DIR}/state-after.json"

# Record completion after Terraform apply and state export succeed.
date -u +%Y-%m-%d-%H-%M-%S > "${OUTPUT_DIR}/completed.txt"
