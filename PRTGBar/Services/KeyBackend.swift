import Foundation

/// Where the API key lives. The two backends use different accounts on purpose: the tool's item must be created
/// by the tool to trust it, and an update of the app's own item would keep the app's access control.
struct KeyBackend {
    static let settingKey = "storeKeyViaSecurityTool"
    static let keychainAccount = "api-key"
    static let securityToolAccount = "api-key-security-tool"

    let isSecurityTool: Bool
    let read: (_ allowingPrompt: Bool) throws -> String?
    let save: (String) throws -> Void
    let delete: () throws -> Void

    static var keychain: KeyBackend {
        KeyBackend(
            isSecurityTool: false,
            read: { try KeychainService.read(account: keychainAccount, allowingPrompt: $0) },
            save: { try KeychainService.save($0, account: keychainAccount) },
            delete: { try KeychainService.delete(account: keychainAccount) }
        )
    }

    static var securityTool: KeyBackend {
        KeyBackend(
            isSecurityTool: true,
            // The tool asks for the login keychain itself when it is locked, so `allowingPrompt` has no effect here.
            read: { _ in try SecurityTool.read(service: KeychainService.service, account: securityToolAccount) },
            save: { try SecurityTool.save($0, service: KeychainService.service, account: securityToolAccount) },
            delete: { try SecurityTool.delete(service: KeychainService.service, account: securityToolAccount) }
        )
    }

    static func selected(defaults: UserDefaults = .standard) -> KeyBackend {
        defaults.bool(forKey: settingKey) ? securityTool : keychain
    }

    /// The source is deleted only after the destination holds the key, so a failure never loses it. `knownKey` is
    /// the key the app holds in memory, which a failed earlier save may have left out of the source. Without any
    /// key, a stale copy in the destination is removed so it cannot come back later.
    static func move(from source: KeyBackend, to destination: KeyBackend, knownKey: String? = nil) throws {
        let value = try knownKey.flatMap { $0.isEmpty ? nil : $0 } ?? source.read(true)
        guard let value, !value.isEmpty else { return try destination.delete() }
        try destination.save(value)
        do {
            try source.delete()
        } catch {
            try? destination.delete()
            throw error
        }
    }
}
