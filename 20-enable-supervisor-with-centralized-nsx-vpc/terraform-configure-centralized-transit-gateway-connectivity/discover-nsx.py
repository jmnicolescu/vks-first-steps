#-------------+------------------------------------------------------------------------+
# Script Name | discover-nsx.py                                                        |
# Updated     | 2026-11-09                                                             |
# Version     | 1.1                                                                    |
# VCF Version | 9.1.1                                                                  |
# Description | Resolve NSX resource references through paginated read-only inventory. |
#-------------+------------------------------------------------------------------------+

#-------------+------------------------------------------------------------------------+
# Requirement | Details                                                                |
#-------------+------------------------------------------------------------------------+
# Runtime     | Python 3 standard library; invoked by Terraform external data source.  |
# Scope       | GET inventory only; exact-name or unique-default selection.            |
#-------------+------------------------------------------------------------------------+

import base64
import json
import ssl
import sys
from datetime import datetime
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen


def discover(query):
    context = ssl._create_unverified_context() if query["insecure"] == "true" else ssl.create_default_context()
    auth = base64.b64encode((query["username"] + ":" + query["password"]).encode()).decode()

    def inventory(path):
        items, cursor, seen = [], "", set()
        while True:
            url = "https://" + query["server"] + path + "?" + urlencode({"cursor": cursor})
            request = Request(url, headers={"Authorization": "Basic " + auth})
            with urlopen(request, context=context, timeout=60) as response:
                page = json.load(response)
            if not isinstance(page.get("results"), list):
                raise ValueError("Missing inventory results: " + path)
            items.extend(x for x in page["results"] if not x.get("marked_for_delete", False))
            cursor = page.get("cursor", "")
            if not cursor:
                return items
            if cursor in seen:
                raise ValueError("Repeated inventory cursor: " + path)
            seen.add(cursor)

    def select(items, name, label):
        if name:
            items = [x for x in items if x.get("display_name") == name]
        elif any(x.get("is_default") or x.get("default") for x in items):
            items = [x for x in items if x.get("is_default") or x.get("default")]
        if len(items) != 1:
            raise ValueError("Expected exactly one " + label + "; configure its display name")
        return items[0]

    def scope(collection, name, label):
        obj = select(inventory("/policy/api/v1" + collection), name, label)
        if not isinstance(obj.get("path"), str) or not obj["path"].startswith(collection + "/") or not obj.get("id"):
            raise ValueError("Missing or invalid scope reference: " + label)
        return obj

    org = scope("/orgs", query["org_name"], "organization")
    project = scope(org["path"] + "/projects", query["project_name"], "project")
    site = scope("/infra/sites", query["site_name"], "site")
    ep = scope(site["path"] + "/enforcement-points", query["enforcement_point_name"], "enforcement point")
    managers = [x for x in inventory("/api/v1/fabric/compute-managers") if x.get("origin_type") == "vCenter" and x.get("server", "").lower() == query["vcenter"].lower()]
    cm = select(managers, "", "registered vCenter")
    pool = scope("/infra/ip-pools", query["tep_pool_name"], "TEP pool")
    zones = inventory("/policy/api/v1" + ep["path"] + "/transport-zones")
    selected_zones = {}
    for kind, key in [("OVERLAY", "overlay_zone_name"), ("VLAN", "vlan_zone_name")]:
        zone = select([x for x in zones if x.get("transport_zone_type") == kind and not x.get("is_security", False)], query[key], kind + " transport zone")
        if not zone.get("path", "").startswith(ep["path"] + "/transport-zones/"):
            raise ValueError("Transport zone outside selected enforcement point")
        selected_zones[key.replace("name", "path")] = zone["path"]
    if not cm.get("id"):
        raise ValueError("Missing compute-manager ID")
    now = datetime.now()
    return dict(selected_zones, org_id=org["id"], project_id=project["id"], project_path=project["path"],
                enforcement_path=ep["path"],
                compute_manager_id=cm["id"], tep_pool_path=pool["path"],
                capture_timestamp=now.strftime("%Y-%m-%d-%H-%M-%S"),
                output_directory=str(Path(__file__).resolve().parent / ("output-" + now.strftime("%Y-%m-%d")) / "terraform-centralized-connectivity"))


if __name__ == "__main__":
    try:
        print(json.dumps(discover(json.load(sys.stdin))))
    except Exception as error:
        print("NSX discovery failed: " + str(error), file=sys.stderr)
        sys.exit(1)
