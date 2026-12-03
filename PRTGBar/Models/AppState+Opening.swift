import AppKit

extension AppState {
    func findNode(id: Int) -> TreeNode? {
        var stack = treeNodes
        while let node = stack.popLast() {
            if node.id == id { return node }
            stack.append(contentsOf: node.children)
        }
        return nil
    }

    func open(objectId: Int) {
        let page = switch findNode(id: objectId)?.kind {
        case .device: "/device.htm"
        case .group: "/group.htm"
        case .probedevice: "/probenode.htm"
        case .sensor, nil: "/sensor.htm"
        }
        open(path: page, objectId: objectId)
    }

    func open(path: String, objectId: Int?) {
        let server = DemoData.isEnabled ? DemoData.serverURL : serverURL
        // The web UI listens on the default HTTPS port even when the API uses another one.
        guard let url = ServerAddress(server)?.url(
            path: path, queryItems: objectId.map { [URLQueryItem(name: "id", value: "\($0)")] }, includePort: false
        ) else { return }
        NSWorkspace.shared.open(url)
    }
}
