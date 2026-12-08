import Foundation
import Security

struct KeychainError: LocalizedError {
    let status: OSStatus

    var errorDescription: String? {
        SecCopyErrorMessageString(status, nil) as String? ?? "Keychain status \(status)"
    }
}

enum KeychainService {
    private static let service = "com.konradmichalik.prtgbar"

    /// `previous` is the value the caller has already read, so no second read (and no second prompt) is needed.
    static func save(_ value: String, account: String, previous: String? = nil) throws {
        let previous = previous ?? (try? read(account: account))

        // Delete first so a fresh ACL is created with the current code signature. After an update,
        // KeychainBinding calls this once, which is what stops the prompts on ad-hoc re-signed builds.
        try delete(account: account)

        let status = add(value, account: account)
        guard status == errSecSuccess else {
            if let previous { _ = add(previous, account: account) }
            throw KeychainError(status: status)
        }
    }

    /// Returns nil when no item exists and throws for any other failure, so callers can tell the two apart.
    static func read(account: String) throws -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func delete(account: String) throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    private static func add(_ value: String, account: String) -> OSStatus {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecValueData: Data(value.utf8)
        ]
        return SecItemAdd(query as CFDictionary, nil)
    }
}
