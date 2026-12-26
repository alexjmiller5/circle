# /// script
# requires-python = ">=3.12"
# dependencies = ["httpx"]
# ///
"""Circle operator commands. Never print a device token or imported state."""

import argparse
import hashlib
import json
import secrets
import sys
import time
from pathlib import Path


def migrated(snapshot, roster):
    def dates(data):
        if isinstance(data, dict):
            return {k: dates(v) for k, v in data.items()}
        if type(data) in (int, float):
            return data + 978307200
        return data

    state = dates(snapshot)
    state["watch"] = state["watch"]["visits"]
    state["roster"] = roster
    return state


def issue(query, now):
    code = secrets.token_hex(32)
    query(
        "INSERT INTO invites(hash,expires) VALUES(?,?)",
        [hashlib.sha256(code.encode()).hexdigest(), now + 600],
    )
    return "circle-push://enroll/#" + code


def main():
    from provision import NAME, account_id, client

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "command", choices=["status", "invite", "test", "stage", "activate", "pause"]
    )
    parser.add_argument("--snapshot", type=Path)
    parser.add_argument("--old-sender-stopped", action="store_true")
    args = parser.parse_args()
    with client() as c:
        root = "/accounts/" + account_id(c) + "/d1/database"
        dbs = c.get(root, params={"name": NAME}).raise_for_status().json()["result"]
        (db,) = [d for d in dbs if d["name"] == NAME]

        def query(sql, params=None):
            response = (
                c.post(
                    root + "/" + db["uuid"] + "/query",
                    json={"sql": sql, "params": params or []},
                )
                .raise_for_status()
                .json()
            )
            if not response["success"] or not response["result"][0]["success"]:
                sys.exit("Circle query failed")
            return response["result"][0]["results"]

        if args.command == "invite":
            if sys.stdout.isatty():
                sys.exit("Pipe the invitation directly to a trusted clipboard")
            print(issue(query, int(time.time())), end="")
            return
        status = query(
            "SELECT mode,revision,report,test_device IS NOT NULL AS test_pending,(SELECT count(*) FROM devices) AS devices,(SELECT status FROM test_results ORDER BY at DESC LIMIT 1) AS last_test FROM control WHERE id=1"
        )[0]
        if args.command == "status":
            print(json.dumps(status))
            return
        if args.command == "test":
            changed = query(
                "UPDATE control SET test_device=(SELECT hash FROM devices) WHERE mode='shadow' AND test_device IS NULL AND (SELECT count(*) FROM devices)=1 RETURNING mode"
            )
        elif args.command == "pause":
            changed = query(
                "UPDATE control SET mode='paused',revision=revision+1,test_device=NULL WHERE id=1 RETURNING mode"
            )
        elif args.command == "stage":
            if (
                not args.snapshot
                or not args.old_sender_stopped
                or status["mode"] != "shadow"
            ):
                sys.exit("Stage the stopped sender's snapshot from shadow mode")
            current = json.loads(
                query("SELECT state FROM control WHERE id=1")[0]["state"]
            )
            if not current.get("roster") or status["last_test"] != 200:
                sys.exit("Missing complete roster or successful test")
            state = migrated(json.loads(args.snapshot.read_text()), current["roster"])
            changed = query(
                "UPDATE control SET mode='paused',state=?,revision=revision+1,test_device=NULL WHERE mode='shadow' AND revision=? RETURNING mode,state",
                [json.dumps(state), status["revision"]],
            )
            if not changed or json.loads(changed[0]["state"]) != state:
                sys.exit("State comparison failed. Keep cloud paused")
        else:
            if (
                not args.old_sender_stopped
                or not args.snapshot
                or status["last_test"] != 200
            ):
                sys.exit("Need confirmed test and stopped sender snapshot")
            state = json.loads(
                query("SELECT state FROM control WHERE id=1")[0]["state"]
            )
            if state != migrated(
                json.loads(args.snapshot.read_text()), state["roster"]
            ):
                sys.exit("Snapshot does not match")
            changed = query(
                "UPDATE control SET mode='live',revision=revision+1 WHERE mode='paused' AND revision=? AND EXISTS(SELECT 1 FROM devices) RETURNING mode",
                [status["revision"]],
            )
        if not changed:
            sys.exit("Circle precondition failed. Inspect status before continuing")
        print("Verified", args.command, changed[0]["mode"])


if __name__ == "__main__":
    main()
