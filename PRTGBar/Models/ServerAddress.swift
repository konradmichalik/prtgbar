import Foundation

/// A PRTG server address as typed by the user, with scheme and port made explicit.
struct ServerAddress: Equatable {
    let scheme: String
    let host: String
    let port: Int?

    init?(_ input: String) {
        let trimmed = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed.contains("://") ? trimmed : "https://\(trimmed)"),
              let host = components.host, !host.isEmpty else { return nil }
        scheme = (components.scheme ?? "https").lowercased()
        self.host = host.lowercased()
        port = components.port
    }

    /// Identifies the server independent of how the address was typed.
    var key: String {
        "\(scheme)://\(host)\(port.map { ":\($0)" } ?? "")"
    }

    /// Whether two typed addresses point at the same server, so a cosmetic edit keeps history and alert state.
    static func areSame(_ lhs: String, _ rhs: String) -> Bool {
        guard let left = ServerAddress(lhs), let right = ServerAddress(rhs) else { return lhs == rhs }
        return left.key == right.key
    }

    func url(path: String, queryItems: [URLQueryItem]? = nil, includePort: Bool = true) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = includePort ? port : nil
        components.path = path
        components.queryItems = queryItems
        return components.url
    }
}
