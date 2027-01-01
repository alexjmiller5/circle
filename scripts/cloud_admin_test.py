from hashlib import sha256

from scripts.cloud_admin import current, issue, migrated
from scripts.provision import reader_scopes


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
    state = migrated(sample)
    assert state["watch"]["p"]["confirmedInside"] is True
    assert state["watch"]["p"]["lastSeenAt"] == 978307300
    assert state["watch"]["p"]["candidate"]["checkedAt"] == 978307400
    assert state["cursor"] == "opaque"
    # Keys from an earlier sender are never imported, and a state staged with them still matches.
    assert set(state) == {"cursor", "watch"}
    assert current(state | {"roster": ["p"], "reminded": {"p": 1}}) == state


def test_reader_grants_cover_only_what_is_read_when_config_binds_more():
    table = {"table": "t", "fields": {"id": "id", "x": "col"}}
    config = {
        "checks": "checks",
        "location": "location",
        "bindings": {
            "people": {
                "table": "people",
                "fields": {"id": "id", "name": "label", "hangoutCadence": "every"},
            },
            "locations": table,
            "hangouts": table,
            "arrivalReminders": table,
        },
    }
    assert reader_scopes(config) == [
        "streams:read:checks",
        "streams:read:location",
        "tables:read:people:every",
        "tables:read:people:id",
        "tables:read:people:label",
    ]


def test_one_time_link_only_stores_digest():
    calls = []
    link = issue(lambda sql, params: calls.append((sql, params)), 100)
    code = link.split("#")[1]
    assert len(code) == 64 and code not in str(calls)
    assert calls[0][1] == [sha256(code.encode()).hexdigest(), 700]
