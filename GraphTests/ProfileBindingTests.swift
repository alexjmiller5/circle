import Foundation
import Testing
@testable import CircleGraph

// Synthetic table and column names; the service owns the real bindings.
let summaryTable = CircleProjectionTable(table: "talk_summary", fields: [
    "id":"id", "person":"who", "channel":"via", "lastSent":"sent_at", "lastReceived":"got_at",
    "lastAnsweredCall":"answered_at", "lastAnsweredSeconds":"answered_secs", "lastCall":"call_at",
    "sent":"sent_n", "received":"got_n", "callsAnswered":"answered_n", "callsMissed":"missed_n",
    "coverageStart":"from_at", "coverageEnd":"to_at", "refreshed":"refreshed_at", "review":"review",
    "updated":"updated_at", "deleted":"deleted_at"])
let importTable = CircleProjectionTable(table: "talk_runs", fields: [
    "id":"id", "source":"store", "instance":"copy", "coverage":"state", "reason":"why",
    "firstEvent":"first_at", "completed":"done_at", "updated":"updated_at", "deleted":"deleted_at"])
let contactTable = CircleProjectionTable(table: "handles", fields: [
    "id":"id", "person":"who", "platform":"kind", "source":"native_id", "deleted":"deleted_at"])
let hangoutTable = CircleProjectionTable(table: "meetups", fields: [
    "id":"id", "date":"day", "people":"who", "deleted":"deleted_at"])

private let creation = CircleCreationBinding(policy: .init(id: "hangouts-v1", revision: String(repeating: "a", count: 64)),
                                             namespace: "02b8252a-d54d-4049-a1ad-9806953c2cb6", sourceKind: "circle_hangout")

/// The shape of the enrolled profile: every binding it grants, including the ones Circle does not read.
func enrolledProfileBindings(log: CircleCreationBinding? = creation, editable: Bool = true) -> CirclePeopleBindings {
    var people = ["id": "id", "name": "label", "circles": "groups", "deleted": "deleted_at", "hangoutCadence": "every"]
    if editable { people["updated"] = "updated_at"; people["hub"] = "hub_at" }
    return CirclePeopleBindings(
        people: .init(table: "contacts", fields: people),
        relations: .init(table: "links", fields: ["id": "id", "person": "subject", "related": "object", "kind": "kind", "deleted": "deleted_at"]),
        locations: .init(table: "bases", fields: ["id": "id", "person": "person", "city": "city", "country": "country", "start": "start", "end": "end", "deleted": "deleted_at"]),
        summaries: summaryTable, imports: importTable, contacts: contactTable, hangouts: hangoutTable, hangoutLog: log)
}

@Test func enrolledProfileBindingsDeriveExactlyItsGrants() throws {
    let bindings = enrolledProfileBindings()
    try bindings.validate()
    let columns = [
        "contacts": ["id", "label", "groups", "deleted_at", "every", "updated_at", "hub_at"],
        "links": ["id", "subject", "object", "kind", "deleted_at"],
        "bases": ["id", "person", "city", "country", "start", "end", "deleted_at"],
        "talk_summary": ["id", "who", "via", "sent_at", "got_at", "answered_at", "answered_secs", "call_at", "sent_n", "got_n",
                         "answered_n", "missed_n", "from_at", "to_at", "refreshed_at", "review", "updated_at", "deleted_at"],
        "talk_runs": ["id", "store", "copy", "state", "why", "first_at", "done_at", "updated_at", "deleted_at"],
        "handles": ["id", "who", "kind", "native_id", "deleted_at"],
        "meetups": ["id", "day", "who", "deleted_at"],
    ]
    let expected = columns.flatMap { table, names in names.map { "tables:read:\(table):\($0)" } }
        + ["tables:patch:contacts:every", "rows:create:hangouts-v1:" + String(repeating: "a", count: 64)]
    #expect(expected.count == 57)
    #expect(bindings.scopes == expected.sorted())
    // The same config survives the JSON round trip a stored connection makes.
    let stored = try JSONDecoder().decode(CirclePeopleBindings.self, from: JSONEncoder().encode(bindings))
    #expect(stored.scopes == bindings.scopes)
}

@Test func profileBindingValidationIsUnchanged() throws {
    // A cadence column without the row revision grants no patch.
    #expect(!enrolledProfileBindings(log: nil, editable: false).scopes.contains { $0.hasPrefix("tables:patch:") })
    var noReads = enrolledProfileBindings(); noReads.hangouts = nil
    #expect(throws: (any Error).self) { try noReads.validate() }
    let bad = CircleCreationBinding(policy: .init(id: "Bad Id", revision: "x"), namespace: "nope", sourceKind: "")
    #expect(throws: (any Error).self) { try enrolledProfileBindings(log: bad).validate() }
    let full = enrolledProfileBindings()
    let half = CirclePeopleBindings(
        people: .init(table: "contacts", fields: ["id": "id", "name": "label", "circles": "groups", "deleted": "deleted_at", "updated": "updated_at"]),
        relations: full.relations, locations: full.locations)
    #expect(throws: (any Error).self) { try half.validate() }
    var lonely = enrolledProfileBindings(log: nil); lonely.imports = nil
    #expect(throws: (any Error).self) { try lonely.validate() }
    var short = enrolledProfileBindings()
    short.summaries = .init(table: "talk_summary", fields: ["id": "id", "person": "who"])
    #expect(throws: (any Error).self) { try short.validate() }
}

@Test func projectionAcceptsRowsCarryingTheUnreadPeopleColumns() throws {
    let people = Data(#"[{"id":"p1","label":"Person 1","groups":null,"every":"monthly","updated_at":"2026-10-01T00:00:00.000Z","hub_at":"2026-10-01T00:00:01.000Z","deleted_at":null}]"#.utf8)
    let graph = try enrolledProfileBindings().graph(people: people, relations: Data("[]".utf8), locations: Data("[]".utf8), selfID: nil)
    #expect(graph.byID["p1"]?.name == "Person 1")
}
