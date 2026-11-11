import XCTest
@testable import XiaoXian

final class PaperAnalysisTests: XCTestCase {
    func testDistributionUsesSchoolIntervalAndKeepsUnknownEmpty() throws {
        let data = Data(#"{"student_dis":"80~90","class":{"score_dis":[{"dis":"80~90","number":7},{"dis":"90~100","number":3}],"highest_score":95},"grade":{"score_dis":[]}}"#.utf8)
        let value = try JSONDecoder().decode(ScoreDistribution.self, from: data)
        XCTAssertEqual(value.studentInterval, "80~90")
        XCTAssertEqual(value.classroom?.bins.reduce(0) { $0 + $1.count }, 10)
        XCTAssertEqual(value.grade?.bins.count, 0)
    }
    func testPartialFailurePreservesOldModuleAndKnowledgePagination() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnalysisStub.self]
        let client = SchoolAnalysisClient(baseURL: URL(string: "https://school.example")!, session: URLSession(configuration: configuration))
        let key = PaperKey(childID: "child", answerUID: "paper")
        let paper = PaperSnapshot(key: key, subjectID: 4, title: "物理", rawScore: 86, degreeScore: nil, classRank: 4, gradeRank: 17, wrongCount: 6)
        var old = PaperAnalysis(key: key, checkedAt: Date(timeIntervalSince1970: 1))
        old.difficulty = try JSONDecoder().decode(DifficultyAnalysis.self, from: Data(#"{"levels":{"easy":{"full":58,"lost":5,"rate":0.914}}}"#.utf8))
        old.difficultyCheckedAt = Date(timeIntervalSince1970: 1)
        let (new, partial) = try await client.refresh(paper, previous: old, token: "fixture")
        XCTAssertTrue(partial)
        XCTAssertEqual(new.difficulty, old.difficulty)
        XCTAssertEqual(new.difficultyCheckedAt, old.difficultyCheckedAt)
        XCTAssertEqual(new.knowledge?.knowledges?.map(\.name), ["A", "B"])
        XCTAssertNotNil(new.distributionCheckedAt)
        XCTAssertNil(new.sourceSnapshot)
    }
    func testAnalysisReplacesStableKeyAndKeepsOtherPaper() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "test.sqlite")))
        let first = PaperKey(childID: "child", answerUID: "first")
        let second = PaperKey(childID: "child", answerUID: "second")
        try repo.saveAnalysis(PaperAnalysis(key: first, checkedAt: Date(timeIntervalSince1970: 1)))
        try repo.saveAnalysis(PaperAnalysis(key: second, checkedAt: Date(timeIntervalSince1970: 2)))
        try repo.saveAnalysis(PaperAnalysis(key: first, checkedAt: Date(timeIntervalSince1970: 3)))
        XCTAssertEqual(try repo.analysis(for: first)?.checkedAt, Date(timeIntervalSince1970: 3))
        XCTAssertEqual(try repo.analysis(for: second)?.checkedAt, Date(timeIntervalSince1970: 2))
        XCTAssertNotNil(try repo.analysis(for: first))
    }
}

private final class AnalysisStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url!.lastPathComponent
        let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value
        let status = path == "scoreanalyse" ? 503 : 200
        let json: String
        if path == "gradedis" { json = #"{"student_dis":"80~90","class":{"score_dis":[{"dis":"80~90","number":7}]}}"# }
        else if path == "knowledgeanalyse" { json = page == "2" ? #"{"page_count":2,"knowledges":[{"name":"B","student":1,"class":0.8}]}"# : #"{"page_count":2,"knowledges":[{"name":"A","student":0,"class":0.5}]}"# }
        else { json = "{}" }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
