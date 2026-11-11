import Foundation
import UIKit

struct SchoolContentClient: PaperContentFetching {
    private let baseURL: URL
    private let session: URLSession
    init(baseURL: URL = URL(string: "https://api2.xiaoxianai.cn")!, session: URLSession = .shared) {
        self.baseURL = baseURL; self.session = session
    }

    func wrongQuestions(answerUID: String, subjectID: Int, token: String) async throws -> [WrongQuestion] {
        let data = try await get("/parentmobile/questionlist", query: ["answer_uid": answerUID, "subject_id": String(subjectID)], token: token)
        let response: QuestionResponse = try decode(data)
        var seen = Set<String>()
        return response.wrongQuestions.compactMap { item in
            guard seen.insert(item.number).inserted else { return nil }
            return WrongQuestion(number: item.number, score: item.score)
        }
    }

    func questions(answerUID: String, subjectID: Int, token: String) async throws -> [PaperQuestion] {
        let data = try await get("/parentmobile/questionlist", query: ["answer_uid": answerUID, "subject_id": String(subjectID)], token: token)
        let response: FullQuestionResponse = try decode(data)
        guard response.questions.count <= 300 else { throw SchoolAuthError.invalidResponse }
        var result: [PaperQuestion] = []
        var totalBytes = 0
        for entry in response.questions {
            try Task.checkCancellation()
            let detailData = try await get("/parentmobile/wrongdetails", query: ["answer_uid": answerUID, "question_number": entry.number], token: token)
            let q = try decodeQuestionDetail(detailData, expectedNumber: entry.number)
            var question = PaperQuestion(number: q.number, name: q.name ?? q.number,
                score: q.score, fullMark: q.fullMark, questionType: q.type, knowledge: q.knowledge ?? [], rightAnswer: q.rightAnswer?.text, studentAnswer: q.studentAnswer?.text)
            question.optional = q.isOptional.map { $0 != 0 }
            question.stemImages = try await questionImages(q.questionPaths ?? [])
            question.answerImages = try await questionImages(q.answerPaths ?? [])
            // Unknown marking coordinates are preserved as text, never drawn at guessed positions.
            question.markingNote = q.details?.markingSummary
            if let solutions = q.solutions, !solutions.isEmpty {
                // 网页端按题号取解析图；这里同样只取本题 key，避免合并小题互相串图。
                let paths = QuestionResourceMatcher
                    .solutions(solutions, for: QuestionResourceMatcher.numbers(entry.number, q.number))
                    .filter(\.isRasterImage)
                // 解析图属于补充内容：某张图坏掉不应该让整卷题目内容下载失败。
                question.solutionImages = try await questionImages(paths, tolerateFailures: true)
            }
            totalBytes += ((question.stemImages ?? []) + (question.answerImages ?? []) + (question.solutionImages ?? [])).reduce(0) { $0 + $1.count }
            guard totalBytes <= 250_000_000 else { throw SchoolAuthError.invalidResponse }
            result.append(question)
        }
        return result
    }

    /// `wrongdetails` 实测有单对象返回，也可能包成 `{questions:[...]}` 或直接数组；
    /// 这里按顺序兼容，并按题号挑出本次请求的那一道题。会话过期等鉴权错误必须继续抛出，
    /// 交给 DownloadPaperContent 刷新 token 重试；只有「这个形状解不出来」才尝试下一种。
    private func decodeQuestionDetail(_ data: Data, expectedNumber: String) throws -> FullQuestionResponse.Question {
        if let question: FullQuestionResponse.Question = try decodeQuestionShape(data) { return question }
        let expected = QuestionResourceMatcher.numbers(expectedNumber)
        if let response: FullQuestionResponse = try decodeQuestionShape(data), !response.questions.isEmpty {
            return try pickQuestion(response.questions, expectedNumber: expectedNumber, expected: expected)
        }
        if let questions: [FullQuestionResponse.Question] = try decodeQuestionShape(data), !questions.isEmpty {
            return try pickQuestion(questions, expectedNumber: expectedNumber, expected: expected)
        }
        throw SchoolAuthError.invalidResponse
    }

    /// 只有单个候选时才容忍题号不一致；多个候选对不上题号时宁可失败，避免把别的题当成手头这题。
    private func pickQuestion(_ questions: [FullQuestionResponse.Question], expectedNumber: String,
                              expected: Set<String>) throws -> FullQuestionResponse.Question {
        if let match = questions.first(where: {
            !QuestionResourceMatcher.numbers($0.number).isDisjoint(with: expected)
        }) {
            return match
        }
        if questions.count == 1 { return questions[0] }
        throw SchoolAuthError.invalidResponse
    }

    /// `try?` 会连 `.expired` 一起吞掉，导致「会话过期」被误报成「返回无法识别的数据」；
    /// 这里只把「解码失败」当成形状不匹配，鉴权 / 上游拒绝继续向上抛。
    private func decodeQuestionShape<T: Decodable>(_ data: Data) throws -> T? {
        do { return try decode(data) }
        catch SchoolAuthError.invalidResponse { return nil }
    }

    private func questionImages(_ paths: [QuestionResource], tolerateFailures: Bool = false) async throws -> [Data] {
        guard paths.count <= 30 else { throw SchoolAuthError.invalidResponse }
        var images: [Data] = []
        var byteCount = 0
        var failures = 0
        var lastFailure: Error?
        for path in paths {
            try Task.checkCancellation()
            guard let raw = path.url, let url = URL(string: raw), url.scheme == "https",
                  let host = url.host, host.hasSuffix(".aliyuncs.com") || host == "api2.xiaoxianai.cn" else { continue }
            let bytes: Data
            do { bytes = try await image(from: PaperPageSource(number: 1, url: url)) }
            catch is CancellationError { throw CancellationError() }
            catch {
                guard tolerateFailures else { throw error }
                failures += 1
                lastFailure = error
                continue
            }
            // 学校在「没有这张截图」时会返回 100×60 纯白 PNG；它可解码，但显示出来是一块空白。
            // 当作没有这张图，交给列表/详情回退到作答图或提示文案。
            guard ImagePayloadValidator.isUsable(bytes) else { continue }
            byteCount += bytes.count
            guard byteCount <= 60_000_000 else { throw SchoolAuthError.invalidResponse }
            images.append(bytes)
        }
        // 解析图允许个别失败；但如果全部失败，通常是签名过期或接口异常，必须让上层重试，
        // 否则会提交一份缺解析图的内容，只能等 7 天过期才补。
        if tolerateFailures, failures > 0, failures == paths.count, let lastFailure { throw lastFailure }
        return images
    }

    func pageSources(answerUID: String, token: String) async throws -> [PaperPageSource] {
        let data = try await get("/parentmobile/checkfull", query: ["answer_uid": answerUID], token: token)
        let response: CheckfullResponse = try decode(data)
        let pages = response.pages.compactMap { page -> PaperPageSource? in
            guard page.number > 0, let url = URL(string: page.signedURL), url.scheme == "https",
                  url.host == "i3rx-registry.oss-cn-shanghai.aliyuncs.com" else { return nil }
            return PaperPageSource(number: page.number, url: url)
        }
        guard pages.count == response.pages.count, !pages.isEmpty,
              Set(pages.map(\.number)).count == pages.count else { throw SchoolAuthError.invalidResponse }
        return pages.sorted { $0.number < $1.number }
    }

    func image(from source: PaperPageSource) async throws -> Data {
        var request = URLRequest(url: source.url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 30
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count < 25_000_000, UIImage(data: data) != nil else { throw SchoolAuthError.invalidResponse }
        return data
    }

    private func get(_ path: String, query: [String: String], token: String) async throws -> Data {
        var parts = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: parts.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SchoolAuthError.invalidResponse }
        if http.statusCode == 401 { throw SchoolAuthError.expired }
        guard (200..<300).contains(http.statusCode) else { throw SchoolAuthError.rejected("学校原卷接口暂不可用（HTTP \(http.statusCode)）。") }
        return data
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(ContentEnvelope<T>.self, from: data) {
            if envelope.errcode == 100403 || envelope.errcode == 100404 { throw SchoolAuthError.expired }
            if let code = envelope.errcode, code != 0 { throw SchoolAuthError.rejected("学校原卷接口返回错误。") }
            if let value = envelope.data { return value }
        }
        do { return try decoder.decode(T.self, from: data) }
        catch { throw SchoolAuthError.invalidResponse }
    }
}

private struct ContentEnvelope<T: Decodable>: Decodable {
    let errcode: Int?
    let data: T?
}

private struct QuestionResponse: Decodable {
    let wrongQuestions: [Question]
    struct Question: Decodable {
        let number: String
        let score: Decimal?
        enum CodingKeys: String, CodingKey { case number = "question_number", score }
    }
    enum CodingKeys: String, CodingKey { case wrongQuestions = "wrong_questions" }
}

private struct CheckfullResponse: Decodable {
    let pages: [Page]
    struct Page: Decodable {
        let number: Int
        let signedURL: String
        enum CodingKeys: String, CodingKey { case number = "page", signedURL = "signed_url" }
    }
}

private struct FullQuestionResponse: Decodable {
    let questions: [Question]
    struct Question: Decodable {
        let number: String
        let isOptional: Int?
        let name: String?
        let score: Decimal?
        let fullMark: Decimal?
        let type: Int?
        let knowledge: [String]?
        let rightAnswer: QuestionValue?
        let studentAnswer: QuestionValue?
        let questionPaths: [QuestionResource]?
        let answerPaths: [QuestionResource]?
        let details: QuestionValue?
        let solutions: [String: [QuestionResource]]?
        enum CodingKeys: String, CodingKey {
            case isOptional = "is_optional"
            case number = "question_number", name = "ques_name", score, fullMark = "full_mark"
            case type = "question_type", knowledge, rightAnswer = "right_answer", studentAnswer = "student_answer"
            case questionPaths = "question_paths", answerPaths = "answer_paths", details, solutions = "solution_urls"
        }
    }
}
