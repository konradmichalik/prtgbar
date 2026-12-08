import XCTest
@testable import PRTGBar

final class ServerSettingsKeyTests: XCTestCase {
    func testUneditedFieldKeepsTheStoredKey() {
        XCTAssertEqual(ServerSettingsView.keyToApply(field: "", loaded: "", current: "secret"), "secret")
    }

    func testEditedFieldReplacesTheStoredKey() {
        XCTAssertEqual(ServerSettingsView.keyToApply(field: "new", loaded: "", current: "secret"), "new")
    }

    func testClearingTheFieldRemovesTheKey() {
        XCTAssertEqual(ServerSettingsView.keyToApply(field: "", loaded: "secret", current: "secret"), "")
    }
}
