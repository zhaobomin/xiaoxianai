import Foundation

struct CaptchaChallenge: Sendable {
    let token: String
    let image: Data
}

struct SchoolSession: Codable, Sendable, Equatable {
    let accessToken: String
    let refreshToken: String
    let authorizationID: String
    var accountScope: String? = nil
}

protocol SchoolAuthenticating: Sendable {
    func captcha() async throws -> CaptchaChallenge
    func login(username: String, password: String, captcha: String, challenge: CaptchaChallenge) async throws -> SchoolSession
    func refresh(_ session: SchoolSession) async throws -> SchoolSession
}

protocol CredentialStoring: Sendable {
    func load() throws -> SchoolSession?
    func save(_ session: SchoolSession) throws
    func clear() throws
    func replace(_ expected: SchoolSession, with updated: SchoolSession) throws
}

enum SchoolAuthError: Error, LocalizedError {
    case invalidCaptcha, expired, rejected(String), invalidResponse, transport

    var errorDescription: String? {
        switch self {
        case .invalidCaptcha: "验证码不正确，请重新获取。"
        case .expired: "登录已失效，请重新登录。"
        case .rejected(let message): message
        case .invalidResponse: "学校返回了无法识别的数据。"
        case .transport: "连接失败，请检查网络后重试。"
        }
    }
}


extension CredentialStoring {
    func replace(_ expected: SchoolSession, with updated: SchoolSession) throws {
        guard try load() == expected else { throw SchoolAuthError.expired }
        var value = updated
        value.accountScope = expected.accountScope
        try save(value)
    }
}
