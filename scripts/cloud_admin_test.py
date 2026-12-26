from hashlib import sha256

from scripts.cloud_admin import issue, migrated


def test_state_import_keeps_visit_and_does_not_replay_candidates():
    sample = {
        "cursor": "opaque",
        "watch": {
            "visits": {
                "p": {
                    "lastSeenAt": 100,
                    "confirmedInside": True,
                    "candidate": {"checkedAt": 200, "nearby": False, "checkID": "2"},
                }
            }
        },
        "arrivalWatch": {"lastFix": 201, "pending": {"at": 201}},
        "reminded": {"p": 200},
        "hangoutCheckedAt": 200,
    }
    state = migrated(sample, ["p"])
    assert state["watch"]["p"]["confirmedInside"] is True
    assert state["watch"]["p"]["lastSeenAt"] == 978307300
    assert state["watch"]["p"]["candidate"]["checkedAt"] == 978307400
    assert state["reminded"]["p"] == 978307400
    assert state["arrivalWatch"]["pending"]["at"] == 978307401
    assert state["cursor"] == "opaque"
    assert state["roster"] == ["p"]


def test_one_time_link_only_stores_digest():
    calls = []
    link = issue(lambda sql, params: calls.append((sql, params)), 100)
    code = link.split("#")[1]
    assert len(code) == 64 and code not in str(calls)
    assert calls[0][1] == [sha256(code.encode()).hexdigest(), 700]
