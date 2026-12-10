import Foundation
import Testing
@testable import CircleGraph

@MainActor private final class MemoryCredentialStore: CircleCredentialStore {
    var value: StoredCircleConnection?
    func load() throws -> StoredCircleConnection? { value }
    func save(_ value: StoredCircleConnection) throws { self.value = value }
    func clear() throws { value = nil }
}

private actor ConnectionFixture: CircleHTTPClient {
    let fingerprint: String
    let bindings: CirclePeopleBindings
    var registryContract = false
    var registryLaterPageFails = false
    var registryAuthFault: String?
    var registryBodies: [Data] = []
    func useRegistryContract(authFault: String? = nil) { registryContract = true; registryAuthFault = authFault }
    func failRegistryLaterPage() { registryLaterPageFails = true }
    var failRows = false
    var failHistory = false
    func failHistoryReads() { failHistory = true }
    var requestedPaths: [String] = []
    var revocations = 0
    /// Statuses for the next revocations, in order; then revocations succeed.
    var revocationStatuses: [Int] = []
    func denyFirstRevocation() { revocationStatuses = [401] }
    func answerRevocations(_ statuses: [Int]) { revocationStatuses = statuses }
    init(fingerprint: String, bindings: CirclePeopleBindings) { self.fingerprint = fingerprint; self.bindings = bindings }
    func failNextRows() { failRows = true }
    var profileID = CircleReaderProfile.circleID
    var revision = String(repeating: "b", count: 64)
    func approve(profile id: String, revision: String) { profileID = id; self.revision = revision }
    var sessionStatus = 200
    func answerSession(_ status: Int) { sessionStatus = status }
    func request(path: String, method: String, body: Data?, maxBytes: Int) async throws -> CircleHTTPReply {
        requestedPaths.append(path)
        let profile = ["id":profileID, "revision":revision]
        var value: [String: Any]
        switch path {
        case "/v1/session":
            if method == "POST" {
                revocations += 1
                if !revocationStatuses.isEmpty {
                    return CircleHTTPReply(status: revocationStatuses.removeFirst(), data: Data("{}".utf8))
                }
                value = ["logged_out":true]
            }
            else if sessionStatus != 200 { return CircleHTTPReply(status: sessionStatus, data: Data("{}".utf8)) }
            else { value = ["name":"device:\(fingerprint)", "scopes":registryAuthFault == "missingGrant" ? bindings.scopes.filter { $0 != "tables:read:circles:source_label" }
                            : registryAuthFault == "extraGrant" ? bindings.scopes + ["tables:read:unrelated:id"] : bindings.scopes,
                           "enrollmentProfile":profile,
                           "capabilities":["row_api":"v1", "schema":"none", "replica_sync":false]] }
        case "/v1/consumer/config":
            value = ["profile":registryAuthFault == "wrongRevision" ? ["id":profileID,"revision":String(repeating:"c",count:64)] : profile, "config":["version":1,"namespace":"circle.reader","bindings":try JSONSerialization.jsonObject(with: JSONEncoder().encode(bindings))]]
        case "/v1/rows/pull":
            if failRows { throw CircleConnectionError.unavailable }
            let table = try JSONSerialization.jsonObject(with: body!) as! [String:Any]
            if registryContract {
                registryBodies.append(body!)
                if table["table"] as? String == "circles" {
                    let columns = Set(table["columns"] as? [String] ?? [])
                    let allowed = Set(["id","source_label","name","kind","period_label","starts_on","ends_on","parent_id","linked_person_id","deleted_at"])
                    guard columns == allowed, table["limit"] as? Int == 200 else { throw CircleConnectionError.invalidResponse }
                    if let after = table["after"] as? String {
                        guard after == "g2" else { throw CircleConnectionError.invalidResponse }
                        if registryLaterPageFails { return CircleHTTPReply(status:503,data:Data("{}".utf8)) }
                        value = ["rows":[registryDefinition("g3",label:"Dated",start:"2026-01-01",end:"2026-01-02")],"next_cursor":NSNull()]
                    } else {
                        value = ["rows":[registryDefinition("g1",label:"caf\u{00e9}"),
                            registryDefinition("g2",label:"cafe\u{0301}",parent:"g1",person:"p1",period:"Confirmed era")],"next_cursor":"g2"]
                    }
                    return CircleHTTPReply(status:200,data:try JSONSerialization.data(withJSONObject:value))
                }
                if table["table"] as? String == "contacts" {
                    value = ["rows":[["id":"p1","label":registryLaterPageFails ? "Person 1 refreshed" : "Person 1",
                        "groups":String(decoding:try JSONEncoder().encode(["caf\u{00e9}","cafe\u{0301}","caf\u{00e9}","Unmapped","Dated"]),as:UTF8.self),"deleted_at":NSNull()]],"next_cursor":NSNull()]
                    return CircleHTTPReply(status:200,data:try JSONSerialization.data(withJSONObject:value))
                }
            }
            if failHistory && table["table"] as? String == "talk_summary" { return CircleHTTPReply(status: 503, data: Data("{}".utf8)) }
            value = ["rows":table["table"] as? String == "talk_summary" ? [[
                "id":"p1:sms", "who":"p1", "via":"sms", "sent_at":"2026-09-01T10:00:00.000Z", "got_at":NSNull(), "answered_at":NSNull(),
                "answered_secs":NSNull(), "call_at":NSNull(), "sent_n":1, "got_n":0, "answered_n":0, "missed_n":0, "from_at":NSNull(),
                "to_at":NSNull(), "refreshed_at":"2026-10-09T00:00:00.000Z", "review":NSNull(), "updated_at":"2026-10-09T00:00:00.000Z",
                "deleted_at":NSNull()]] : table["table"] as? String == "contacts" ? [["id":"p1","label":"Person 1","groups":NSNull(),"deleted_at":NSNull()]] : [], "next_cursor":NSNull()]
        default: throw CircleConnectionError.invalidResponse
        }
        return CircleHTTPReply(status: 200, data: try JSONSerialization.data(withJSONObject: value))
    }
}

@Test @MainActor func connectionStoresOnlyValidatedProfileAndRefreshFailurePreservesGraph() async throws {
    let bindings = CirclePeopleBindings(
        people: .init(table:"contacts", fields:["id":"id","name":"label","circles":"groups","deleted":"deleted_at"]),
        relations: .init(table:"links", fields:["id":"id","person":"subject","related":"object","kind":"kind","deleted":"deleted_at"]),
        locations: .init(table:"bases", fields:["id":"id","person":"person","city":"city","country":"country","start":"start","end":"end","deleted":"deleted_at"]))
    let candidate = CircleDeviceCandidate(token: "fixture-candidate")
    let fixture = ConnectionFixture(fingerprint: candidate.fingerprint, bindings: bindings)
    let store = MemoryCredentialStore()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = CircleGraphCache(directory: directory)
    let model = CircleConnectionModel(store: store, cache: cache, candidate: { candidate }, client: { _,_ in fixture })
    await model.connect(endpoint: "https://example.invalid")
    #expect(model.graph?.byID["p1"]?.name == "Person 1")
    #expect(store.value?.profile.scopes == bindings.scopes)
    #expect(model.approvalURL == nil)
    try model.selectSelf("p1")
    #expect(model.graph?.selfID == "p1")
    #expect(throws: (any Error).self) { try model.selectSelf("missing") }
    #expect(model.graph?.selfID == "p1")
    let profile = try #require(store.value?.preferenceKey)
    #expect(try cache.load(profile: profile)?.graph.byID["p1"]?.name == "Person 1")
    await fixture.failNextRows()
    let restored = CircleConnectionModel(store: store, cache: cache, client: { _,_ in fixture })
    await restored.restore()
    #expect(restored.graph?.byID["p1"]?.name == "Person 1")
    #expect(restored.failure != nil)
    #expect(restored.graph?.selfID == "p1")
    await model.refresh()
    #expect(model.graph?.byID["p1"]?.name == "Person 1")
    #expect(model.failure != nil)
    // An outage is no proof of revocation: the connection stays until the service confirms.
    await fixture.answerRevocations([503])
    await model.disconnect()
    #expect(store.value != nil)
    await model.disconnect()
    #expect(store.value == nil)
    #expect(model.graph == nil)
    #expect(try cache.load(profile: profile) == nil)
}

/// A Circle update can need wider access than the saved device credential was approved for.
@Test @MainActor func aConnectionApprovedForAnOlderProfileAsksToReconnectAndKeepsPeople() async throws {
    let bindings = CirclePeopleBindings(
        people: .init(table:"contacts", fields:["id":"id","name":"label","circles":"groups","deleted":"deleted_at"]),
        relations: .init(table:"links", fields:["id":"id","person":"subject","related":"object","kind":"kind","deleted":"deleted_at"]),
        locations: .init(table:"bases", fields:["id":"id","person":"person","city":"city","country":"country","start":"start","end":"end","deleted":"deleted_at"]))
    let candidate = CircleDeviceCandidate(token: "fixture-candidate")
    let fixture = ConnectionFixture(fingerprint: candidate.fingerprint, bindings: bindings)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = MemoryCredentialStore()
    let model = CircleConnectionModel(store: store, cache: CircleGraphCache(directory: directory),
                                      candidate: { candidate }, client: { _,_ in fixture })
    await model.connect(endpoint: "https://example.invalid")
    #expect(model.failure == nil && model.graph?.byID["p1"] != nil)
    for (id, revision) in [("circle-older-v0", String(repeating: "b", count: 64)), (CircleReaderProfile.circleID, String(repeating: "c", count: 64))] {
        await fixture.approve(profile: id, revision: revision)
        await model.refresh()
        #expect(model.failure == CircleConnectionError.reconnectRequired.localizedDescription)
        #expect(model.graph?.byID["p1"]?.name == "Person 1")
    }
    // A revoked credential needs the same new approval; an outage only needs a later retry.
    for (status, error) in [(401, CircleConnectionError.reconnectRequired), (403, .reconnectRequired), (503, .unavailable), (429, .unavailable)] {
        await fixture.answerSession(status)
        await model.refresh()
        #expect(model.failure == error.localizedDescription)
    }
    // An approved credential the service no longer accepts is already dead: forget it here
    // instead of trapping the user (a pending candidate's 401 still proves nothing).
    await fixture.answerRevocations([401])
    await model.disconnect()
    #expect(store.value == nil && model.connection == nil)
    #expect(model.cleanupMessage == "The service had already revoked this device.")
}

private actor PausedSession: CircleHTTPClient {
    let base: ConnectionFixture
    private var started = false
    private var observer: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?
    init(_ base: ConnectionFixture) { self.base = base }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { observer = $0 }
    }
    func resume() { release?.resume(); release = nil }
    func request(path: String, method: String, body: Data?, maxBytes: Int) async throws -> CircleHTTPReply {
        if path == "/v1/session" && method == "GET" && !started {
            await withCheckedContinuation { continuation in
                release = continuation; started = true; observer?.resume(); observer = nil
            }
        }
        return try await base.request(path: path, method: method, body: body, maxBytes: maxBytes)
    }
}

@Test @MainActor func cancelledEnrollmentCannotInstallALateApprovedReply() async throws {
    let bindings = CirclePeopleBindings(
        people: .init(table:"contacts", fields:["id":"id","name":"label","circles":"groups","deleted":"deleted_at"]),
        relations: .init(table:"links", fields:["id":"id","person":"subject","related":"object","kind":"kind","deleted":"deleted_at"]),
        locations: .init(table:"bases", fields:["id":"id","person":"person","city":"city","country":"country","start":"start","end":"end","deleted":"deleted_at"]))
    let candidate = CircleDeviceCandidate(token: "fixture-candidate")
    let source = ConnectionFixture(fingerprint: candidate.fingerprint, bindings: bindings)
    await source.denyFirstRevocation()
    let paused = PausedSession(source)
    let store = MemoryCredentialStore()
    let model = CircleConnectionModel(store: store, candidate: { candidate }, client: { _,_ in paused })
    let connecting = Task { await model.connect(endpoint: "https://example.invalid") }
    await paused.waitUntilStarted()
    await model.cancel()
    // A pending candidate's 401 is no proof: it might still be approved later.
    #expect(model.cleanupMessage?.hasPrefix("Revocation is not confirmed") == true)
    await paused.resume()
    await connecting.value
    #expect(await source.revocations == 2)
    #expect(store.value == nil)
    #expect(model.graph == nil)
    #expect(model.approvalURL == nil)
}

@Test @MainActor func photoProfileWithFileGrantEnrollsAndStoresItsPrefixes() async throws {
    let base = CirclePeopleBindings(
        people: .init(table:"contacts", fields:["id":"id","name":"label","circles":"groups","deleted":"deleted_at"]),
        relations: .init(table:"links", fields:["id":"id","person":"subject","related":"object","kind":"kind","deleted":"deleted_at"]),
        locations: .init(table:"bases", fields:["id":"id","person":"person","city":"city","country":"country","start":"start","end":"end","deleted":"deleted_at"]))
    let bindings = CirclePeopleBindings(people: base.people, relations: base.relations, locations: base.locations,
        photos: .init(table: "pictures", fields: ["id":"id","person":"person","platform":"source","key":"object_key","sha256":"digest",
                                                  "fetched":"fetched_at","updated":"updated_at","deleted":"deleted_at"],
                      files: ["pictures/people/"]))
    let candidate = CircleDeviceCandidate(token: "fixture-candidate")
    let fixture = ConnectionFixture(fingerprint: candidate.fingerprint, bindings: bindings)
    let store = MemoryCredentialStore()
    let model = CircleConnectionModel(store: store, candidate: { candidate }, client: { _,_ in fixture })
    await model.connect(endpoint: "https://example.invalid")
    #expect(model.failure == nil)
    #expect(store.value?.profile.scopes.contains("files:read:pictures/people/") == true)
    #expect(store.value?.bindings.photos?.files == ["pictures/people/"])
    #expect(model.graph?.byID["p1"]?.photoChoices.isEmpty == true)
    #expect(await fixture.requestedPaths.filter { $0 == "/v1/rows/pull" }.count == 4)
}

@Test @MainActor func historyProfileReadsSummariesAndAFailedHistoryReadKeepsTheLastOne() async throws {
    var bindings = CirclePeopleBindings(
        people: .init(table:"contacts", fields:["id":"id","name":"label","circles":"groups","deleted":"deleted_at"]),
        relations: .init(table:"links", fields:["id":"id","person":"subject","related":"object","kind":"kind","deleted":"deleted_at"]),
        locations: .init(table:"bases", fields:["id":"id","person":"person","city":"city","country":"country","start":"start","end":"end","deleted":"deleted_at"]))
    bindings.summaries = summaryTable; bindings.imports = importTable; bindings.contacts = contactTable
    let candidate = CircleDeviceCandidate(token: "fixture-candidate")
    let fixture = ConnectionFixture(fingerprint: candidate.fingerprint, bindings: bindings)
    let store = MemoryCredentialStore()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = CircleGraphCache(directory: directory)
    let model = CircleConnectionModel(store: store, cache: cache, candidate: { candidate }, client: { _,_ in fixture })
    await model.connect(endpoint: "https://example.invalid")
    #expect(model.failure == nil)
    #expect(store.value?.profile.scopes.contains("tables:read:talk_runs:why") == true)
    let first = try #require(model.history)
    #expect(first.channels["p1"]?.first?.sent == 1)
    #expect(try cache.load(profile: try #require(store.value?.preferenceKey))?.history == first)
    await fixture.failHistoryReads()
    await model.refresh()
    #expect(model.failure == nil)
    #expect(model.graph?.byID["p1"] != nil)
    #expect(model.history == first)
    #expect(model.historyFailure != nil)
}

@Test @MainActor func optionalRegistryProfileConnectsThroughExactNativeBindingValidation() async throws {
    let legacy = CirclePeopleBindings(
        people:.init(table:"contacts",fields:["id":"id","name":"label","circles":"groups","deleted":"deleted_at"]),
        relations:.init(table:"links",fields:["id":"id","person":"subject","related":"object","kind":"kind","deleted":"deleted_at"]),
        locations:.init(table:"bases",fields:["id":"id","person":"person","city":"city","country":"country","start":"start","end":"end","deleted":"deleted_at"]))
    var config = try JSONSerialization.jsonObject(with:JSONEncoder().encode(legacy)) as! [String:Any]
    config["circleDefinitions"] = ["table":"definitions","fields":Dictionary(uniqueKeysWithValues:
        ["id","sourceLabel","name","kind","periodLabel","start","end","parent","person","deleted"].map { ($0,$0) })]
    let bindings = try JSONDecoder().decode(CirclePeopleBindings.self,from:JSONSerialization.data(withJSONObject:config))
    let candidate = CircleDeviceCandidate(token:"fixture-optional-registry")
    let fixture = ConnectionFixture(fingerprint:candidate.fingerprint,bindings:bindings)
    let store = MemoryCredentialStore()
    let model = CircleConnectionModel(store:store,candidate:{ candidate },client:{ _,_ in fixture })
    await model.connect(endpoint:"https://example.invalid")
    #expect(model.failure == nil)
    #expect(model.graph?.people.count == 1)
    #expect(model.graph?.circleMetadata?.unavailable == false)
    #expect(store.value?.profile.scopes == bindings.scopes)
}

private func registryDefinition(_ id: String, label: String, parent: Any = NSNull(), person: Any = NSNull(),
                                period: Any = NSNull(), start: Any = NSNull(), end: Any = NSNull()) -> [String:Any] {
    ["id":id,"source_label":label,"name":label,"kind":NSNull(),"period_label":period,"starts_on":start,
     "ends_on":end,"parent_id":parent,"linked_person_id":person,"deleted_at":NSNull()]
}
private func rolloutContractBindings() -> CirclePeopleBindings {
    var value = CirclePeopleBindings(
        people:.init(table:"contacts",fields:["id":"id","name":"label","circles":"groups","deleted":"deleted_at"]),
        relations:.init(table:"links",fields:["id":"id","person":"subject","related":"object","kind":"kind","deleted":"deleted_at"]),
        locations:.init(table:"bases",fields:["id":"id","person":"person","city":"city","country":"country","start":"start","end":"end","deleted":"deleted_at"]))
    value.circleDefinitions = .init(table:"circles",fields:["id":"id","sourceLabel":"source_label","name":"name","kind":"kind",
        "periodLabel":"period_label","start":"starts_on","end":"ends_on","parent":"parent_id","person":"linked_person_id","deleted":"deleted_at"])
    return value
}

@Test @MainActor func exactRegistryRolloutMappingConnectsReadsCachesAndSurvivesLaterPageFailure() async throws {
    let bindings = rolloutContractBindings(), candidate = CircleDeviceCandidate(token:"fictional-registry-contract")
    let fixture = ConnectionFixture(fingerprint:candidate.fingerprint,bindings:bindings)
    await fixture.useRegistryContract()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:directory) }
    let cache = CircleGraphCache(directory:directory), store = MemoryCredentialStore()
    let model = CircleConnectionModel(store:store,cache:cache,candidate:{ candidate },client:{ _,_ in fixture })
    await model.connect(endpoint:"https://example.invalid")
    #expect(model.failure == nil)
    let graph = try #require(model.graph), metadata = try #require(graph.circleMetadata)
    #expect(metadata.unavailable == false && metadata.definitions.count == 3)
    let first = try #require(graph.circleDefinition(for:"caf\u{00e9}"))
    #expect(first.kind == nil && first.periodLabel == nil && first.start == nil && first.end == nil && first.parent == nil && first.person == nil)
    let second = try #require(graph.circleDefinition(for:"cafe\u{0301}"))
    #expect(second.parent == "g1" && second.person == "p1" && second.periodLabel == "Confirmed era")
    #expect(second.start == nil && second.end == nil)
    #expect(graph.circleDefinition(for:"Dated")?.start == "2026-01-01")
    #expect(graph.circleDefinition(for:"Dated")?.end == "2026-01-02")
    #expect(graph.circleDefinition(for:"Unmapped") == nil)
    let groups = graph.groups(by:.circles,location:.base)
    #expect(Set(groups.map(\.id)) == ["circle:id:g1","circle:id:g2","circle:id:g3","circle:value:Unmapped"])
    #expect(groups.allSatisfy { $0.members == ["p1"] })
    #expect(graph.people[0].circles.count == 5)
    let delta = Set(bindings.scopes.filter { $0.hasPrefix("tables:read:circles:") })
    #expect(delta == Set(["id","source_label","name","kind","period_label","starts_on","ends_on","parent_id","linked_person_id","deleted_at"].map { "tables:read:circles:" + $0 }))
    #expect(store.value?.profile.scopes == bindings.scopes)
    let profile = try #require(store.value?.preferenceKey)
    #expect(try cache.load(profile:profile)?.graph.circleMetadata == metadata)
    await fixture.failRegistryLaterPage()
    let restored = CircleConnectionModel(store:store,cache:cache,client:{ _,_ in fixture })
    await restored.restore()
    #expect(restored.failure == nil)
    #expect(restored.graph?.people[0].name == "Person 1 refreshed")
    #expect(restored.graph?.circleMetadata?.definitions == metadata.definitions)
    #expect(restored.graph?.circleMetadata?.unavailable == true)
    #expect(restored.graph?.people[0].circles.map { Data($0.utf8) } == graph.people[0].circles.map { Data($0.utf8) })
    #expect(try cache.load(profile:profile)?.graph.circleMetadata?.unavailable == true)
    let bodies = await fixture.registryBodies
    let requests = try bodies.map { try JSONSerialization.jsonObject(with:$0) as! [String:Any] }
    let definitions = requests.filter { $0["table"] as? String == "circles" }
    #expect(definitions.count == 4)
    #expect(definitions.compactMap { $0["after"] as? String } == ["g2","g2"])
    for request in requests {
        #expect(Set(request.keys).isSubset(of:["table","columns","limit","after"]))
        #expect(["contacts","links","bases","circles"].contains(request["table"] as? String ?? ""))
    }
    #expect(Set(await fixture.requestedPaths) == ["/v1/session","/v1/consumer/config","/v1/rows/pull"])
}

@Test @MainActor func exactRegistryContractRejectsMissingExtraGrantsAndWrongConfigRevisionBeforeRows() async throws {
    for fault in ["missingGrant","extraGrant","wrongRevision"] {
        let candidate = CircleDeviceCandidate(token:"fictional-registry-negative-" + fault)
        let fixture = ConnectionFixture(fingerprint:candidate.fingerprint,bindings:rolloutContractBindings())
        await fixture.useRegistryContract(authFault:fault)
        let store = MemoryCredentialStore()
        let model = CircleConnectionModel(store:store,candidate:{ candidate },client:{ _,_ in fixture })
        await model.connect(endpoint:"https://example.invalid")
        #expect(store.value == nil && model.graph == nil)
        #expect(model.failure != nil)
        #expect(await fixture.registryBodies.isEmpty)
    }
}

@Test @MainActor func registryUpgradeKeepsExistingProfilePreferencesAndRequiresReadableRegistry() async throws {
    let previous = CircleDeviceCandidate(token: "fixture-legacy")
    let replacement = CircleDeviceCandidate(token: "fixture-registry")
    let registryBindings = rolloutContractBindings()
    var previousBindings = registryBindings
    previousBindings.circleDefinitions = nil
    let old = ConnectionFixture(fingerprint: previous.fingerprint, bindings: previousBindings)
    let new = ConnectionFixture(fingerprint: replacement.fingerprint, bindings: registryBindings)
    await new.approve(profile: "circle-editor-v2", revision: String(repeating: "c", count: 64))
    await new.useRegistryContract()
    let store = MemoryCredentialStore()
    let model = CircleConnectionModel(store: store, candidate: { replacement }, client: { _, token in
        token == previous.token ? old : new
    })
    store.value = StoredCircleConnection(endpoint: "https://example.invalid", token: previous.token,
        profile: .init(id: "circle-editor-v1", scopes: previousBindings.scopes),
        revision: String(repeating: "b", count: 64), bindings: previousBindings)
    await model.restore()
    let originalKey = try #require(model.connection?.preferenceKey)
    await new.failRegistryLaterPage()
    await model.upgradeRegistry()
    #expect(store.value?.profile.id == "circle-editor-v1")
    #expect(model.graph?.byID["p1"]?.name == "Person 1")
    #expect(await old.revocations == 0)

    let accepted = ConnectionFixture(fingerprint: replacement.fingerprint, bindings: registryBindings)
    await accepted.approve(profile: "circle-editor-v2", revision: String(repeating: "c", count: 64))
    await accepted.useRegistryContract()
    let updating = CircleConnectionModel(store: store, candidate: { replacement }, client: { _, token in
        token == previous.token ? old : accepted
    })
    await updating.restore()
    await updating.upgradeRegistry()
    #expect(updating.failure == nil)
    #expect(updating.connection?.profile.id == "circle-editor-v2")
    #expect(updating.connection?.preferenceKey == originalKey)
    #expect(updating.graph?.circleMetadata?.definitions.count == 3)
    #expect(await old.revocations == 1)
}
