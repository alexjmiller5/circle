import Foundation

struct PushEnrollment {
    let code: String
    let server: URL

    init?(_ link: URL, host: String) {
        guard let code = link.fragment,
              code.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
              link.absoluteString == "circle-push://enroll/#" + code,
              host.range(of: "^[a-z0-9.-]+$", options: .regularExpression) != nil,
              let server = URL(string: "https://" + host), server.host == host else { return nil }
        self.code = code
        self.server = server
    }
}
