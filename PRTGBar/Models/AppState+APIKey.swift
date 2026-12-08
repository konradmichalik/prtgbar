import Foundation

extension AppState {
    private static let keychainAccount = "api-key"

    /// The only place that reads the Keychain with a dialog, run by the user's click. Denying the dialog keeps
    /// the locked state, and the silent getter never asks again. The lock also stays after the Keychain was
    /// unlocked elsewhere, so this click is what starts polling.
    func unlockKeychain() {
        let stored: String
        do {
            stored = try KeychainService.read(account: Self.keychainAccount) ?? ""
        } catch {
            return
        }
        cachedAPIKey = stored
        keychainLocked = false
        KeychainBinding.rebindIfNeeded(stored, account: Self.keychainAccount) {
            try KeychainService.save($0, account: Self.keychainAccount, previous: $0)
        }
        startPolling()
    }

    var apiKey: String {
        get {
            if let cachedAPIKey { return cachedAPIKey }
            // Never shows a dialog, so a launch or a poll cannot interrupt the user. A key that needs the user
            // leaves the app locked until they click unlock. Other failures are not cached and are retried.
            do {
                let stored = try KeychainService.read(account: Self.keychainAccount, allowingPrompt: false) ?? ""
                cachedAPIKey = stored
                return stored
            } catch {
                if (error as? KeychainError)?.requiresUser == true { keychainLocked = true }
                return ""
            }
        }
        set {
            cachedAPIKey = newValue
            keychainLocked = false
            do {
                if newValue.isEmpty {
                    try KeychainService.delete(account: Self.keychainAccount)
                } else {
                    try KeychainService.save(newValue, account: Self.keychainAccount)
                    KeychainBinding.recordBound()
                }
                keychainError = nil
            } catch {
                keychainError = "The API key could not be saved to the Keychain: \(error.localizedDescription)"
            }
            objectWillChange.send()
        }
    }
}
