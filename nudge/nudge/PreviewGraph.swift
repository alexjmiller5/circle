import Foundation
import ImageIO

// Synthetic identities only. This fixture is reachable only from explicit development entry points.
enum PreviewGraph {
    static let graph: SocialGraph = {
        // Public city names so the map can place synthetic people.
        let cities = [("Lisbon", "Portugal"), ("Chicago", "United States"), ("Osaka", "Japan")]
        let people = (0...16).map { i in
            let base = cities[i % 3], past = cities[(i + 1) % 3]
            return GraphPerson(id: String(format: "person-%02d", i), name: i == 0 ? "You" : "Person \(i)",
                               circles: ["Circle \(i == 0 ? 1 : (i - 1) / 4 + 1)"],
                               baseCity: i == 16 ? nil : base.0, baseCountry: i == 16 ? nil : base.1,
                               currentCity: i % 3 == 0 ? nil : cities[i % 2].0,
                               residences: i == 16 ? nil : [GraphResidence(city: base.0, country: base.1, start: "2021", end: nil),
                                                            GraphResidence(city: past.0, country: past.1, start: "2015", end: "2021")],
                               // Most synthetic people have a generated portrait; the rest show initials.
                               photos: i % 4 == 3 ? nil : [GraphPhoto(platform: "instagram", key: String(format: "preview/%02d.png", i),
                                                                      sha256: nil, fetchedAt: "2026-01-01", updatedAt: nil)])
        }
        let relations = (1...15).map { i in
            GraphRelation(personID: people[i].id, relatedID: people[(i - 1) / 3].id, kind: "met_through")
        } + [GraphRelation(personID: "person-04", relatedID: "person-08", kind: "introduced", introducerID: "person-00"),
             GraphRelation(personID: "person-05", relatedID: "person-09", kind: "introduced", introducerID: "person-02"),
             GraphRelation(personID: "person-06", relatedID: "person-10", kind: "knows"),
             GraphRelation(personID: "person-00", relatedID: "person-03", kind: "mother"),
             GraphRelation(personID: "person-03", relatedID: "person-00", kind: "mothers_child")]
        return SocialGraph(people: people, relations: relations, selfID: people[0].id)
    }()

    /// Generated portraits served without a network, only to the explicit preview.
    static let photos = CirclePhotoLoader(client: PortraitServer(), prefixes: ["preview/"], cache: nil)

    private struct PortraitServer: CircleHTTPClient {
        func request(path: String, method: String, body: Data?, maxBytes: Int) async throws -> CircleHTTPReply {
            let seed = Double(path.filter(\.isNumber).suffix(2)).map { $0 } ?? 0
            let size = 160, context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let hue = seed.truncatingRemainder(dividingBy: 7) / 7
            context.setFillColor(CGColor(red: 0.35 + hue * 0.5, green: 0.55 - hue * 0.3, blue: 0.85 - hue * 0.4, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
            context.fillEllipse(in: CGRect(x: 52, y: 78, width: 56, height: 56))
            context.fillEllipse(in: CGRect(x: 24, y: -40, width: 112, height: 108))
            let data = NSMutableData()
            guard let image = context.makeImage(),
                  let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
                return CircleHTTPReply(status: 503, data: Data())
            }
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
            return CircleHTTPReply(status: 200, data: data as Data)
        }
    }
}
