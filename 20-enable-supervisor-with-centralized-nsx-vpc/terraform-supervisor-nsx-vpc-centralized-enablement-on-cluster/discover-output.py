#---------------+--------------------------------------------------------------------------------------+
# Script Name   | discover-output.py                                                                   |
# Updated       | 2026-11-09                                                                           |
# Version       | 1.0                                                                                  |
# VCF Version   | 9.1.1                                                                                |
# Description   | Resolve the local-date payload directory without writing files.                      |
#---------------+--------------------------------------------------------------------------------------+

#---------------+--------------------------------------------------------------------------------------+
# Requirement   | Details                                                                              |
#---------------+--------------------------------------------------------------------------------------+
# Runtime       | Python 3 standard library; hashicorp/external JSON protocol.                         |
# Inputs        | Terraform root path on standard input; no credentials or network access.             |
#---------------+--------------------------------------------------------------------------------------+

import json
import sys
from datetime import datetime
from pathlib import Path

# Read the Terraform root from the external data source query.
query = json.load(sys.stdin)

# Capture local time once for both the directory and capture refresh trigger.
now = datetime.now().astimezone()

# Resolve the dated output directory inside this Terraform root.
directory = Path(query["root"]).resolve() / f"output-{now:%Y-%m-%d}" / "terraform-enable-supervisor"

# Return strings required by the external data source without creating files.
print(json.dumps({"output_directory": str(directory), "capture_timestamp": now.isoformat()}))
