import CryptoKit
import Foundation
import Security

/// Which server certificates a request accepts. Certificates the system trusts always pass.
enum TLSTrust: Equatable, Sendable {
    case system
    /// Also accepts the one certificate with this SHA-256 fingerprint (uppercase hex, no separators).
    case pinned(String)
    /// Accepts any certificate and records its fingerprint. Only used to pin an existing setup once.
    case probe
}

enum CertificateFingerprint {
    static func of(_ certificate: SecCertificate) -> String {
        SHA256.hash(data: SecCertificateCopyData(certificate) as Data)
            .map { String(format: "%02X", $0) }
            .joined()
    }

    /// `AB:CD:EF`, the way browsers and `openssl` show it.
    static func display(_ fingerprint: String) -> String {
        stride(from: 0, to: fingerprint.count, by: 2).map { index in
            let start = fingerprint.index(fingerprint.startIndex, offsetBy: index)
            let end = fingerprint.index(start, offsetBy: 2, limitedBy: fingerprint.endIndex) ?? fingerprint.endIndex
            return String(fingerprint[start..<end])
        }.joined(separator: ":")
    }
}

/// Decides server trust challenges per request and remembers the certificate it saw.
final class TLSTrustDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    enum Decision: Equatable {
        case systemDefault, accept, reject
    }

    private let trust: TLSTrust
    private let lock = NSLock()
    private var observed: String?
    private var rejected: String?

    init(trust: TLSTrust) {
        self.trust = trust
    }

    var observedFingerprint: String? { lock.withLock { observed } }
    var rejectedFingerprint: String? { lock.withLock { rejected } }

    static func decision(trust: TLSTrust, systemTrusted: Bool, fingerprint: String) -> Decision {
        switch trust {
        case .probe: .accept
        case .pinned(let pinned): systemTrusted ? .systemDefault : (fingerprint == pinned ? .accept : .reject)
        case .system: systemTrusted ? .systemDefault : .reject
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = challenge.protectionSpace.serverTrust,
              let leaf = (SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate])?.first else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let fingerprint = CertificateFingerprint.of(leaf)
        lock.withLock { observed = fingerprint }
        let systemTrusted = SecTrustEvaluateWithError(serverTrust, nil)
        switch Self.decision(trust: trust, systemTrusted: systemTrusted, fingerprint: fingerprint) {
        case .systemDefault:
            completionHandler(.performDefaultHandling, nil)
        case .accept:
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        case .reject:
            lock.withLock { rejected = fingerprint }
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}
