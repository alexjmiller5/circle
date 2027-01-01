import Foundation

/// Service-owned table and column bindings. Customers supply no schema internals.
public struct CircleProjectionTable: Codable, Sendable {
    public let table: String
    public let fields: [String: String]
    /// Retained-file prefixes readable for this table's keys (photos only).
    var files: [String]? = nil
    public var columns: [String] { Array(Set(fields.values)).sorted() }

    public init(table: String, fields: [String: String], files: [String]? = nil) {
        self.table = table; self.fields = fields; self.files = files
    }

    public func validate(keys: Set<String>, optional: Set<String> = [], files expectsFiles: Bool = false) throws {
        let valid: (String) -> Bool = { $0.range(of: "^[A-Za-z][A-Za-z0-9_]*$", options: .regularExpression) != nil }
        if expectsFiles {
            guard let files, !files.isEmpty, Set(files).count == files.count,
                  files.allSatisfy(CirclePhotoLoader.validPrefix) else { throw CircleConnectionError.invalidConfiguration }
        } else if files != nil { throw CircleConnectionError.invalidConfiguration }
        guard valid(table), !["history", "provenance", "purges"].contains(table.lowercased()),
              !table.lowercased().hasPrefix("catalog_"), !table.lowercased().hasPrefix("sqlite_"),
              Set(fields.keys).isSuperset(of: keys), Set(fields.keys).subtracting(keys).isSubset(of: optional),
              fields["id"] == "id", fields.values.allSatisfy(valid),
              columns.count == fields.count else { throw CircleConnectionError.invalidConfiguration }
    }

    public func rows(_ data: Data, exactIDs: Bool = false) throws -> [[String: Any]] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw CircleConnectionError.invalidResponse
        }
        var ids = Set<String>(), exact = Set<Data>()
        return try rows.map { row in
            guard Set(row.keys) == Set(columns), let id = row["id"] as? String, !id.isEmpty,
                  (exactIDs ? exact.insert(Data(id.utf8)).inserted : ids.insert(id).inserted) else { throw CircleConnectionError.invalidResponse }
            return Dictionary(uniqueKeysWithValues: fields.map { ($0.key, row[$0.value]!) })
        }
    }
}

/// A service-owned create-only policy named by the enrollment profile.
struct CircleCreationBinding: Codable, Sendable {
    struct Policy: Codable, Sendable {
        let id: String
        let revision: String
    }
    let policy: Policy
    let namespace: String
    let sourceKind: String

    func validate() throws {
        guard policy.id.range(of: "^[a-z][a-z0-9_-]{0,63}$", options: .regularExpression) != nil,
              policy.revision.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
              namespace.range(of: "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", options: .regularExpression) != nil,
              !sourceKind.isEmpty else { throw CircleConnectionError.invalidConfiguration }
    }
}

struct CirclePeopleBindings: Codable, Sendable {
    static let summaryKeys: Set<String> = ["id", "person", "channel", "lastSent", "lastReceived", "lastAnsweredCall",
        "lastAnsweredSeconds", "lastCall", "sent", "received", "callsAnswered", "callsMissed", "coverageStart",
        "coverageEnd", "refreshed", "review", "updated", "deleted"]
    static let importKeys: Set<String> = ["id", "source", "instance", "coverage", "reason", "firstEvent", "completed", "updated", "deleted"]
    static let contactKeys: Set<String> = ["id", "person", "platform", "source", "deleted"]
    static let hangoutKeys: Set<String> = ["id", "date", "people", "deleted"]

    let people: CircleProjectionTable
    let relations: CircleProjectionTable
    let locations: CircleProjectionTable
    /// Optional so a profile without photo access stays valid.
    var photos: CircleProjectionTable? = nil
    // Circle reads none of these five, nor the people hangoutCadence/updated/hub fields. They stay
    // validated and in `scopes` because the grants must match the enrolled profile exactly until a leaner profile is enrolled.
    var summaries: CircleProjectionTable? = nil
    var imports: CircleProjectionTable? = nil
    var contacts: CircleProjectionTable? = nil
    var hangouts: CircleProjectionTable? = nil
    var hangoutLog: CircleCreationBinding? = nil

    var circleDefinitions: CircleProjectionTable? = nil

    private var cadenceEditable: Bool { ["hangoutCadence", "updated", "hub"].allSatisfy { people.fields[$0] != nil } }

    func validate() throws {
        try people.validate(keys: ["id", "name", "deleted"], optional: ["circles", "circleIDs", "hangoutCadence", "updated", "hub"])
        // Membership is either legacy labels or circle row IDs, which need the registry for their labels.
        guard (people.fields["circles"] == nil) != (people.fields["circleIDs"] == nil),
              people.fields["circleIDs"] == nil || circleDefinitions != nil else {
            throw CircleConnectionError.invalidConfiguration
        }
        guard (people.fields["updated"] == nil) == (people.fields["hub"] == nil),
              people.fields["updated"] == nil || people.fields["hangoutCadence"] != nil else {
            throw CircleConnectionError.invalidConfiguration
        }
        if let hangoutLog { try hangoutLog.validate(); guard hangouts != nil else { throw CircleConnectionError.invalidConfiguration } }
        try relations.validate(keys: ["id", "person", "related", "kind", "deleted"], optional: ["introducer"])
        try locations.validate(keys: ["id", "person", "city", "country", "start", "end", "deleted"])
        try circleDefinitions?.validate(keys: CircleDefinition.keys)
        try photos?.validate(keys: ["id", "person", "platform", "key", "sha256", "fetched", "updated", "deleted"], files: true)
        try summaries?.validate(keys: Self.summaryKeys)
        try imports?.validate(keys: Self.importKeys)
        try contacts?.validate(keys: Self.contactKeys)
        try hangouts?.validate(keys: Self.hangoutKeys)
        guard (summaries == nil) == (imports == nil), contacts == nil || summaries != nil, hangouts == nil || summaries != nil else {
            throw CircleConnectionError.invalidConfiguration
        }
    }

    var scopes: [String] {
        let optional: [CircleProjectionTable?] = [photos, summaries, imports, contacts, hangouts, circleDefinitions]
        let tables = [people, relations, locations] + optional.compactMap { $0 }
        var grants = Set(tables.flatMap { table in table.columns.map { "tables:read:\(table.table):\($0)" } })
        grants.formUnion((photos?.files ?? []).map { "files:read:" + $0 })
        if cadenceEditable, let column = people.fields["hangoutCadence"] { grants.insert("tables:patch:\(people.table):\(column)") }
        if let log = hangoutLog { grants.insert("rows:create:\(log.policy.id):\(log.policy.revision)") }
        return grants.sorted()
    }

    /// `circleLabels` maps circle row IDs to registry source labels; required when people carry `circleIDs`.
    func graph(people peopleData: Data, relations relationData: Data, locations locationData: Data,
               photos photoData: Data? = nil, circleLabels: [Data: String]? = nil, selfID: String?) throws -> SocialGraph {
        try validate()
        func string(_ row: [String: Any], _ key: String, required: Bool = false) throws -> String? {
            guard let value = row[key] else { throw CircleConnectionError.invalidResponse }
            if value is NSNull, !required { return nil }
            guard let text = value as? String, !required || !text.isEmpty else { throw CircleConnectionError.invalidResponse }
            return text
        }
        func active(_ rows: [[String: Any]]) throws -> [[String: Any]] {
            try rows.filter { try string($0, "deleted") == nil }
        }
        var bases: [String: Set<BaseLocation>] = [:], histories: [String: [GraphResidence]] = [:]
        for row in try active(locations.rows(locationData)) {
            let personID = try string(row, "person", required: true)!
            let end = try string(row, "end")
            let start = try string(row, "start")
            let city = try string(row, "city"), country = try string(row, "country")
            histories[personID, default: []].append(GraphResidence(city: city, country: country, start: start, end: end))
            if end == nil, let city, !city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                bases[personID, default: []].insert(BaseLocation(city: city, country: country))
            }
        }
        var pictures: [String: [GraphPhoto]] = [:]
        if let photos {
            guard let photoData else { throw CircleConnectionError.invalidResponse }
            for row in try active(photos.rows(photoData)) {
                pictures[try string(row, "person", required: true)!, default: []].append(GraphPhoto(
                    platform: try string(row, "platform", required: true)!, key: try string(row, "key", required: true)!,
                    sha256: try string(row, "sha256"), fetchedAt: try string(row, "fetched"), updatedAt: try string(row, "updated")))
            }
        }
        let people = try active(people.rows(peopleData)).map { row in
            let id = try string(row, "id", required: true)!
            let name = try string(row, "name", required: true)!
            let byID = self.people.fields["circleIDs"] != nil
            guard !byID || circleLabels != nil else { throw CircleConnectionError.invalidResponse }
            let key = byID ? "circleIDs" : "circles"
            var circles: [String]
            if row[key] is NSNull { circles = [] }
            else if let encoded = row[key] as? String, let data = encoded.data(using: .utf8) {
                circles = try JSONDecoder().decode([String].self, from: data)
            } else { throw CircleConnectionError.invalidResponse }
            // A reference to a missing or deleted circle is dropped, never shown as an opaque ID.
            if byID, let circleLabels { circles = circles.compactMap { circleLabels[Data($0.utf8)] } }
            // Multiple distinct current claims are ambiguity, never an arbitrary winner.
            let base = bases[id]?.count == 1 ? bases[id]?.first : nil
            return GraphPerson(id: id, name: name, circles: circles, baseCity: base?.city, baseCountry: base?.country,
                               residences: histories[id], photos: pictures[id])
        }
        let edges = try active(relations.rows(relationData)).map { row in
            GraphRelation(personID: try string(row, "person", required: true)!,
                          relatedID: try string(row, "related", required: true)!,
                          kind: try string(row, "kind", required: true)!,
                          introducerID: relations.fields["introducer"] == nil ? nil : try string(row, "introducer"))
        }
        return SocialGraph(people: people, relations: edges, selfID: selfID)
    }
}

private struct BaseLocation: Hashable { let city: String; let country: String? }
