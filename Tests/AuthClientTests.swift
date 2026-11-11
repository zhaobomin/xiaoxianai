import XCTest
@testable import XiaoXian

final class AuthClientTests: XCTestCase {
    func testCaptchaAcceptsDirectUpstreamJSON() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let client = SchoolAPIClient(baseURL: URL(string: "https://school.example")!, session: URLSession(configuration: config))
        let challenge = try await client.captcha()
        XCTAssertEqual(challenge.token, "fixture-captcha")
        XCTAssertEqual(challenge.image.prefix(4), Data([0x89, 0x50, 0x4e, 0x47]))
    }

    func testLoginShowsUpstreamValidationErrorInsteadOfGenericHTTP422() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let client = SchoolAPIClient(baseURL: URL(string: "https://school.example")!, session: URLSession(configuration: config))
        let challenge = CaptchaChallenge(token: "fixture-captcha", image: Data())
        do {
            _ = try await client.login(username: "fixture-user", password: "fixture-password", captcha: "abcd", challenge: challenge)
            XCTFail("Expected school validation failure")
        } catch let error as SchoolAuthError {
            XCTAssertEqual(error.localizedDescription, "学校校验未通过：测试字段不符合要求")
        }
    }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url!.path
        let data = path == "/yzm"
            ? Data(#"{"captcha_token":"fixture-captcha","expires_in":300}"#.utf8)
            : path == "/authorizations/parent/auth"
            ? Data(#"{"errcode":400001,"errmsg":"测试字段不符合要求","data":{"fail_times":0}}"#.utf8)
            : Data([0x89, 0x50, 0x4e, 0x47, 0x00])
        let status = path == "/authorizations/parent/auth" ? 422 : 200
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
