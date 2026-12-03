import Foundation

enum SettingsMigration {
    static let version = 3
    static let allowedIntervals: [Double] = [30, 60, 120, 300]
    static let pinOnNextPollKey = "pinCertificateOnNextPoll"

    static func run(_ defaults: UserDefaults) {
        let stored = defaults.integer(forKey: "settingsVersion")
        guard stored < version else { return }
        if stored < 2 { migrateToV2(defaults) }
        if stored < 3 { migrateToV3(defaults) }
        defaults.set(version, forKey: "settingsVersion")
    }

    private static func migrateToV2(_ defaults: UserDefaults) {
        // The removed master toggle must not turn alerts back on for someone who had them off.
        if defaults.object(forKey: "notifyOnStatusChange") as? Bool == false {
            for key in ["notifyOnDown", "notifyOnWarning", "notifyOnRecovery"] {
                defaults.set(false, forKey: key)
            }
        }
        if let interval = defaults.object(forKey: "refreshInterval") as? Double {
            defaults.set(snapped(interval), forKey: "refreshInterval")
        }
        for key in ["notifyOnStatusChange", "showAllProbes", "showAcknowledged"] {
            defaults.removeObject(forKey: key)
        }
    }

    /// Self-signed certificates used to be accepted by default. Existing setups keep that choice and get pinned on the next poll.
    private static func migrateToV3(_ defaults: UserDefaults) {
        guard !(defaults.string(forKey: "serverURL") ?? "").isEmpty else { return }
        if defaults.object(forKey: "acceptSelfSignedCerts") == nil {
            defaults.set(true, forKey: "acceptSelfSignedCerts")
        }
        if defaults.bool(forKey: "acceptSelfSignedCerts") {
            defaults.set(true, forKey: pinOnNextPollKey)
        }
    }

    static func snapped(_ interval: Double) -> Double {
        allowedIntervals.min { abs($0 - interval) < abs($1 - interval) } ?? 60
    }
}
