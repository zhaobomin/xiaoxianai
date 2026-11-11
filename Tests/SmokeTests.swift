import XCTest
@testable import XiaoXian

final class SmokeTests: XCTestCase {
    func testSessionRoundTrip() throws {
        let original = SchoolSession(accessToken: "test-access", refreshToken: "test-refresh", authorizationID: "test-id")
        XCTAssertEqual(try JSONDecoder().decode(SchoolSession.self, from: JSONEncoder().encode(original)), original)
    }
}
