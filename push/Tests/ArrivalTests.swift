import CircleGraph
import Foundation
import Testing
@testable import CirclePush

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let home = CurrentPlace(city: "City A", district: nil, region: "Region A",
                                country: "Country A", countryCode: "AA")
private let away = CurrentPlace(city: "City B", district: nil, region: "Region A",
                                country: "Country A", countryCode: "AA")

@Test func confirmsFreshArrivalsAndExcludesFindMyAcrossRestart() throws {
    let people = [
        ArrivalCandidate(id: "p1", name: "Person 1", city: "City A, Region A", country: "Country A"),
        ArrivalCandidate(id: "p2", name: "Person 2", city: "City A", country: "AA"),
        ArrivalCandidate(id: "p3", name: "Person 3", city: "City A", country: "Country B"),
    ]
    var watch = ArrivalWatch()
    func observe(_ place: CurrentPlace, at minute: Double, age: Double = 0,
                 roster: Set<String>? = ["p2"]) -> [String] {
        let now = start.addingTimeInterval(minute * 60)
        return watch.observe(place, fixAt: now.addingTimeInterval(-age), now: now,
                             candidates: people, findMyIDs: roster).map(\.id)
    }
    #expect(observe(home, at: 0, roster: nil).isEmpty)
    #expect(observe(home, at: 1).isEmpty)
    #expect(observe(home, at: 6) == ["p1"])
    watch = try JSONDecoder().decode(ArrivalWatch.self, from: JSONEncoder().encode(watch))
    #expect(observe(away, at: 7).isEmpty)
    #expect(observe(away, at: 12, age: 1_000).isEmpty)
    #expect(observe(home, at: 13).isEmpty)
    #expect(observe(away, at: 20).isEmpty)
    #expect(observe(away, at: 25).isEmpty)
    #expect(observe(home, at: 26).isEmpty)
    #expect(observe(home, at: 31) == ["p1"])
}

@Test func arrivalMessageDescribesASavedBaseAndHonorsPrivacy() {
    let candidate = ArrivalCandidate(id: "p1", name: "Person 1", city: "City A", country: nil)
    let visible = candidate.notification(hideNames: false)
    #expect(visible.body.contains("saved city"))
    let hidden = candidate.notification(hideNames: true)
    #expect(!hidden.title.contains(candidate.name) && !hidden.body.contains(candidate.city))
}
