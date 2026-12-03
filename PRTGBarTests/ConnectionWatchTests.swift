import XCTest
@testable import PRTGBar

final class ConnectionWatchTests: XCTestCase {

    func testAnnouncesOnceAfterThreshold() {
        var watch = ConnectionWatch()
        XCTAssertNil(watch.recordFailure(threshold: 2, isMuted: false))
        XCTAssertEqual(watch.recordFailure(threshold: 2, isMuted: false), .lost(failures: 2))
        XCTAssertNil(watch.recordFailure(threshold: 2, isMuted: false))
    }

    func testRestoredOnlyAfterAnAnnouncedOutage() {
        var watch = ConnectionWatch()
        _ = watch.recordFailure(threshold: 2, isMuted: false)
        XCTAssertNil(watch.recordSuccess(isMuted: false), "the outage was never announced")

        _ = watch.recordFailure(threshold: 1, isMuted: false)
        XCTAssertEqual(watch.recordSuccess(isMuted: false), .restored)
        XCTAssertNil(watch.recordSuccess(isMuted: false))
    }

    func testFailuresMustBeConsecutive() {
        var watch = ConnectionWatch()
        XCTAssertNil(watch.recordFailure(threshold: 2, isMuted: false))
        _ = watch.recordSuccess(isMuted: false)
        XCTAssertNil(watch.recordFailure(threshold: 2, isMuted: false))
    }

    func testMuteDefersTheAnnouncement() {
        var watch = ConnectionWatch()
        XCTAssertNil(watch.recordFailure(threshold: 1, isMuted: true))
        XCTAssertEqual(watch.recordFailure(threshold: 1, isMuted: false), .lost(failures: 2))
    }

    func testMuteSuppressesRecoveryButResetsTheOutage() {
        var watch = ConnectionWatch()
        _ = watch.recordFailure(threshold: 1, isMuted: false)
        XCTAssertNil(watch.recordSuccess(isMuted: true))
        XCTAssertEqual(watch.recordFailure(threshold: 1, isMuted: false), .lost(failures: 1))
    }
}
