import XCTest
@testable import XiaoXian

final class KeychainTests: XCTestCase {
    func testStaleRefreshCannotReplaceNewLoginOrRestoreLogout() throws {
        let store = KeychainCredentialStore(service: "cn.xiaoxian.parent.tests.\(UUID().uuidString)")
        defer { try? store.clear() }
        let old = SchoolSession(accessToken: "old", refreshToken: "old", authorizationID: "old")
        let new = SchoolSession(accessToken: "new", refreshToken: "new", authorizationID: "new")
        try store.save(old)
        try store.save(new)
        XCTAssertThrowsError(try store.replace(old, with: old))
        XCTAssertEqual(try store.load(), new)
        try store.clear()
        XCTAssertThrowsError(try store.replace(new, with: old))
        XCTAssertNil(try store.load())
    }

    func testRefreshPreservesLocalAccountScope() throws {
        let store = KeychainCredentialStore(service: "cn.xiaoxian.parent.tests.\(UUID().uuidString)")
        defer { try? store.clear() }
        var initial = SchoolSession(accessToken: "fixture", refreshToken: "fixture", authorizationID: "fixture")
        initial.accountScope = "account-a"
        try store.save(initial)
        try store.save(SchoolSession(accessToken: "renewed", refreshToken: "renewed", authorizationID: "renewed"))
        XCTAssertEqual(try store.load()?.accountScope, "account-a")
        XCTAssertEqual(try store.load()?.accessToken, "renewed")
        var second = initial
        second.accountScope = "account-b"
        try store.save(second)
        XCTAssertEqual(try store.load()?.accountScope, "account-b")
    }

    func testSessionPersistsAcrossStoreInstancesAndClears() throws {
        let service = "cn.xiaoxian.parent.tests.\(UUID().uuidString)"
        let store = KeychainCredentialStore(service: service)
        defer { try? store.clear() }
        try store.clear()
        let session = SchoolSession(accessToken: "fixture-access", refreshToken: "fixture-refresh", authorizationID: "fixture-id")
        try store.save(session)
        XCTAssertEqual(try KeychainCredentialStore(service: service).load(), session)
        try store.clear()
        XCTAssertNil(try KeychainCredentialStore(service: service).load())
    }
}
