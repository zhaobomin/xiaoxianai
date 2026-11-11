import XCTest
@testable import XiaoXian

final class LoginModelTests: XCTestCase {
    @MainActor
    func testInvalidCaptchaKeepsExplanationAfterReplacingImage() async {
        let model = LoginModel(client: InvalidCaptchaAuthentication(), credentials: EmptyLoginCredentials())
        await model.loadCaptcha()
        await model.login(username: "fixture", password: "fixture", code: "fixture")
        XCTAssertNotNil(model.challenge)
        XCTAssertEqual(model.message, SchoolAuthError.invalidCaptcha.localizedDescription)
        XCTAssertFalse(model.isBusy)
        XCTAssertNil(model.session)
    }
}

private struct InvalidCaptchaAuthentication: SchoolAuthenticating {
    func captcha() async throws -> CaptchaChallenge { CaptchaChallenge(token: "fixture", image: Data()) }
    func login(username: String, password: String, captcha: String, challenge: CaptchaChallenge) async throws -> SchoolSession {
        throw SchoolAuthError.invalidCaptcha
    }
    func refresh(_ session: SchoolSession) async throws -> SchoolSession { throw SchoolAuthError.expired }
}

private struct EmptyLoginCredentials: CredentialStoring {
    func load() throws -> SchoolSession? { nil }
    func save(_ session: SchoolSession) throws { }
    func clear() throws { }
}
