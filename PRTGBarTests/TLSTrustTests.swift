import XCTest
@testable import PRTGBar

final class TLSTrustTests: XCTestCase {

    private func decision(_ trust: TLSTrust, systemTrusted: Bool, fingerprint: String = "AA") -> TLSTrustDelegate.Decision {
        TLSTrustDelegate.decision(trust: trust, systemTrusted: systemTrusted, fingerprint: fingerprint)
    }

    func testSystemTrustedCertificatesAlwaysPass() {
        XCTAssertEqual(decision(.system, systemTrusted: true), .systemDefault)
        XCTAssertEqual(decision(.pinned("BB"), systemTrusted: true), .systemDefault)
    }

    func testUntrustedCertificateIsRejectedWithoutAPin() {
        XCTAssertEqual(decision(.system, systemTrusted: false), .reject)
    }

    func testPinnedCertificateIsAcceptedOnlyOnAnExactMatch() {
        XCTAssertEqual(decision(.pinned("AA"), systemTrusted: false), .accept)
        XCTAssertEqual(decision(.pinned("BB"), systemTrusted: false), .reject)
    }

    func testProbeAcceptsAnything() {
        XCTAssertEqual(decision(.probe, systemTrusted: false), .accept)
    }

    func testFingerprintDisplayGroupsBytes() {
        XCTAssertEqual(CertificateFingerprint.display("AB01CD"), "AB:01:CD")
        XCTAssertEqual(CertificateFingerprint.display(""), "")
    }

    func testChangedCertificateErrorNamesTheFingerprint() {
        let error = PrtgClientError.untrustedCertificate(fingerprint: "AB01", changed: true)
        XCTAssertTrue(error.localizedDescription.contains("changed"))
        XCTAssertTrue(error.localizedDescription.contains("AB:01"))
    }
}
