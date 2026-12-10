import Foundation

enum NearbyRelation: String, Codable, Sendable { case nearby, away, unknown }

/// One successful source check, after canonical identity, area and freshness
/// reconciliation. checkedAt is collection time, never an invented GPS fix.
/// Unknown source age, paused sources and incomplete area matches stay unknown.
struct NearbyCheck: Sendable {
    let id: String
    let checkedAt: Date
    let relation: NearbyRelation
    let sourceAgeSeconds: Double?
    let available: Bool
}

struct NearbyArrival: Sendable {
    let absenceSeconds: TimeInterval?
}

/// Persist per canonical person and consumer profile. This models one device's
/// visit evidence; cross-device delivery deduplication is a separate service.
struct NearbyVisit: Codable, Sendable {
    private struct Candidate: Codable, Sendable {
        let nearby: Bool
        let checkedAt: Date
        let checkID: String
    }
    private var confirmedInside = false
    private var candidate: Candidate?
    private var latestCheckedAt: Date?
    private var latestCheckID: String?
    private var lastSeenAt: Date?
    private var firstAwayAt: Date?

    /// Returns an arrival once on confirmed entry. Unknown/missing evidence cannot
    /// establish departure. Both entry and departure need checks five minutes
    /// apart; freshness has no default until actual source cadence is measured.
    mutating func observe(_ check: NearbyCheck, now: Date, freshnessSeconds: Double) -> NearbyArrival? {
        guard !check.id.isEmpty, check.checkedAt.timeIntervalSince1970.isFinite,
              now.timeIntervalSince1970.isFinite, check.checkedAt <= now else { return nil }
        if let latestCheckedAt, check.checkedAt < latestCheckedAt { return nil }
        guard check.id != latestCheckID, check.id != candidate?.checkID else { return nil }
        if let latestCheckedAt, check.checkedAt == latestCheckedAt {
            candidate = nil // Conflicting checks at the same source collection time.
            return nil
        }
        latestCheckedAt = check.checkedAt
        latestCheckID = check.id
        guard freshnessSeconds.isFinite, freshnessSeconds > 0, check.available,
              let age = check.sourceAgeSeconds, age.isFinite, age >= 0,
              age + now.timeIntervalSince(check.checkedAt) <= freshnessSeconds,
              check.relation != .unknown else {
            candidate = nil
            return nil
        }
        let nearby = check.relation == .nearby
        if !nearby, firstAwayAt == nil { firstAwayAt = check.checkedAt }
        guard nearby != confirmedInside else {
            if nearby { lastSeenAt = check.checkedAt }
            candidate = nil
            return nil
        }
        if let candidate, candidate.nearby == nearby {
            guard check.checkedAt.timeIntervalSince(candidate.checkedAt) >= 300 else { return nil }
            confirmedInside = nearby
            self.candidate = nil
            guard nearby else { return nil }
            let previous = lastSeenAt ?? firstAwayAt
            lastSeenAt = check.checkedAt
            return NearbyArrival(absenceSeconds: previous.map { candidate.checkedAt.timeIntervalSince($0) })
        }
        candidate = Candidate(nearby: nearby, checkedAt: check.checkedAt, checkID: check.id)
        return nil
    }
}
