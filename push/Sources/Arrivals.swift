import CircleGraph
import Foundation

public struct ArrivalCandidate: Sendable {
    public let id: String
    public let name: String
    public let city: String
    public let country: String?

    public func notification(hideNames: Bool) -> (title: String, body: String) {
        if hideNames { return ("Time for a hangout", "Someone on your arrival list is based in this area.") }
        return ("Make plans with \(name)?", "You arrived in their saved city, \(city).")
    }
}

/// Persist the confirmed city so restarting the service does not repeat an arrival.
struct ArrivalWatch: Codable, Sendable {
    private struct City: Codable, Equatable, Sendable {
        let name: String
        let region: String?
        let country: String
    }
    private struct Observation: Codable, Sendable {
        let city: City
        let at: Date
    }
    private var confirmed: City?
    private var pending: Observation?
    private var lastFix: Date?

    mutating func observe(_ place: CurrentPlace, fixAt: Date, now: Date,
                          candidates: [ArrivalCandidate], findMyIDs: Set<String>?) -> [ArrivalCandidate] {
        guard let findMyIDs, let name = Self.key(place.city),
              let country = Self.key(place.countryCode) ?? Self.key(place.country),
              fixAt <= now, now.timeIntervalSince(fixAt) <= 900,
              lastFix.map({ fixAt > $0 }) ?? true else { return [] }
        let city = City(name: name, region: Self.key(place.region), country: country)
        lastFix = fixAt
        guard city != confirmed else { pending = nil; return [] }
        guard let pending, pending.city == city, fixAt.timeIntervalSince(pending.at) <= 900 else {
            pending = Observation(city: city, at: fixAt)
            return []
        }
        guard fixAt.timeIntervalSince(pending.at) >= 300 else { return [] }
        confirmed = city
        self.pending = nil
        let countryNames = Set([Self.key(place.country), Self.key(place.countryCode)].compactMap { $0 })
        return candidates.filter { candidate in
            let base = candidate.city.components(separatedBy: ",")[0]
            let countryMatches = Self.key(candidate.country).map { countryNames.contains($0) } ?? true
            return !findMyIDs.contains(candidate.id) && Self.key(base) == city.name && countryMatches
        }
    }

    private static func key(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
