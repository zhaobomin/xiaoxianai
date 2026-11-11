import XCTest
@testable import XiaoXian

@MainActor final class AuthenticationRecoveryTests: XCTestCase {
    func testRepeatedFailureDoesNotReopenCancelledPrompt() {
        let recovery = AuthenticationRecovery()
        recovery.report(scope: "account")
        XCTAssertTrue(recovery.presented)
        recovery.presented = false
        recovery.report(scope: "account")
        XCTAssertFalse(recovery.presented)
        XCTAssertTrue(recovery.required)
        recovery.retry()
        XCTAssertTrue(recovery.presented)
        recovery.resolved()
        XCTAssertFalse(recovery.required)
        XCTAssertNil(recovery.expiredScope)
    }
    func testUnknownAccountDoesNotPrompt() {
        let recovery = AuthenticationRecovery()
        recovery.report(scope: nil)
        XCTAssertFalse(recovery.required)
    }
}
