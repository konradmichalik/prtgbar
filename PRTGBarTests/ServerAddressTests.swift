import XCTest
@testable import PRTGBar

final class ServerAddressTests: XCTestCase {

    func testSchemeLessHostDefaultsToHttps() throws {
        let address = try XCTUnwrap(ServerAddress("prtg.example.com"))
        XCTAssertEqual(address.scheme, "https")
        XCTAssertEqual(address.host, "prtg.example.com")
        XCTAssertNil(address.port)
    }

    func testSchemeLessHostWithPort() throws {
        let address = try XCTUnwrap(ServerAddress("prtg.example.com:8443"))
        XCTAssertEqual(address.scheme, "https")
        XCTAssertEqual(address.host, "prtg.example.com")
        XCTAssertEqual(address.port, 8443)
    }

    func testFullUrlWithTrailingSlash() throws {
        let address = try XCTUnwrap(ServerAddress("https://prtg.example.com/"))
        XCTAssertEqual(address.scheme, "https")
        XCTAssertEqual(address.host, "prtg.example.com")
        XCTAssertNil(address.port)
    }

    func testHttpIpAddress() throws {
        let address = try XCTUnwrap(ServerAddress("http://10.0.0.5"))
        XCTAssertEqual(address.scheme, "http")
        XCTAssertEqual(address.host, "10.0.0.5")
    }

    func testEmptyInputIsRejected() {
        XCTAssertNil(ServerAddress("  "))
    }

    func testEquivalentSpellingsShareAKey() {
        XCTAssertEqual(ServerAddress("prtg.example.com")?.key, ServerAddress("https://PRTG.example.com/")?.key)
    }

    func testCosmeticEditsAreTheSameServer() {
        XCTAssertTrue(ServerAddress.areSame("prtg.example.com", "https://prtg.example.com/"))
        XCTAssertFalse(ServerAddress.areSame("prtg.example.com", "prtg.example.org"))
        XCTAssertFalse(ServerAddress.areSame("prtg.example.com", ""))
    }

    func testBuildURLKeepsHostAndPortOfSchemeLessAddress() throws {
        let url = try PrtgClient.buildURL(serverURL: "prtg.example.com:8443", path: "/api/table.json", token: "t")
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "prtg.example.com")
        XCTAssertEqual(url.port, 8443)
        XCTAssertEqual(url.path, "/api/table.json")
    }

    func testURLKeepsPortUnlessExcluded() throws {
        let address = try XCTUnwrap(ServerAddress("prtg.example.com:8443"))
        XCTAssertEqual(address.url(path: "/sensor.htm")?.absoluteString, "https://prtg.example.com:8443/sensor.htm")
        XCTAssertEqual(
            address.url(path: "/sensor.htm", includePort: false)?.absoluteString,
            "https://prtg.example.com/sensor.htm")
    }
}
