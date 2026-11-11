import XCTest
@testable import XiaoXian

final class SessionRefreshTests: XCTestCase {
    func testRefreshDoesNotReuseAnotherAccountsSession() async throws {
        let store = KeychainCredentialStore(service: "cn.xiaoxian.parent.tests.\(UUID().uuidString)")
        defer { try? store.clear() }
        var old = SchoolSession(accessToken: "old", refreshToken: "old", authorizationID: "old")
        old.accountScope = "account-a"
        var current = old
        current.accountScope = "account-b"
        try store.save(current)
        do {
            _ = try await SessionRefreshCoordinator().refresh(old, credentials: store, authentication: RefreshCountingClient())
            XCTFail("Another account must not be returned")
        } catch SchoolAuthError.expired {}
        XCTAssertEqual(try store.load(), current)
    }

    func testConcurrentExpiredRequestsShareRefreshAndLateRequestReusesSavedSession() async throws {
        let store = KeychainCredentialStore(service: "cn.xiaoxian.parent.tests.\(UUID().uuidString)")
        defer { try? store.clear() }
        var old = SchoolSession(accessToken: "old", refreshToken: "old", authorizationID: "old")
        old.accountScope = "fixture-account"
        try store.save(old)
        let client = RefreshCountingClient()
        let coordinator = SessionRefreshCoordinator()
        let expired = old
        async let first = coordinator.refresh(expired, credentials: store, authentication: client)
        async let second = coordinator.refresh(expired, credentials: store, authentication: client)
        let values = try await [first, second]
        XCTAssertEqual(values[0], values[1])
        XCTAssertEqual(values[0].accountScope, old.accountScope)
        let late = try await coordinator.refresh(old, credentials: store, authentication: client)
        XCTAssertEqual(late, values[0])
        let calls = await client.calls
        XCTAssertEqual(calls, 1)
    }
}

private actor RefreshCountingClient: SchoolAuthenticating {
    private(set) var calls = 0
    func captcha() async throws -> CaptchaChallenge { throw SchoolAuthError.transport }
    func login(username: String, password: String, captcha: String, challenge: CaptchaChallenge) async throws -> SchoolSession { throw SchoolAuthError.transport }
    func refresh(_ session: SchoolSession) async throws -> SchoolSession {
        calls += 1
        try await Task.sleep(for: .milliseconds(40))
        return SchoolSession(accessToken: "renewed", refreshToken: "renewed", authorizationID: "renewed")
    }
}
