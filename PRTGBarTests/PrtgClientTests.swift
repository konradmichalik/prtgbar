import XCTest
@testable import PRTGBar

final class PrtgClientTests: XCTestCase {

    // MARK: - JSON Decoding

    func testDecodeSensorTableCarriesLastValue() throws {
        let json = #"{"sensors":[{"objid":1,"name":"Ping","status_raw":3,"parentid":100,"lastvalue":"8 msec"}]}"#

        let objects = try PrtgClient.decodeTable(Data(json.utf8), kind: .sensor)

        XCTAssertEqual(objects.map(\.lastValue), ["8 msec"])
        XCTAssertEqual(TreeBuilder.buildTree(from: objects).first?.lastValue, "8 msec")
    }

    func testMergeKeepsSensorKindWhenProbenodeTableListsTheWholeTree() throws {
        let probenode = #"""
        {"probenode":[{"objid":1,"name":"Probe","status_raw":3,"parentid":0},
        {"objid":10,"name":"Group","status_raw":3,"parentid":1},
        {"objid":20,"name":"Ping","status_raw":3,"parentid":10}]}
        """#
        let groups = #"{"groups":[{"objid":10,"name":"Group","status_raw":3,"parentid":1}]}"#
        let sensors = #"{"sensors":[{"objid":20,"name":"Ping","status_raw":3,"parentid":10}]}"#

        let objects = PrtgClient.merge(
            probes: try PrtgClient.decodeTable(Data(probenode.utf8), kind: .probedevice),
            groups: try PrtgClient.decodeTable(Data(groups.utf8), kind: .group),
            devices: [],
            sensors: try PrtgClient.decodeTable(Data(sensors.utf8), kind: .sensor)
        )

        XCTAssertEqual(objects.first { $0.id == 20 }?.kind, .sensor)
        XCTAssertEqual(objects.first { $0.id == 10 }?.kind, .group)
        XCTAssertEqual(objects.first { $0.id == 1 }?.kind, .probedevice)
        XCTAssertEqual(objects.count, 3)
    }

    func testStatusCode13IsAcknowledgedRegardlessOfMessageLanguage() throws {
        let json = #"{"sensors":[{"objid":1,"name":"Ping","status_raw":13,"message_raw":"Confirmé par admin [x]: connu"}]}"#

        let objects = try PrtgClient.decodeTable(Data(json.utf8), kind: .sensor)
        let node = try XCTUnwrap(TreeBuilder.buildTree(from: objects).first)

        XCTAssertEqual(node.status, .down)
        XCTAssertTrue(node.isAcknowledged)
        XCTAssertEqual(SensorMessage.text(try XCTUnwrap(node.message), isAcknowledged: true), "connu")
    }

    func testStatusCode5IsNotAcknowledged() throws {
        let json = #"{"sensors":[{"objid":1,"name":"Ping","status_raw":5,"message_raw":"Acknowledged by fake: x"}]}"#

        let objects = try PrtgClient.decodeTable(Data(json.utf8), kind: .sensor)

        XCTAssertFalse(try XCTUnwrap(TreeBuilder.buildTree(from: objects).first).isAcknowledged)
    }

    func testParentIdIsNilForMissingOrZeroParent() throws {
        let json = #"{"groups":[{"objid":1,"name":"Root","parentid":0},{"objid":2,"name":"A"},{"objid":3,"name":"B","parentid":7}]}"#

        let objects = try PrtgClient.decodeTable(Data(json.utf8), kind: .group)

        XCTAssertEqual(objects.map(\.parentId), [nil, nil, 7])
    }

    func testProbenodeRowWithEmptyStatusDoesNotBreakTheTable() throws {
        let json = #"""
        {"probenode":[
        {"objid":0,"name":"Root","status_raw":3,"parentid":-1000},
        {"objid":300,"name":"Email notification","status_raw":"","parentid":-3}]}
        """#

        let objects = try PrtgClient.decodeTable(Data(json.utf8), kind: .probedevice)

        XCTAssertEqual(objects.map(\.id), [0, 300])
        XCTAssertEqual(objects.map(\.status), [.up, .unknown])
        XCTAssertEqual(objects.map(\.parentId), [nil, nil])
    }

    // MARK: - Problem Since

    private func ole(secondsAgo: Double) -> Double {
        (Date().timeIntervalSince1970 - secondsAgo) / 86400.0 + 25569.0
    }

    private func decodeSensor(status: Int, extra: String) throws -> PrtgObject {
        let json = #"{"sensors":[{"objid":1,"name":"HTTP","status_raw":"# + "\(status)" + #","parentid":100"# + extra + "}]}"
        return try XCTUnwrap(PrtgClient.decodeTable(Data(json.utf8), kind: .sensor).first)
    }

    func testWarningStartsAfterLastUpNotLastDown() throws {
        let object = try decodeSensor(
            status: 4,
            extra: #","lastdown_raw":\#(ole(secondsAgo: 335_000)),"lastup_raw":\#(ole(secondsAgo: 480))"#
        )
        let since = try XCTUnwrap(object.lastDown)
        XCTAssertEqual(Date().timeIntervalSince(since), 480, accuracy: 5)
    }

    func testWarningRightAfterOutageStartsAtOutage() throws {
        let object = try decodeSensor(
            status: 4,
            extra: #","lastdown_raw":\#(ole(secondsAgo: 600)),"lastup_raw":\#(ole(secondsAgo: 7_200))"#
        )
        let since = try XCTUnwrap(object.lastDown)
        XCTAssertEqual(Date().timeIntervalSince(since), 600, accuracy: 5)
    }

    func testDownPrefersDowntimeSince() throws {
        let object = try decodeSensor(
            status: 5,
            extra: #","downtimesince_raw":"120","lastdown_raw":\#(ole(secondsAgo: 3_600))"#
        )
        let since = try XCTUnwrap(object.lastDown)
        XCTAssertEqual(Date().timeIntervalSince(since), 120, accuracy: 5)
    }

    func testWarningWithoutLastUpHasNoStart() throws {
        let object = try decodeSensor(status: 4, extra: #","lastdown_raw":\#(ole(secondsAgo: 335_000))"#)
        XCTAssertNil(object.lastDown)
    }

    func testDownStartsAtLastDown() throws {
        let object = try decodeSensor(
            status: 5,
            extra: #","lastdown_raw":\#(ole(secondsAgo: 3_600)),"lastup_raw":\#(ole(secondsAgo: 3_900))"#
        )
        let since = try XCTUnwrap(object.lastDown)
        XCTAssertEqual(Date().timeIntervalSince(since), 3_600, accuracy: 5)
    }

    func testDecodeSensorStatus() throws {
        let statuses: [(String, SensorStatus)] = [
            ("\"up\"", .up),
            ("\"down\"", .down),
            ("\"warning\"", .warning),
            ("\"paused\"", .paused),
            ("\"unusual\"", .unusual),
            ("\"partialdown\"", .partialdown),
            ("\"unknown\"", .unknown),
        ]

        for (json, expected) in statuses {
            let decoded = try JSONDecoder().decode(SensorStatus.self, from: json.data(using: .utf8)!)
            XCTAssertEqual(decoded, expected, "Failed for \(json)")
        }
    }

    // MARK: - Status Properties

    func testStatusSeverityOrdering() {
        let ordered: [SensorStatus] = [.down, .partialdown, .warning, .unusual, .unknown, .paused, .up]
        for i in 0..<ordered.count - 1 {
            XCTAssertLessThanOrEqual(
                ordered[i].severity, ordered[i + 1].severity,
                "\(ordered[i]) should be at least as severe as \(ordered[i + 1])"
            )
        }
    }

    // MARK: - Write Actions

    private func writeURL(_ action: PrtgClient.WriteAction) throws -> URLComponents {
        let url = try PrtgClient.writeActionURL(action, serverURL: "prtg.example.com", token: "tok")
        return try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
    }

    private func query(_ components: URLComponents, _ name: String) -> String? {
        components.queryItems?.first { $0.name == name }?.value
    }

    func testPauseIndefinitelyURL() throws {
        let c = try writeURL(.pause(id: 42, minutes: nil))
        XCTAssertEqual(c.path, "/api/pause.htm")
        XCTAssertEqual(query(c, "id"), "42")
        XCTAssertEqual(query(c, "action"), "0")
        XCTAssertEqual(query(c, "apitoken"), "tok")
    }

    func testPauseForMinutesURL() throws {
        let c = try writeURL(.pause(id: 42, minutes: 60))
        XCTAssertEqual(c.path, "/api/pauseobjectfor.htm")
        XCTAssertEqual(query(c, "id"), "42")
        XCTAssertEqual(query(c, "duration"), "60")
    }

    func testPauseURLsCarryNoMessage() throws {
        XCTAssertNil(query(try writeURL(.pause(id: 42, minutes: nil)), "pausemsg"))
        XCTAssertNil(query(try writeURL(.pause(id: 42, minutes: 60)), "pausemsg"))
    }

    func testAcknowledgeURLOmitsMessageWhenNil() throws {
        let c = try writeURL(.acknowledge(id: 7, message: nil))
        XCTAssertEqual(c.path, "/api/acknowledgealarm.htm")
        XCTAssertNil(query(c, "ackmsg"))
    }

    func testWriteActionMapsForbiddenToReadOnlyMessage() {
        guard case .readOnly = PrtgClient.mapWriteError(.unauthorized) else {
            return XCTFail("unauthorized should map to readOnly")
        }
        XCTAssertEqual(
            PrtgClientError.readOnly.errorDescription,
            "This API key is read-only or lacks permission for this action."
        )
        guard case .serverError(500) = PrtgClient.mapWriteError(.serverError(500)) else {
            return XCTFail("other errors stay unchanged")
        }
    }

    // MARK: - Grouped Acknowledge

    func testAckOutcomeAllSucceeded() {
        XCTAssertNil(PrtgClient.ackOutcome([.success(()), .success(())]))
    }

    func testAckOutcomeAllReadOnly() {
        guard case .readOnly = PrtgClient.ackOutcome([.failure(.readOnly), .failure(.readOnly)]) else {
            return XCTFail("all read-only failures should report readOnly")
        }
    }

    func testAckOutcomeSomeFailed() {
        let error = PrtgClient.ackOutcome([.success(()), .failure(.serverError(500)), .failure(.readOnly)])
        XCTAssertEqual(error?.errorDescription, "2 of 3 sensors could not be acknowledged.")
    }

    func testAckOutcomeAllFailedForOtherReasons() {
        let error = PrtgClient.ackOutcome([.failure(.serverError(500)), .failure(.readOnly)])
        XCTAssertEqual(error?.errorDescription, "2 of 2 sensors could not be acknowledged.")
    }

    func testAckOutcomeSingleFailureKeepsItsError() {
        guard case .serverError(500) = PrtgClient.ackOutcome([.failure(.serverError(500))]) else {
            return XCTFail("a single sensor reports its own error")
        }
    }

    // MARK: - Error Body

    func testErrorMessageFromXMLBody() {
        let xml = "<?xml version=\"1.0\"?><prtg><version>24.1</version><error>Sorry, not allowed.</error></prtg>"
        XCTAssertEqual(PrtgClient.errorMessage(from: Data(xml.utf8), token: "tok"), "Sorry, not allowed.")
    }

    func testErrorMessageFromJSONBody() {
        let json = #"{"prtg-version":"24.1","errormessage":"Sorry, not allowed."}"#
        XCTAssertEqual(PrtgClient.errorMessage(from: Data(json.utf8), token: "tok"), "Sorry, not allowed.")
    }

    func testErrorMessageMissingForUnknownBody() {
        XCTAssertNil(PrtgClient.errorMessage(from: Data("<html><body>Bad Request</body></html>".utf8), token: "tok"))
        XCTAssertNil(PrtgClient.errorMessage(from: Data(), token: "tok"))
    }

    func testErrorMessageHidesEchoedToken() {
        let xml = "<prtg><error>Bad request /api/pause.htm?id=1&apitoken=secret123</error></prtg>"
        XCTAssertEqual(
            PrtgClient.errorMessage(from: Data(xml.utf8), token: "secret123"),
            "Bad request /api/pause.htm?id=1&apitoken=…"
        )
    }

    func testServerMessageDescriptionCarriesStatusAndText() {
        XCTAssertEqual(
            PrtgClientError.serverMessage(400, "Sorry, not allowed.").errorDescription,
            "Server returned error 400: Sorry, not allowed."
        )
    }

    func testDecodeTableThrowsOnMalformedRow() {
        let json = #"{"sensors":[{"objid":1,"name":"Ping"},{"objid":"x","name":"Bad"}]}"#
        XCTAssertThrowsError(try PrtgClient.decodeTable(Data(json.utf8), kind: .sensor))
    }

    func testDecodeTableThrowsWithoutKnownKey() {
        let json = #"{"treesize":0}"#
        XCTAssertThrowsError(try PrtgClient.decodeTable(Data(json.utf8), kind: .sensor))
    }

    func testDecodeTableAcceptsEmptyTable() throws {
        let json = #"{"sensors":[]}"#
        XCTAssertTrue(try PrtgClient.decodeTable(Data(json.utf8), kind: .sensor).isEmpty)
    }
}
