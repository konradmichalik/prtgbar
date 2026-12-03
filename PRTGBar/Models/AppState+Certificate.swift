import Foundation

extension AppState {
    /// Pinning only applies when the user allows self-signed certificates and has confirmed a fingerprint.
    var tlsTrust: TLSTrust {
        guard acceptSelfSignedCerts, !pinnedCertificate.isEmpty else { return .system }
        return .pinned(pinnedCertificate)
    }

    func trustCertificate(_ fingerprint: String) {
        pinnedCertificate = fingerprint
        untrustedFingerprint = nil
    }

    func forgetCertificate() {
        pinnedCertificate = ""
        untrustedFingerprint = nil
    }

    /// Keeps the rejected fingerprint so Settings can offer it for review, whichever request hit it.
    func noteCertificateError(_ error: Error) {
        if case PrtgClientError.untrustedCertificate(let fingerprint, _) = error {
            untrustedFingerprint = fingerprint
        }
    }

    /// Installs that accepted any certificate before pinning existed keep working: a poll pins what the server presents.
    /// The flag stays until that succeeded, so an unreachable server at launch does not lose the migration.
    func pinLegacyCertificateIfNeeded() async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: SettingsMigration.pinOnNextPollKey) else { return }
        let probedServer = serverURL
        guard acceptSelfSignedCerts, pinnedCertificate.isEmpty,
              let fingerprint = await PrtgClient.serverCertificateFingerprint(serverURL: probedServer),
              ServerAddress.areSame(probedServer, serverURL), pinnedCertificate.isEmpty else { return }
        pinnedCertificate = fingerprint
        defaults.removeObject(forKey: SettingsMigration.pinOnNextPollKey)
    }
}
