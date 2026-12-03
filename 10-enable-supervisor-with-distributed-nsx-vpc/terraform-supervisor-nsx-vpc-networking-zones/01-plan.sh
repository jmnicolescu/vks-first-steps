#!/usr/bin/env bash
#-------------+-----------------------------------------------------------------------+
# Script Name | 01-plan.sh                                                            |
# Updated     | 2026-11-24                                                            |
# Version     | 1.2                                                                   |
# VCF Version | 9.1.1                                                                 |
# Description | Preview Terraform changes and save the readable plan.                 |
#-------------+-----------------------------------------------------------------------+

#-------------+-----------------------------------------------------------------------+
# Requirement | Details                                                               |
#-------------+-----------------------------------------------------------------------+
# Runtime     | Bash, tee and the Terraform version specified in providers.tf.        |
# Inputs      | terraform.tfvars and providers initialized with terraform init.       |
# Access      | Configured provider access and local write permissions.               |
# Output      | Private dated Terraform log.                                          |
#-------------+-----------------------------------------------------------------------+

# Stop on command and pipeline failures.
set -euo pipefail

# Restrict newly created output files to the current user.
umask 077

# Resolve the Terraform root independently of the caller's directory.
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# Run Terraform from its root configuration directory.
cd "${SCRIPT_DIR}"

# Capture the UTC timestamp once for this run.
RUN_TIMESTAMP=$(date -u +%Y-%m-%d-%H-%M-%S)

# Reuse this script's output folder for the captured date.
OUTPUT_DIR=${SCRIPT_DIR}/output-${RUN_TIMESTAMP:0:10}/01-plan

# Create the script output directory.
mkdir -p "${OUTPUT_DIR}"

# Preview changes and save the readable plan.
terraform plan -input=false -no-color 2>&1 | tee "${OUTPUT_DIR}/plan.txt"
