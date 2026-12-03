import Foundation

enum PrtgClientError: LocalizedError {
    case invalidURL
    case unauthorized
    case serverError(Int)
    case serverMessage(Int, String)
    case networkError(Error)
    case decodingError(Error)
    case untrustedCertificate(fingerprint: String, changed: Bool)
    case readOnly
    case partiallyAcknowledged(failed: Int, total: Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Invalid server URL"
        case .unauthorized: "Invalid API key or insufficient permissions"
        case .serverError(let code): "Server returned error \(code)"
        case .serverMessage(let code, let message): "Server returned error \(code): \(message)"
        case .networkError(let error): "Network error: \(error.localizedDescription)"
        case .decodingError(let error): "Failed to parse response: \(error.localizedDescription)"
        case .untrustedCertificate(let fingerprint, let changed):
            (changed ? "The server certificate changed" : "The server certificate is not trusted")
                + " (SHA-256 \(CertificateFingerprint.display(fingerprint))). Review it in Settings, Server."
        case .readOnly: "This API key is read-only or lacks permission for this action."
        case .partiallyAcknowledged(let failed, let total): "\(failed) of \(total) sensors could not be acknowledged."
        }
    }
}

// MARK: - V1 API Response Types

private struct DynamicKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { self.intValue = intValue; self.stringValue = "\(intValue)" }
}

private struct V1TableResponse: Decodable {
    let items: [V1Row]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicKey.self)
        for key in ["sensors", "devices", "groups", "probenode"] {
            if let k = DynamicKey(stringValue: key),
               let rows = try? container.decode([V1Row].self, forKey: k) {
                items = rows
                return
            }
        }
        items = []
    }
}

private struct V1Row: Decodable {
    let objid: Int
    let name: String
    let statusRaw: Int?
    let messageRaw: String?
    let parentid: Int?
    let tags: String?
    let activeRaw: Int?
    let upsensRaw: Int?
    let downsensRaw: Int?
    let warnsensRaw: Int?
    let pausedsensRaw: Int?
    let unusualsensRaw: Int?
    let lastdownRaw: Double?
    let lastupRaw: Double?
    let downtimesinceRaw: Int?
    let lastvalue: String?

    enum CodingKeys: String, CodingKey {
        case objid, name, parentid, tags, lastvalue
        case statusRaw = "status_raw"
        case messageRaw = "message_raw"
        case activeRaw = "active_raw"
        case upsensRaw = "upsens_raw"
        case downsensRaw = "downsens_raw"
        case warnsensRaw = "warnsens_raw"
        case pausedsensRaw = "pausedsens_raw"
        case unusualsensRaw = "unusualsens_raw"
        case lastdownRaw = "lastdown_raw"
        case lastupRaw = "lastup_raw"
        case downtimesinceRaw = "downtimesince_raw"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        objid = try c.decode(Int.self, forKey: .objid)
        name = try c.decode(String.self, forKey: .name)
        statusRaw = try c.decodeIfPresent(Int.self, forKey: .statusRaw)
        messageRaw = try c.decodeIfPresent(String.self, forKey: .messageRaw)
        parentid = try c.decodeIfPresent(Int.self, forKey: .parentid)
        tags = try c.decodeIfPresent(String.self, forKey: .tags)
        activeRaw = try c.decodeIfPresent(Int.self, forKey: .activeRaw)
        upsensRaw = try c.decodeIfPresent(Int.self, forKey: .upsensRaw)
        downsensRaw = try c.decodeIfPresent(Int.self, forKey: .downsensRaw)
        warnsensRaw = try c.decodeIfPresent(Int.self, forKey: .warnsensRaw)
        pausedsensRaw = try c.decodeIfPresent(Int.self, forKey: .pausedsensRaw)
        unusualsensRaw = try c.decodeIfPresent(Int.self, forKey: .unusualsensRaw)
        lastvalue = try? c.decodeIfPresent(String.self, forKey: .lastvalue)
        downtimesinceRaw = Self.decodeLenient(c, .downtimesinceRaw)
        lastdownRaw = Self.decodeLenient(c, .lastdownRaw)
        lastupRaw = Self.decodeLenient(c, .lastupRaw)
    }

    // PRTG sends these as a number, a string, or not at all, depending on sensor state
    private static func decodeLenient<T: Decodable & LosslessStringConvertible>(
        _ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys
    ) -> T? {
        if let val = try? c.decodeIfPresent(T.self, forKey: key) { return val }
        if let str = try? c.decodeIfPresent(String.self, forKey: key) { return T(str) }
        return nil
    }
}

// MARK: - Client

enum PrtgClient {
    /// One session per request, so a connection accepted under one trust policy is never reused under another.
    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config)
    }

    // MARK: - Fetch Objects

    static func fetchObjects(
        serverURL: String, token: String, trust: TLSTrust = .system
    ) async throws -> [PrtgObject] {
        async let probes = fetchTable(
            serverURL: serverURL, token: token, content: "probenode", kind: .probedevice, trust: trust
        )
        async let groups = fetchTable(
            serverURL: serverURL, token: token, content: "groups", kind: .group, trust: trust
        )
        async let devices = fetchTable(
            serverURL: serverURL, token: token, content: "devices", kind: .device, trust: trust
        )
        async let sensors = fetchTable(
            serverURL: serverURL, token: token, content: "sensors", kind: .sensor, trust: trust
        )

        let filteredGroups = try await groups.filter { $0.parent != nil }
        return try await probes + filteredGroups + devices + sensors
    }

    // MARK: - Test Connection

    static func testConnection(serverURL: String, token: String, trust: TLSTrust = .system) async throws -> Bool {
        let url = try buildURL(
            serverURL: serverURL,
            path: "/api/table.json",
            token: token,
            queryItems: [
                URLQueryItem(name: "content", value: "sensors"),
                URLQueryItem(name: "columns", value: "objid"),
                URLQueryItem(name: "count", value: "1"),
            ]
        )

        _ = try await performRequest(url: url, token: token, trust: trust)
        return true
    }

    // MARK: - V1 Table Fetch

    private static func fetchTable(
        serverURL: String, token: String, content: String, kind: ObjectKind, trust: TLSTrust = .system
    ) async throws -> [PrtgObject] {
        let columns: String
        switch kind {
        case .sensor:
            columns = "objid,name,status,message,parentid,tags,active,lastdown,lastup,downtimesince,lastvalue"
        default:
            columns = "objid,name,status,parentid,tags,active,upsens,downsens,warnsens,pausedsens,unusualsens"
        }

        let url = try buildURL(
            serverURL: serverURL,
            path: "/api/table.json",
            token: token,
            queryItems: [
                URLQueryItem(name: "content", value: content),
                URLQueryItem(name: "columns", value: columns),
                URLQueryItem(name: "count", value: "*"),
            ]
        )

        let data = try await performRequest(url: url, token: token, trust: trust)
        return try decodeTable(data, kind: kind)
    }

    static func decodeTable(_ data: Data, kind: ObjectKind) throws -> [PrtgObject] {
        do {
            let response = try JSONDecoder().decode(V1TableResponse.self, from: data)
            return response.items.map { mapV1Row($0, kind: kind) }
        } catch {
            throw PrtgClientError.decodingError(error)
        }
    }

    // MARK: - V1 → PrtgObject Mapping

    private static func mapV1Row(_ row: V1Row, kind: ObjectKind) -> PrtgObject {
        let status = mapV1Status(row.statusRaw)

        let parent: ParentRef? = if let pid = row.parentid, pid > 0 {
            ParentRef(id: pid, type: "", name: "")
        } else {
            nil
        }

        let tags: [String]? = row.tags?.split(separator: " ").map(String.init)
        let active = row.activeRaw.map { $0 != 0 }

        let summary: StatusSummary? = if kind != .sensor {
            StatusSummary(
                up: row.upsensRaw ?? 0,
                down: row.downsensRaw ?? 0,
                warning: row.warnsensRaw ?? 0,
                paused: row.pausedsensRaw ?? 0,
                unknown: row.unusualsensRaw ?? 0
            )
        } else {
            nil
        }

        let lastDown = kind == .sensor ? problemSince(row, status: status) : nil

        return PrtgObject(
            id: row.objid,
            name: row.name,
            kind: kind,
            status: status,
            message: row.messageRaw,
            parent: parent,
            tags: tags,
            active: active,
            sensorStatusSummary: summary,
            lastDown: lastDown,
            lastValue: kind == .sensor ? row.lastvalue : nil
        )
    }

    /// A warning begins after whichever came last, the last OK scan or an outage it followed directly.
    private static func problemSince(_ row: V1Row, status: SensorStatus) -> Date? {
        if status.isDownClass {
            if let seconds = row.downtimesinceRaw, seconds > 0 { return Date(timeIntervalSinceNow: -Double(seconds)) }
            return oleDate(row.lastdownRaw)
        }
        guard status.isWarningClass, let lastUp = oleDate(row.lastupRaw) else { return nil }
        if let lastDown = oleDate(row.lastdownRaw), lastDown > lastUp { return lastDown }
        return lastUp
    }

    private static func oleDate(_ ole: Double?) -> Date? {
        guard let ole, ole > 25569.0 else { return nil }
        return Date(timeIntervalSince1970: (ole - 25569.0) * 86400.0)
    }

    private static func mapV1Status(_ raw: Int?) -> SensorStatus {
        switch raw {
        case 3: .up
        case 5, 13: .down
        case 4: .warning
        case 7, 8, 9, 12: .paused
        case 10: .unusual
        case 14: .partialdown
        default: .unknown
        }
    }

    // MARK: - URL Building

    static func buildURL(
        serverURL: String,
        path: String,
        token: String,
        queryItems: [URLQueryItem] = []
    ) throws -> URL {
        guard let address = ServerAddress(serverURL),
              let url = address.url(path: path, queryItems: queryItems + [URLQueryItem(name: "apitoken", value: token)])
        else {
            throw PrtgClientError.invalidURL
        }
        return url
    }

    // MARK: - Certificate Probe

    /// The fingerprint of the certificate the server presents, or nil for plain HTTP or an unreachable server.
    static func serverCertificateFingerprint(serverURL: String) async -> String? {
        guard let url = ServerAddress(serverURL)?.url(path: "/"), url.scheme == "https" else { return nil }
        let delegate = TLSTrustDelegate(trust: .probe)
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }
        _ = try? await session.data(for: URLRequest(url: url), delegate: delegate)
        return delegate.observedFingerprint
    }

    // MARK: - Request

    static func performRequest(url: URL, token: String, trust: TLSTrust = .system) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse

        let delegate = TLSTrustDelegate(trust: trust)
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }
        do {
            (data, response) = try await session.data(for: request, delegate: delegate)
        } catch {
            if let fingerprint = delegate.rejectedFingerprint {
                throw PrtgClientError.untrustedCertificate(fingerprint: fingerprint, changed: { if case .pinned = trust { true } else { false } }())
            }
            throw PrtgClientError.networkError(error)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw PrtgClientError.networkError(
                NSError(domain: "PRTGBar", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid response"])
            )
        }

        switch httpResponse.statusCode {
        case 200...299:
            return data
        case 401, 403:
            throw PrtgClientError.unauthorized
        default:
            if let message = errorMessage(from: data, token: token) {
                throw PrtgClientError.serverMessage(httpResponse.statusCode, message)
            }
            throw PrtgClientError.serverError(httpResponse.statusCode)
        }
    }

    /// PRTG explains rejected calls in the body, as `<error>` in XML or `errormessage` in JSON.
    static func errorMessage(from data: Data, token: String) -> String? {
        let raw: String?
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            raw = json["errormessage"] as? String
        } else if let body = String(data: data, encoding: .utf8),
                  let start = body.range(of: "<error>"),
                  let end = body.range(of: "</error>", range: start.upperBound..<body.endIndex) {
            raw = String(body[start.upperBound..<end.lowerBound])
        } else {
            raw = nil
        }
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        // An error page that echoes the request URL would otherwise show the API key in the menu.
        if !token.isEmpty { text = text.replacingOccurrences(of: token, with: "…") }
        return String(text.prefix(200))
    }
}
