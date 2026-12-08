import Foundation

extension AppState {
    /// The only place that reads the key with a dialog, run by the user's click. Denying the dialog keeps the
    /// locked state, and the silent getter never asks again. The lock also stays after the Keychain was
    /// unlocked elsewhere, so this click is what starts polling.
    func unlockKeychain() {
        let backend = KeyBackend.selected()
        let stored: String
        do {
            stored = try backend.read(true) ?? ""
        } catch {
            return
        }
        cachedAPIKey = stored
        keychainLocked = false
        if !backend.isSecurityTool {
            KeychainBinding.rebindIfNeeded(stored, account: KeyBackend.keychainAccount) {
                try KeychainService.save($0, account: KeyBackend.keychainAccount, previous: $0)
            }
        }
        startPolling()
    }

    var apiKey: String {
        get {
            if let cachedAPIKey { return cachedAPIKey }
            // Locked until the user unlocks, so a slow read of the security tool is not repeated on every access.
            if keychainLocked { return "" }
            // Never shows a dialog, so a launch or a poll cannot interrupt the user. A key that needs the user
            // leaves the app locked until they click unlock. Other failures are not cached and are retried.
            do {
                let stored = try KeyBackend.selected().read(false) ?? ""
                cachedAPIKey = stored
                return stored
            } catch {
                if (error as? KeychainError)?.requiresUser == true || error is SecurityToolError { keychainLocked = true }
                return ""
            }
        }
        set {
            cachedAPIKey = newValue
            keychainLocked = false
            let backend = KeyBackend.selected()
            do {
                if newValue.isEmpty {
                    try backend.delete()
                } else {
                    try backend.save(newValue)
                    if !backend.isSecurityTool { KeychainBinding.recordBound() }
                }
                keychainError = nil
            } catch {
                keychainError = "The API key could not be saved: \(error.localizedDescription)"
            }
            objectWillChange.send()
        }
    }
}
