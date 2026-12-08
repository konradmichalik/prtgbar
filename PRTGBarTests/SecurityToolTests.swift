import XCTest
@testable import PRTGBar

final class SecurityToolTests: XCTestCase {
    private let secret = "s3cr3t-token-value"

    private final class FakeRunner {
        var results: [SecurityTool.Result]
        var calls: [(arguments: [String], input: String?)] = []

        init(_ results: [SecurityTool.Result]) { self.results = results }

        func run(_ arguments: [String], _ input: String?) throws -> SecurityTool.Result {
            calls.append((arguments, input))
            return results.isEmpty ? SecurityTool.Result(status: 0, output: "") : results.removeFirst()
        }
    }

    // MARK: - Command lines

    func testWriteCommandCarriesTheSecretOnlyAsHexOnStdin() throws {
        let command = try SecurityTool.addCommand(service: "svc", account: "acc", value: secret)

        XCTAssertEqual(SecurityTool.writeArguments, ["-i"])
        XCTAssertFalse(command.contains(secret))
        XCTAssertTrue(command.hasPrefix("add-generic-password -U -s svc -a acc -X "))
        XCTAssertTrue(command.contains(SecurityTool.hex(secret)))
    }

    func testHexEncodesTheUTF8Bytes() {
        XCTAssertEqual(SecurityTool.hex("abc"), "616263")
        XCTAssertEqual(SecurityTool.hex("é"), "c3a9")
    }

    func testTooLongValueIsRejectedBecauseSecurityCutsLongLines() {
        XCTAssertThrowsError(try SecurityTool.addCommand(service: "svc", account: "acc", value: String(repeating: "a", count: 3000))) {
            XCTAssertEqual($0 as? SecurityToolError, .tooLong)
        }
    }

    // MARK: - Read, save, delete

    func testReadReturnsTheValueWithoutTheTrailingNewline() throws {
        let runner = FakeRunner([.init(status: 0, output: "\(secret)\n")])

        XCTAssertEqual(try SecurityTool.read(service: "svc", account: "acc", run: runner.run), secret)
        XCTAssertEqual(runner.calls.first?.arguments, SecurityTool.readArguments(service: "svc", account: "acc"))
    }

    func testReadReturnsNilWhenTheItemIsMissing() throws {
        let runner = FakeRunner([.init(status: SecurityTool.notFoundStatus, output: "")])

        XCTAssertNil(try SecurityTool.read(service: "svc", account: "acc", run: runner.run))
    }

    func testReadThrowsForAnyOtherFailure() {
        let runner = FakeRunner([.init(status: 1, output: "")])

        XCTAssertThrowsError(try SecurityTool.read(service: "svc", account: "acc", run: runner.run)) {
            XCTAssertEqual($0 as? SecurityToolError, .failed(1))
        }
    }

    func testSaveWritesOverStdinAndReadsTheValueBack() throws {
        let runner = FakeRunner([.init(status: 0, output: ""), .init(status: 0, output: "\(secret)\n")])

        try SecurityTool.save(secret, service: "svc", account: "acc", run: runner.run)

        XCTAssertEqual(runner.calls.map(\.arguments), [SecurityTool.writeArguments, SecurityTool.readArguments(service: "svc", account: "acc")])
        XCTAssertEqual(runner.calls.first?.input, try SecurityTool.addCommand(service: "svc", account: "acc", value: secret))
    }

    func testSaveFailsWhenTheValueCannotBeReadBack() {
        let runner = FakeRunner([.init(status: 0, output: ""), .init(status: SecurityTool.notFoundStatus, output: "")])

        XCTAssertThrowsError(try SecurityTool.save(secret, service: "svc", account: "acc", run: runner.run)) {
            XCTAssertEqual($0 as? SecurityToolError, .notVerified)
        }
    }

    func testDeleteIgnoresAMissingItemAndThrowsOtherwise() throws {
        try SecurityTool.delete(service: "svc", account: "acc", run: FakeRunner([.init(status: SecurityTool.notFoundStatus, output: "")]).run)

        XCTAssertThrowsError(try SecurityTool.delete(service: "svc", account: "acc", run: FakeRunner([.init(status: 1, output: "")]).run))
    }

    // MARK: - Process

    func testRunPassesInputAndReturnsOutput() throws {
        let result = try SecurityTool.run(executable: "/bin/cat", arguments: [], input: "hello", timeout: 5)

        XCTAssertEqual(result, SecurityTool.Result(status: 0, output: "hello"))
    }

    func testRunTimesOutAndStopsTheProcess() {
        XCTAssertThrowsError(try SecurityTool.run(executable: "/bin/sleep", arguments: ["5"], input: nil, timeout: 0.2)) {
            XCTAssertEqual($0 as? SecurityToolError, .timedOut)
        }
    }
}
