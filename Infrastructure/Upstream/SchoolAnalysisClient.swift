import Foundation

struct SchoolAnalysisClient: Sendable {
    private let baseURL: URL
    private let session: URLSession
    init(baseURL: URL = URL(string: "https://api2.xiaoxianai.cn")!, session: URLSession = .shared) { self.baseURL = baseURL; self.session = session }
    func refresh(_ paper: PaperSnapshot, previous: PaperAnalysis?, token: String) async throws -> (PaperAnalysis, Bool) {
        var value = previous ?? PaperAnalysis(key: paper.key, checkedAt: Date())
        var failed = false
        do { value.distribution = try await get("gradedis", paper: paper, token: token); value.distributionCheckedAt = Date() }
        catch is CancellationError { throw CancellationError() }
        catch SchoolAuthError.expired { throw SchoolAuthError.expired }
        catch { failed = true }
        do { value.difficulty = try await get("scoreanalyse", paper: paper, token: token); value.difficultyCheckedAt = Date() }
        catch is CancellationError { throw CancellationError() }
        catch SchoolAuthError.expired { throw SchoolAuthError.expired }
        catch { failed = true }
        do {
            var knowledge: KnowledgeAnalysis = try await get("knowledgeanalyse", paper: paper, token: token, page: 1)
            let pages = knowledge.pageCount ?? 1
            guard pages >= 0, pages <= 100 else { throw SchoolAuthError.invalidResponse }
            if pages > 1 {
                for page in 2...pages {
                    let next: KnowledgeAnalysis = try await get("knowledgeanalyse", paper: paper, token: token, page: page)
                    knowledge.knowledges = (knowledge.knowledges ?? []) + (next.knowledges ?? [])
                }
            }
            var seen = Set<String>()
            knowledge.knowledges = knowledge.knowledges?.filter { seen.insert($0.name).inserted }
            value.knowledge = knowledge; value.knowledgeCheckedAt = Date()
        } catch is CancellationError { throw CancellationError() }
        catch SchoolAuthError.expired { throw SchoolAuthError.expired }
        catch { failed = true }
        value.checkedAt = Date()
        if !failed { value.sourceSnapshot = paper }
        return (value, failed)
    }
    private func get<T: Decodable>(_ endpoint: String, paper: PaperSnapshot, token: String, page: Int? = nil) async throws -> T {
        var parts = URLComponents(url: baseURL.appending(path: "parentmobile/" + endpoint), resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "answer_uid", value: paper.key.answerUID), URLQueryItem(name: "subject_id", value: String(paper.subjectID))]
        if let page { parts.queryItems?.append(URLQueryItem(name: "page", value: String(page))); parts.queryItems?.append(URLQueryItem(name: "per_page", value: "100")) }
        var request = URLRequest(url: parts.url!); request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData; request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SchoolAuthError.invalidResponse }
        if http.statusCode == 401 { throw SchoolAuthError.expired }
        guard (200..<300).contains(http.statusCode) else { throw SchoolAuthError.invalidResponse }
        let decoder = JSONDecoder()
        if let failure = try? decoder.decode(AnalysisFailure.self, from: data), failure.errcode == 100403 || failure.errcode == 100404 { throw SchoolAuthError.expired }
        if let envelope = try? decoder.decode(AnalysisEnvelope<T>.self, from: data), let nested = envelope.data {
            if envelope.errcode == 100403 || envelope.errcode == 100404 { throw SchoolAuthError.expired }
            guard envelope.errcode == nil || envelope.errcode == 0 else { throw SchoolAuthError.invalidResponse }
            return nested
        }
        return try decoder.decode(T.self, from: data)
    }
}
private struct AnalysisEnvelope<T: Decodable>: Decodable { let errcode: Int?; let data: T? }

private struct AnalysisFailure: Decodable { let errcode: Int? }
