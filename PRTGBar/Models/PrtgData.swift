import Foundation

// MARK: - Sensor Message Parsing

enum SensorMessage {
    /// Strips the "Acknowledged by <user> [<account>]: " lead-in, which PRTG writes in the account's language.
    static func text(_ raw: String, isAcknowledged: Bool) -> String {
        guard isAcknowledged else { return raw }
        if let range = raw.range(of: "]: ") {
            return String(raw[range.upperBound...])
        }
        if let range = raw.range(of: ": ", options: .backwards) {
            return String(raw[range.upperBound...])
        }
        return raw
    }
}

// MARK: - Sensor Status

enum SensorStatus: String, Codable, CaseIterable {
    case up
    case down
    case warning
    case paused
    case unusual
    case partialdown
    case unknown

    static let problemStatuses: Set<SensorStatus> = [.down, .partialdown, .warning, .unusual]

    var isDownClass: Bool { self == .down || self == .partialdown }
    var isWarningClass: Bool { self == .warning || self == .unusual }

    var notificationLabel: String {
        switch self {
        case .down: "Down"
        case .partialdown: "Partial Down"
        case .warning: "Warning"
        case .unusual: "Unusual"
        default: rawValue.capitalized
        }
    }

    var severity: Int {
        switch self {
        case .down: 0
        case .partialdown: 1
        case .warning: 2
        case .unusual: 2
        case .unknown: 4
        case .paused: 5
        case .up: 6
        }
    }
}

// MARK: - Status Summary

struct StatusSummary: Codable, Equatable {
    let up: Int
    let down: Int
    let warning: Int
    let paused: Int
    let unknown: Int
    /// Counted from sensors only; the API summary keeps unusual sensors in `unknown`.
    var unusual = 0

    enum CodingKeys: String, CodingKey {
        case up, down, warning, paused, unknown
    }

    var total: Int { up + down + warning + paused + unknown + unusual }
}

// MARK: - PRTG Object (API Response)

enum ObjectKind: String, Codable {
    case probedevice
    case group
    case device
    case sensor
}

struct ParentRef: Codable, Equatable {
    let id: Int
    let type: String
    let name: String
}

struct PrtgObject: Codable, Identifiable, Equatable {
    let id: Int
    let name: String
    let kind: ObjectKind
    let status: SensorStatus?
    let message: String?
    let parent: ParentRef?
    let tags: [String]?
    let active: Bool?
    let sensorStatusSummary: StatusSummary?
    let lastDown: Date?
    var lastValue: String?
    var isAcknowledged = false

    enum CodingKeys: String, CodingKey {
        case id, name, kind, status, message, parent, tags, active, lastDown, lastValue
        case sensorStatusSummary = "sensor_status_summary"
    }
}

struct PrtgObjectsResponse: Codable {
    let items: [PrtgObject]

    enum CodingKeys: String, CodingKey {
        case items
    }

    init(from decoder: Decoder) throws {
        // The API may return items at the top level as an array or inside an "items" key
        if let container = try? decoder.container(keyedBy: CodingKeys.self) {
            items = (try? container.decode([PrtgObject].self, forKey: .items)) ?? []
        } else {
            items = (try? decoder.singleValueContainer().decode([PrtgObject].self)) ?? []
        }
    }
}

// MARK: - Tree Node

final class TreeNode: Identifiable, Equatable, @unchecked Sendable {
    let id: Int
    let name: String
    let kind: ObjectKind
    let status: SensorStatus
    let message: String?
    let lastDown: Date?
    /// PRTG's formatted last reading, e.g. "8 msec".
    let lastValue: String?
    var children: [TreeNode]

    let isAcknowledged: Bool

    init(
        id: Int,
        name: String,
        kind: ObjectKind,
        status: SensorStatus,
        message: String? = nil,
        lastDown: Date? = nil,
        lastValue: String? = nil,
        isAcknowledged: Bool = false,
        children: [TreeNode] = []
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.status = status
        self.message = message
        self.lastDown = lastDown
        self.lastValue = lastValue
        self.isAcknowledged = isAcknowledged
        self.children = children
    }

    static func == (lhs: TreeNode, rhs: TreeNode) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Problem Item

struct ProblemItem: Identifiable {
    let id: Int
    let sensorName: String
    let status: SensorStatus
    let message: String?
    let deviceName: String
    let deviceId: Int
    let projectName: String
    /// Every group above the device, root first. Unlike `projectName` it does not depend on a probe.
    let groupPath: [String]
    let isAcknowledged: Bool
    let downSince: Date?

    var breadcrumb: String {
        if !projectName.isEmpty, !deviceName.isEmpty {
            return "\(projectName) › \(deviceName)"
        }
        return deviceName.isEmpty ? projectName : deviceName
    }

    static func collect(
        from nodes: [TreeNode], fallbackTimestamps: [Int: Date] = [:], projectLevel: Int = 1
    ) -> [ProblemItem] {
        var items: [ProblemItem] = []
        for node in nodes {
            walk(node, ancestors: [], fallbackTimestamps: fallbackTimestamps, projectLevel: projectLevel, into: &items)
        }
        return items.sorted { a, b in
            // Primary: severity (lower = more critical)
            if a.status.severity != b.status.severity {
                return a.status.severity < b.status.severity
            }
            // Secondary: downSince date (newest first)
            switch (a.downSince, b.downSince) {
            case (let da?, let db?): return da > db
            case (_?, nil):          return true
            case (nil, _?):          return false
            case (nil, nil):         return a.sensorName < b.sensorName
            }
        }
    }

    private static func walk(
        _ node: TreeNode,
        ancestors: [TreeNode],
        fallbackTimestamps: [Int: Date],
        projectLevel: Int,
        into items: inout [ProblemItem]
    ) {
        if node.kind == .sensor, node.status != .up, node.status != .paused {
            let device = ancestors.last { $0.kind == .device }
            items.append(ProblemItem(
                id: node.id,
                sensorName: node.name,
                status: node.status,
                message: node.message,
                deviceName: device?.name ?? "",
                deviceId: device?.id ?? 0,
                projectName: ProjectBuilder.projectName(ancestors: ancestors, level: projectLevel),
                groupPath: ancestors.filter { $0.kind == .group }.map(\.name),
                isAcknowledged: node.isAcknowledged,
                downSince: node.lastDown ?? fallbackTimestamps[node.id]
            ))
        }
        for child in node.children {
            walk(
                child, ancestors: ancestors + [node], fallbackTimestamps: fallbackTimestamps,
                projectLevel: projectLevel, into: &items
            )
        }
    }
}

// MARK: - Tree Building

enum TreeBuilder {
    static func buildTree(from objects: [PrtgObject]) -> [TreeNode] {
        var seenIds = Set<Int>()
        let objects = objects.filter { seenIds.insert($0.id).inserted }
        let nodes = objects.map { obj in
            TreeNode(
                id: obj.id,
                name: obj.name,
                kind: obj.kind,
                status: obj.status ?? .unknown,
                message: obj.message,
                lastDown: obj.lastDown,
                lastValue: obj.lastValue,
                isAcknowledged: obj.isAcknowledged
            )
        }

        let nodeMap = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })

        var roots: [TreeNode] = []

        for (index, obj) in objects.enumerated() {
            let node = nodes[index]
            if let parentId = obj.parent?.id, let parentNode = nodeMap[parentId] {
                parentNode.children.append(node)
            } else {
                roots.append(node)
            }
        }

        sortChildren(roots)
        return roots
    }

    private static func sortChildren(_ nodes: [TreeNode]) {
        for node in nodes {
            node.children.sort { a, b in
                if a.kind != b.kind {
                    return kindOrder(a.kind) < kindOrder(b.kind)
                }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
            sortChildren(node.children)
        }
    }

    private static func kindOrder(_ kind: ObjectKind) -> Int {
        switch kind {
        case .probedevice: 0
        case .group: 1
        case .device: 2
        case .sensor: 3
        }
    }
}
