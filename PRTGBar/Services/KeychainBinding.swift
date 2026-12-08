import Foundation

/// Releases are ad-hoc signed, so the Keychain item stays bound to the build that wrote it. After an update a
/// plain "Allow" keeps asking on every launch, until the item is written again by the running build.
enum KeychainBinding {
    private static let versionKey = "keychainBoundVersion"

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    private static func needsRebind(defaults: UserDefaults, currentVersion: String) -> Bool {
        defaults.string(forKey: versionKey) != currentVersion
    }

    static func recordBound(defaults: UserDefaults = .standard, version: String = currentVersion) {
        defaults.set(version, forKey: versionKey)
    }

    /// Writes the value just read back, so the item belongs to this build. A failure is retried on the next launch.
    static func rebindIfNeeded(
        _ value: String,
        account: String,
        defaults: UserDefaults = .standard,
        version: String = currentVersion,
        save: (String) throws -> Void
    ) {
        guard !value.isEmpty, needsRebind(defaults: defaults, currentVersion: version) else { return }
        guard (try? save(value)) != nil else { return }
        recordBound(defaults: defaults, version: version)
    }
}
