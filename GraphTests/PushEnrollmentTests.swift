import Foundation
import Testing
@testable import CircleGraph

@Test func pushLinksOnlyAcceptTheConfiguredService() throws {
    let code = String(repeating: "a", count: 64)
    let link = "circle-push://enroll/#" + code
    let host = "alerts.example.org"
    #expect(PushEnrollment(URL(string: link)!, host: host)?.code == code)
    for bad in ["circle-push://other/#" + code, link + "a", "circle-push://enroll/?x=1#" + code,
                "circle-push://enroll/#bad", "circle-push://other@enroll/#" + code] {
        #expect(PushEnrollment(URL(string: bad)!, host: host) == nil)
    }
    #expect(PushEnrollment(URL(string: link)!, host: "") == nil)
    #expect(PushEnrollment(URL(string: link)!, host: "wrong@example.org") == nil)
}
