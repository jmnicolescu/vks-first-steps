#-------------+--------------------------------------------------------------------------------+
# Script Name | remove-zone-association.py                                                     |
# Updated     | 2026-11-24                                                                     |
# Version     | 1.1                                                                            |
# VCF Version | 9.1.1                                                                          |
# Description | Remove owned zone associations and verify the API result before zone deletion. |
#-------------+--------------------------------------------------------------------------------+

#-------------+--------------------------------------------------------------------------------+
# Requirement | Details                                                                        |
# Runtime     | Python 3 standard library; invoked by 03-destroy.sh after Supervisor deletion. |
# Inputs      | Terraform inputs and state-after-supervisor.json.                              |
# Access      | vCenter HTTPS; System.Read, Zone.Manage and Zone.ObjectAttachable.             |
# Output      | Private association response files in the supplied destroy output directory.   |
#-------------+--------------------------------------------------------------------------------+

import base64
import json
import os
import ssl
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

# Read private Terraform captures; never parse HCL or print credentials.
os.umask(0o077)
directory = Path(sys.argv[1])
state = json.loads((directory / "state-after-supervisor.json").read_text())
zones = [instance["attributes"] for resource in state.get("resources", [])
         if resource.get("mode") == "managed" and resource["type"] == "vsphere_zone"
         and resource["name"] == "supervisor" for instance in resource["instances"]]
if not zones:
    print("No managed zone remains; no association cleanup needed.")
    sys.exit(0)
if len(zones) != 1:
    raise SystemExit("Expected exactly one managed zone; refusing association removal.")
zone = zones[0]
expected = zone.get("cluster_ids", [])
if not isinstance(expected, list) or not all(isinstance(item, str) for item in expected):
    raise SystemExit("Invalid managed cluster membership in state.")
# Read evaluated connection inputs privately from Terraform in the runner's root.
expression = (
    "base64encode(jsonencode({vcenter = var.vcenter, vc_user = var.vc_user, "
    "vc_pass = nonsensitive(var.vc_pass), api_insecure_tls = var.api_insecure_tls}))"
)
encoded = subprocess.check_output(
    ["terraform", "console", "-no-color"], input=expression + "\n", text=True
)
settings = json.loads(base64.b64decode(json.loads(encoded)))
base = "https://" + settings["vcenter"] + "/api"
context = ssl._create_unverified_context() if settings["api_insecure_tls"] else ssl.create_default_context()

# Capture HTTP errors without losing vCenter's diagnostic response body.
def request(path, method="GET", headers=None, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, headers=headers or {}, method=method)
    try:
        response = urllib.request.urlopen(req, context=context, timeout=120)
    except urllib.error.HTTPError as error:
        response = error
    with response:
        raw = response.read().decode()
        try:
            payload = json.loads(raw) if raw else None
        except ValueError:
            payload = raw
        return response.status, payload

# Save response evidence before checking whether the API operation succeeded.
def capture(name, status, body):
    target = directory / name
    target.write_text(json.dumps({"http_status": status, "body": body}, indent=2) + "\n")
    target.chmod(0o600)

# Authenticate using evaluated Terraform inputs and honor the configured TLS policy.
auth = base64.b64encode((settings["vc_user"] + ":" + settings["vc_pass"]).encode()).decode()
status, token = request("/session", "POST", {"Authorization": "Basic " + auth})
if status not in (200, 201) or not isinstance(token, str) or not token:
    raise SystemExit("vCenter authentication failed (HTTP " + str(status) + ").")
headers = {"vmware-api-session-id": token, "Content-Type": "application/json"}
path = "/vcenter/consumption-domains/zones/cluster/" + urllib.parse.quote(zone["id"], safe="") + "/associations"
try:
    # Reject unexpected membership instead of detaching clusters outside Terraform ownership.
    status, members = request(path, headers=headers)
    capture("association-before.json", status, members)
    if status != 200 or not isinstance(members, list) or not all(isinstance(item, str) for item in members):
        raise SystemExit("Cannot read zone membership; see association-before.json.")
    if not set(members).issubset(set(expected)):
        raise SystemExit("Zone contains clusters outside managed state; refusing association removal.")
    if members:
        # Inspect the API result even when HTTP 200 indicates transport success.
        status, result = request(path + "?action=remove", "POST", headers, members)
        capture("association-remove.json", status, result)
        if status != 200 or not isinstance(result, dict) or result.get("success") is not True or result.get("failed_clusters") != {}:
            print(json.dumps(result, indent=2))
            raise SystemExit("Association removal failed; see association-remove.json. Zone deletion stopped.")
    # Require empty live membership before the final Terraform destroy plan.
    status, members = request(path, headers=headers)
    capture("association-after.json", status, members)
    if status != 200 or members != []:
        raise SystemExit("Zone membership is not empty; see association-after.json. Zone deletion stopped.")
    print("Zone " + zone["id"] + " has no cluster associations.")
finally:
    # Revoke the temporary session on success and on cleanup failure.
    request("/session", "DELETE", headers)
