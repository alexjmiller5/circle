import CircleGraph
import Foundation

private struct HistoricalFix: Decodable, Hashable, Sendable {
    let lat: Double
    let lon: Double
    let tst: Double
    var at: Date { Date(timeIntervalSince1970: tst) }
    var valid: Bool {
        tst.isFinite && tst > 0 && (-90...90).contains(lat) && (-180...180).contains(lon)
    }
}

private enum HistoryReadError: Error {
    case pageLimitReached
}

private struct HistoryEvidence {
    var firstAway: Date?
    var lastNearby: Date?
}

extension NearbyEvaluator {
    func recoverNearbyHistory(_ alerts: [NearbyAlert], reader: CircleStreamReader) async throws -> [NearbyAlert] {
        guard !alerts.isEmpty, let days = historyDays(), NearbyAlertPreferences.dayRange.contains(days) else { return alerts }
        let threshold = Double(days) * 86_400
        let pending = alerts.indices.filter {
            alerts[$0].historyEnd != nil && (alerts[$0].absenceSeconds ?? 0) < threshold
        }
        guard let first = pending.compactMap({ alerts[$0].historyEnd }).min(),
              let end = pending.compactMap({ alerts[$0].historyEnd }).max() else { return alerts }
        // OwnTracks can go quiet while stationary. Look past the threshold for
        // a corroborating fix, within Soma's 366-day range and the visit bounds.
        let oldestAllowed = end.addingTimeInterval(-366 * 86_400)
        let start = max(oldestAllowed, first.addingTimeInterval(-threshold - 48 * 3_600))
        let people = Set(pending.map { alerts[$0].personID })
        let ends = Dictionary(pending.compactMap { index in
            alerts[index].historyEnd.map { (alerts[index].personID, $0) }
        }, uniquingKeysWith: min)

        do {
            let fixes = try await readHistory(locationStream, range: start..<end, reader: reader) { body in
                let data = Data(body.utf8)
                if let batch = try? JSONDecoder().decode([HistoricalFix].self, from: data) { return batch.filter(\.valid) }
                if let fix = try? JSONDecoder().decode(HistoricalFix.self, from: data), fix.valid { return [fix] }
                return []
            }
            let byTime = Dictionary(grouping: Set(fixes).filter { $0.at >= start && $0.at < end }, by: \.tst)
            let ordered = byTime.values.compactMap { matches in
                matches.count == 1 ? matches.first : nil
            }.sorted { $0.tst < $1.tst }
            guard !ordered.isEmpty else { return alerts }
            // Seek only to times where a contemporaneous own fix can corroborate a friend check.
            let windows = historyWindows(ordered, end: end)
            var nearbyChecks: [FriendCityCheck] = []
            for offset in stride(from: 0, to: windows.count, by: 6) {
                let batch = windows.dropFirst(offset).prefix(6)
                let found = try await withThrowingTaskGroup(of: [FriendCityCheck].self) { group in
                    for window in batch {
                        group.addTask {
                            try await readHistory(checksStream, range: window, reader: reader) { body in
                                Self.checks(in: body).filter { people.contains($0.personID) }
                            }
                        }
                    }
                    var result: [FriendCityCheck] = []
                    for try await page in group { result += page }
                    return result
                }
                nearbyChecks += found
            }
            let evidence = await compareHistory(nearbyChecks, fixes: ordered, ends: ends)
            var resolved = alerts
            for index in pending {
                let alert = alerts[index]
                guard let end = alert.historyEnd, let history = evidence[alert.personID] else { continue }
                if let nearby = history.lastNearby {
                    resolved[index].absenceSeconds = end.timeIntervalSince(nearby)
                } else if let away = history.firstAway {
                    resolved[index].absenceSeconds = max(alert.absenceSeconds ?? 0, end.timeIntervalSince(away))
                }
            }
            return resolved
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The locally confirmed interval still applies if the archive is unavailable.
            return alerts
        }
    }

    private func historyWindows(_ fixes: [HistoricalFix], end: Date) -> [Range<Date>] {
        var ranges: [Range<Date>] = []
        for fix in fixes {
            // 15 minutes of contemporaneous evidence plus up to 15 minutes of ingestion delay.
            let until = min(end.addingTimeInterval(900), fix.at.addingTimeInterval(1800))
            if let last = ranges.last, fix.at <= last.upperBound {
                ranges[ranges.count - 1] = last.lowerBound..<max(last.upperBound, until)
            } else {
                ranges.append(fix.at..<until)
            }
        }
        return ranges
    }

    private func compareHistory(_ checks: [FriendCityCheck], fixes: [HistoricalFix],
                                ends: [String: Date]) async -> [String: HistoryEvidence] {
        var evidence: [String: HistoryEvidence] = [:]
        var places: [String: CurrentPlace] = [:]
        var tried: Set<String> = []
        var index = 0
        for check in checks.sorted(by: { $0.checkedAt < $1.checkedAt }) {
            guard let end = ends[check.personID], check.checkedAt < end else { continue }
            while index + 1 < fixes.count, fixes[index + 1].at <= check.checkedAt { index += 1 }
            let fix = fixes[index]
            guard (0...900).contains(check.checkedAt.timeIntervalSince(fix.at)) else { continue }
            let key = String(format: "%.3f,%.3f", fix.lat, fix.lon)
            if tried.insert(key).inserted { places[key] = await geocode(fix.lat, fix.lon) }
            guard let place = places[key], let nearby = check.historicalNearby(to: place) else { continue }
            if nearby {
                evidence[check.personID, default: HistoryEvidence()].lastNearby = check.checkedAt
            } else if evidence[check.personID]?.firstAway == nil {
                evidence[check.personID, default: HistoryEvidence()].firstAway = check.checkedAt
            }
        }
        return evidence
    }

    private func readHistory<T: Sendable>(_ stream: String, range: Range<Date>, reader: CircleStreamReader,
                                          decode: (String) -> [T]) async throws -> [T] {
        var entries: [T] = []
        var cursor: String?
        for _ in 0..<maxPages {
            let page = try await reader.page(stream: stream, cursor: cursor, range: range)
            entries += page.entries.flatMap { decode($0.body) }
            guard let next = page.nextCursor else { return entries }
            cursor = next
        }
        throw HistoryReadError.pageLimitReached
    }
}
