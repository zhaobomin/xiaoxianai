import Foundation
import CryptoKit

struct SchoolAPIClient: SchoolAuthenticating {
    private let baseURL: URL
    private let session: URLSession

    init(baseURL: URL = URL(string: "https://api2.xiaoxianai.cn")!, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    func captcha() async throws -> CaptchaChallenge {
        let response: CaptchaToken = try await request("/yzm", method: "PUT", body: ["captcha_token": ""])
        guard !response.captchaToken.isEmpty else { throw SchoolAuthError.invalidResponse }
        var components = URLComponents(url: baseURL.appending(path: "yzm/\(response.captchaToken)"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "s", value: String(Int(Date().timeIntervalSince1970 * 1000)))]
        var request = URLRequest(url: components.url!)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (image, result) = try await session.data(for: request)
        guard let http = result as? HTTPURLResponse, http.statusCode == 200,
              image.starts(with: [0x89, 0x50, 0x4e, 0x47]) else { throw SchoolAuthError.invalidResponse }
        return CaptchaChallenge(token: response.captchaToken, image: image)
    }

    func login(username: String, password: String, captcha: String, challenge: CaptchaChallenge) async throws -> SchoolSession {
        let hash = Insecure.MD5.hash(data: Data(password.utf8)).map { String(format: "%02x", $0) }.joined()
        let response: AuthTokens = try await request("/authorizations/parent/auth", method: "POST", body: [
            "username": username, "password": hash, "captcha_token": challenge.token,
            "verification_code": captcha
        ])
        return try response.session()
    }

    func refresh(_ current: SchoolSession) async throws -> SchoolSession {
        guard let escaped = current.authorizationID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw SchoolAuthError.invalidResponse
        }
        let response: AuthTokens = try await request("/authorizations/parent/auth/\(escaped)", method: "PUT", bearer: current.accessToken)
        return try response.session()
    }

    private func request<T: Decodable>(_ path: String, method: String, body: [String: String]? = nil, bearer: String? = nil) async throws -> T {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch { throw SchoolAuthError.transport }
        guard let http = response as? HTTPURLResponse else { throw SchoolAuthError.invalidResponse }
        if http.statusCode == 401 { throw SchoolAuthError.expired }
        if !(200..<300).contains(http.statusCode) {
            let failure = try? JSONDecoder().decode(APIErrorResponse.self, from: data)
            if failure?.errcode == 100203 { throw SchoolAuthError.invalidCaptcha }
            if failure?.errcode == 100403 || failure?.errcode == 100404 { throw SchoolAuthError.expired }
            if let message = failure?.errmsg, !message.isEmpty {
                throw SchoolAuthError.rejected("学校校验未通过：\(message)")
            }
            throw SchoolAuthError.rejected("学校服务暂不可用（HTTP \(http.statusCode)）。")
        }
        let envelope = try? JSONDecoder().decode(APIEnvelope<T>.self, from: data)
        if let code = envelope?.errcode ?? envelope?.code, code != 0 {
            if code == 100203 { throw SchoolAuthError.invalidCaptcha }
            if code == 100403 || code == 100404 { throw SchoolAuthError.expired }
            throw SchoolAuthError.rejected(envelope?.errmsg ?? envelope?.message ?? "学校拒绝了本次请求。")
        }
        if let value = envelope?.data { return value }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw SchoolAuthError.invalidResponse }
    }
}

private struct APIErrorResponse: Decodable {
    let errcode: Int?
    let errmsg: String?
}

private struct APIEnvelope<T: Decodable>: Decodable {
    let errcode: Int?
    let code: Int?
    let errmsg: String?
    let message: String?
    let data: T?
}

private struct CaptchaToken: Decodable {
    let captchaToken: String
    enum CodingKeys: String, CodingKey { case captchaToken = "captcha_token" }
}

private struct AuthTokens: Decodable {
    let accessToken: String
    let refreshToken: String
    let id: String
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", id
    }
    func session() throws -> SchoolSession {
        guard !accessToken.isEmpty, !refreshToken.isEmpty, !id.isEmpty else { throw SchoolAuthError.invalidResponse }
        return SchoolSession(accessToken: accessToken, refreshToken: refreshToken, authorizationID: id)
    }
}
