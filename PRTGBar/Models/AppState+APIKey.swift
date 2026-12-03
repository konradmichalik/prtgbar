import Foundation

extension AppState {
    var apiKey: String {
        get {
            if let cachedAPIKey { return cachedAPIKey }
            // A failed read is not cached, so the key comes back once the Keychain is readable again.
            do {
                let stored = try KeychainService.read(account: "api-key") ?? ""
                cachedAPIKey = stored
                return stored
            } catch {
                return ""
            }
        }
        set {
            cachedAPIKey = newValue
            do {
                if newValue.isEmpty {
                    try KeychainService.delete(account: "api-key")
                } else {
                    try KeychainService.save(newValue, account: "api-key")
                }
                keychainError = nil
            } catch {
                keychainError = "The API key could not be saved to the Keychain: \(error.localizedDescription)"
            }
            objectWillChange.send()
        }
    }
}
