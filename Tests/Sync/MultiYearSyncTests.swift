import XCTest
@testable import XiaoXian

final class MultiYearSyncTests: XCTestCase {
    func testOlderYearDetailUsesItsOwnYearAndPersistsBoth() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "data.sqlite")))
        let upstream = YearFixture()
        let sync = SyncPapers(upstream: upstream, repository: repo, credentialStore: YearCredentials())
        let report = try await sync.run(childID: "child", years: [2025, 2026])
        XCTAssertEqual(report.inserted, 2)
        XCTAssertEqual(try repo.all(childID: "child").count, 2)
        let requestedYears = await upstream.detailYears
        XCTAssertEqual(Set(requestedYears), Set([2025, 2026]))
    }
}

private struct YearCredentials: CredentialStoring {
    func load() throws -> SchoolSession? { SchoolSession(accessToken: "fixture", refreshToken: "fixture", authorizationID: "fixture") }
    func save(_ session: SchoolSession) throws {}
    func clear() throws {}
}
private actor YearFixture: SchoolPaperFetching {
    private(set) var detailYears: [Int] = []
    func children(accessToken: String) async throws -> [SchoolChild] { [] }
    func years(childID: String, accessToken: String) async throws -> [Int] { [2026, 2025] }
    func latest(childID: String, accessToken: String) async throws -> SchoolPaper? { nil }
    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper] {
        guard subjectID == 1 else { return [] }
        return [SchoolPaper(answerUID: "\(year)", subjectID: 1, title: "语文 \(year)",
                            uploadTime: Date(timeIntervalSince1970: TimeInterval(year)), listScore: nil)]
    }
    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot {
        detailYears.append(year)
        guard paper.answerUID == "\(year)" else { throw SchoolAuthError.invalidResponse }
        return PaperSnapshot(key: PaperKey(childID: childID, answerUID: paper.answerUID), subjectID: 1,
                             title: paper.title, rawScore: 90, degreeScore: nil,
                             classRank: nil, gradeRank: nil, wrongCount: nil)
    }
}
