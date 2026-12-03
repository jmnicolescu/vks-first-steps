#-------------+----------------------------------------------------------------------+
# Script Name | save-payloads.py                                                     |
# Updated     | 2026-11-09                                                           |
# Version     | 1.0                                                                  |
# VCF Version | 9.1.1                                                                |
# Description | Save private JSON captures without logging their contents.           |
#-------------+----------------------------------------------------------------------+

#-------------+----------------------------------------------------------------------+
# Requirement | Details                                                              |
#-------------+----------------------------------------------------------------------+
# Runtime     | Python 3 standard library; invoked by Terraform local-exec.          |
# Output      | Same-day JSON files overwrite; files remain after Terraform destroy. |
#-------------+----------------------------------------------------------------------+

import json
import os
from pathlib import Path

# Keep captured Edge/BGP credentials private.
os.umask(0o077)
# Read the Terraform-supplied capture without putting credentials on the command line.
capture = json.loads(os.environ["PAYLOAD_CAPTURE"])
# Keep every artifact directly inside this Terraform run's daily directory.
directory = Path(capture["directory"])
directory.mkdir(parents=True, exist_ok=True, mode=0o700)
# Overwrite matching same-day files and preserve prior days and destroy-time evidence.
for name, content in capture["files"].items():
    if Path(name).name != name:
        raise ValueError("Payload filename must not contain a directory")
    target = directory / name
    target.write_text(json.dumps(json.loads(content), indent=2) + "\n")
    target.chmod(0o600)
