import XCTest
@testable import PRTGBar

final class KeychainRebindTests: XCTestCase {
    private struct SaveFailed: Error {}

    private var defaults: UserDefaults!
    private let suite = "KeychainRebindTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func rebind(_ value: String = "key", version: String, save: (String) throws -> Void) {
        KeychainBinding.rebindIfNeeded(value, account: "test", defaults: defaults, version: version, save: save)
    }

    func testSavesOnceInANewVersionAndNotAgainInTheSame() {
        var saved: [String] = []

        rebind(version: "2.1.1") { saved.append($0) }
        rebind(version: "2.1.1") { saved.append($0) }

        XCTAssertEqual(saved, ["key"])
    }

    func testSavesAgainAfterAnUpdate() {
        var saved: [String] = []

        rebind(version: "2.1.0") { saved.append($0) }
        rebind(version: "2.1.1") { saved.append($0) }

        XCTAssertEqual(saved.count, 2)
    }

    func testFailedSaveIsRetriedOnTheNextLaunch() {
        var attempts = 0

        rebind(version: "2.1.1") { _ in attempts += 1; throw SaveFailed() }
        rebind(version: "2.1.1") { _ in attempts += 1 }

        XCTAssertEqual(attempts, 2)
    }

    func testEmptyKeyIsNeverSaved() {
        var saved = false

        rebind("", version: "2.1.1") { _ in saved = true }

        XCTAssertFalse(saved)
    }

    func testRecordedVersionFromASuccessfulWriteSkipsTheRebind() {
        KeychainBinding.recordBound(defaults: defaults, version: "2.1.1")
        var saved = false

        rebind(version: "2.1.1") { _ in saved = true }

        XCTAssertFalse(saved)
    }
}
