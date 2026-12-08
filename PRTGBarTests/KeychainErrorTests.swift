import XCTest
@testable import PRTGBar

final class KeychainErrorTests: XCTestCase {
    func testStatusesThatNeedTheUserAreRecognised() {
        XCTAssertTrue(KeychainError(status: errSecInteractionNotAllowed).requiresUser)
        XCTAssertTrue(KeychainError(status: errSecAuthFailed).requiresUser)
        XCTAssertTrue(KeychainError(status: errSecUserCanceled).requiresUser)
    }

    func testOtherStatusesAreRealFailures() {
        XCTAssertFalse(KeychainError(status: errSecItemNotFound).requiresUser)
        XCTAssertFalse(KeychainError(status: errSecParam).requiresUser)
    }
}
