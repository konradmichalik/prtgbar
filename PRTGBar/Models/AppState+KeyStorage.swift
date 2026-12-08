import Foundation

extension AppState {
    var usesSecurityTool: Bool { KeyBackend.selected().isSecurityTool }

    /// Moves the key to the other backend, then flips the setting. A failure leaves the setting and the key as they were.
    func setUsesSecurityTool(_ enabled: Bool) {
        guard enabled != usesSecurityTool else { return }
        let destination: KeyBackend = enabled ? .securityTool : .keychain
        let wasLocked = keychainLocked
        do {
            try KeyBackend.move(from: KeyBackend.selected(), to: destination, knownKey: cachedAPIKey)
            UserDefaults.standard.set(enabled, forKey: KeyBackend.settingKey)
            keychainLocked = false
            keychainError = nil
            if wasLocked { startPolling() }
        } catch {
            keychainError = "The API key could not be moved: \(error.localizedDescription)"
        }
        objectWillChange.send()
    }
}
