import CircleGraph
import Foundation

/// Everything the service must remember between runs and restarts. A state file written by an
/// earlier version may carry other keys; they are ignored.
public struct PushState: Codable, Sendable {
    /// Cursor of the last records page read; the next run re-reads that page, then continues.
    public var cursor: String?
    public var watch = NearbyWatch()
    public init() {}
}

/// The user's table and column names for what the service reads (a JSON file it is given).
public struct PushBindings: Codable, Sendable {
    public let people: CircleProjectionTable

    public init(people: CircleProjectionTable) { self.people = people }

    public func validate() throws {
        // An installed file may still bind a people `hangoutCadence` column and other tables
        // (`locations`, `hangouts`, `arrivalReminders`); they are accepted and never read beyond the people columns.
        try people.validate(keys: ["id", "name", "deleted"], optional: ["hangoutCadence"])
    }

    /// The exact read grants the service's hub token needs besides its two streams.
    public var scopes: [String] { people.columns.map { "tables:read:\(people.table):\($0)" }.sorted() }
}

public struct PushStep: Sendable {
    public let alerts: [(alert: NearbyAlert, name: String)]
}

/// One evaluation: new friend checks from the stream, this person's latest fix as a city,
/// the approved visit rules, and the names for whoever was confirmed nearby.
public struct NearbyEvaluator: Sendable {
    let hub: any CircleHTTPClient
    let checksStream: String
    let locationStream: String
    let bindings: PushBindings
    /// City-level place for a coordinate, or nil when the geocoder has no answer.
    let geocode: @Sendable (Double, Double) async -> CurrentPlace?
    let historyDays: @Sendable () -> Int?
    /// Pages per run: the first run walks the whole stream; later runs read a page or two.
    var maxPages = 5_000

    public init(hub: any CircleHTTPClient, checksStream: String, locationStream: String, bindings: PushBindings,
                geocode: @escaping @Sendable (Double, Double) async -> CurrentPlace?,
                historyDays: @escaping @Sendable () -> Int? = { NearbyAlertPreferences.defaultDays }) {
        self.hub = hub; self.checksStream = checksStream; self.locationStream = locationStream
        self.bindings = bindings; self.geocode = geocode
        self.historyDays = historyDays
    }

    /// Save the visit before sending so a restart cannot replay a push APNs may have accepted.
    public func evaluateAndDeliver(_ state: inout PushState, now: Date,
                                   persist: (PushState) throws -> Void,
                                   deliver: (PushStep) async -> Void) async throws {
        var nextState = state
        let pending = try await step(&nextState, now: now)
        try persist(nextState)
        state = nextState
        await deliver(pending)
    }

    public func step(_ state: inout PushState, now: Date) async throws -> PushStep {
        let reader = CircleStreamReader(client: hub)
        var checks: [FriendCityCheck] = [], cursor = state.cursor
        for _ in 0..<maxPages {
            let page = try await reader.page(stream: checksStream, cursor: cursor)
            checks += page.entries.flatMap { Self.checks(in: $0.body) }
            guard let next = page.nextCursor else { break }
            cursor = next
        }
        let candidates = state.watch.observe(checks, place: await place(), now: now)
        let alerts = try await recoverNearbyHistory(candidates, reader: reader)
        state.cursor = cursor
        guard !alerts.isEmpty else { return PushStep(alerts: []) }
        let tables = CirclePeopleReader(client: hub)
        let people = try bindings.people.rows(try await tables.read(bindings.people)).filter { $0["deleted"] is NSNull }
        let names = Dictionary(people.compactMap { row -> (String, String)? in
            guard let id = row["id"] as? String, let name = row["name"] as? String else { return nil }
            return (id, name)
        }, uniquingKeysWith: { first, _ in first })
        return PushStep(alerts: alerts.map { ($0, names[$0.personID] ?? "Someone in Circle") })
    }

    /// One append is one record; historical batch bodies are arrays of records.
    static func checks(in body: String) -> [FriendCityCheck] {
        guard let array = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [Any] else {
            return FriendCityCheck.parse(body).map { [$0] } ?? []
        }
        return array.compactMap { element in
            (try? JSONSerialization.data(withJSONObject: element)).flatMap { FriendCityCheck.parse(String(decoding: $0, as: UTF8.self)) }
        }
    }

    /// The newest append on the location stream is the latest fix (OwnTracks `lat`/`lon`).
    private func place() async -> CurrentPlace? {
        guard let reply = try? await hub.request(path: "/v1/streams/\(locationStream)/tail", method: "GET", body: nil, maxBytes: 65_536),
              reply.status == 200,
              let fix = try? JSONSerialization.jsonObject(with: reply.data, options: .fragmentsAllowed) as? [String: Any],
              let lat = fix["lat"] as? Double, let lon = fix["lon"] as? Double,
              (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        return await geocode(lat, lon)
    }
}
