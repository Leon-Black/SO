import Foundation

struct SonosSpeaker: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let name: String
    let host: String
    let port: Int

    init(id: String, name: String, host: String, port: Int = 1400) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
    }

    var baseURL: URL? {
        URL(string: "http://\(host):\(port)")
    }

    var rinconID: String {
        if id.hasPrefix("uuid:") {
            return String(id.dropFirst("uuid:".count))
        }
        return id
    }
}
