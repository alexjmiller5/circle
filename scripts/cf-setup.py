# /// script
# requires-python = ">=3.12"
# dependencies = ["httpx"]
# ///
"""Create Circle resources once under operator access. CI only edits the Worker."""

import json
from pathlib import Path

from provision import NAME, account_id, client

root = Path(__file__).resolve().parents[1]
with client() as c:
    base = "/accounts/" + account_id(c)

    def api(method, path, **kwargs):
        response = c.request(method, base + path, **kwargs).raise_for_status().json()
        if not response["success"]:
            raise RuntimeError("Cloudflare setup failed")
        return response["result"]

    items = api("GET", "/d1/database", params={"name": NAME})
    db = next((d for d in items if d["name"] == NAME), None)
    if db is None:
        db = api("POST", "/d1/database", json={"name": NAME})
    schema = (root / "cloud/schema.sql").read_text()
    results = api("POST", f"/d1/database/{db['uuid']}/query", json={"sql": schema})
    if not all(r["success"] for r in results):
        raise RuntimeError("Schema initialization failed")
    if not any(w["id"] == NAME for w in api("GET", "/workers/scripts")):
        api(
            "PUT",
            "/workers/scripts/" + NAME,
            files={
                "metadata": (
                    None,
                    json.dumps({"main_module": "stub.js"}),
                    "application/json",
                ),
                "stub.js": (
                    "stub.js",
                    "export default {fetch(){return new Response(null,{status:503})}}",
                    "application/javascript+module",
                ),
            },
        )
    print(db["uuid"])
