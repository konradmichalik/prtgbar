import XCTest
@testable import PRTGBar

final class KeyBackendTests: XCTestCase {
    private struct Failed: Error {}

    private final class Store {
        var value: String?
        var log: [String] = []
        var failSave = false
        var failDelete = false

        init(_ value: String? = nil) { self.value = value }

        var backend: KeyBackend {
            KeyBackend(
                isSecurityTool: false,
                read: { _ in self.log.append("read"); return self.value },
                save: { value in
                    self.log.append("save")
                    if self.failSave { throw Failed() }
                    self.value = value
                },
                delete: {
                    self.log.append("delete")
                    if self.failDelete { throw Failed() }
                    self.value = nil
                }
            )
        }
    }

    func testMoveWritesTheDestinationBeforeDeletingTheSource() throws {
        let source = Store("key"), destination = Store()

        try KeyBackend.move(from: source.backend, to: destination.backend)

        XCTAssertEqual(destination.value, "key")
        XCTAssertNil(source.value)
        XCTAssertEqual(source.log, ["read", "delete"])
        XCTAssertEqual(destination.log, ["save"])
    }

    func testFailedWriteLeavesTheSourceUntouched() {
        let source = Store("key"), destination = Store()
        destination.failSave = true

        XCTAssertThrowsError(try KeyBackend.move(from: source.backend, to: destination.backend))

        XCTAssertEqual(source.value, "key")
        XCTAssertEqual(source.log, ["read"])
    }

    func testMissingKeyClearsAStaleKeyInTheDestination() throws {
        let source = Store(), destination = Store("stale")

        try KeyBackend.move(from: source.backend, to: destination.backend)

        XCTAssertNil(destination.value)
        XCTAssertEqual(source.log, ["read"])
    }

    func testKnownKeyIsMovedWithoutReadingTheSource() throws {
        let source = Store(), destination = Store()

        try KeyBackend.move(from: source.backend, to: destination.backend, knownKey: "in-memory")

        XCTAssertEqual(destination.value, "in-memory")
        XCTAssertEqual(source.log, ["delete"])
    }

    func testFailedSourceDeleteRemovesTheCopyAgain() {
        let source = Store("key"), destination = Store()
        source.failDelete = true

        XCTAssertThrowsError(try KeyBackend.move(from: source.backend, to: destination.backend))

        XCTAssertEqual(source.value, "key")
        XCTAssertNil(destination.value)
    }

    func testTheKeychainIsTheDefault() {
        let suite = "KeyBackendTests"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(KeyBackend.selected(defaults: defaults).isSecurityTool)

        defaults.set(true, forKey: KeyBackend.settingKey)
        XCTAssertTrue(KeyBackend.selected(defaults: defaults).isSecurityTool)
    }
}
