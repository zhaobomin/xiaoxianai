import XCTest
@testable import XiaoXian

final class SyncPapersTests: XCTestCase {
    func testLegacySnapshotWithoutUploadTimeStillDecodes() throws {
        let original = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "old"), subjectID: 1,
                                     title: "旧卷", rawScore: 90, degreeScore: nil,
                                     classRank: nil, gradeRank: nil, wrongCount: nil)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        object.removeValue(forKey: "uploadTime")
        let decoded = try JSONDecoder().decode(PaperSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded, original)
    }

    func testAddingUploadTimeDoesNotReportScoreRevision() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let key = PaperKey(childID: "child", answerUID: "old")
        let original = PaperSnapshot(key: key, subjectID: 1, title: "期中语文", rawScore: 90,
                                     degreeScore: nil, classRank: 3, gradeRank: nil, wrongCount: nil)
        XCTAssertEqual(try repo.merge([original]).inserted.count, 1)
        var dated = original
        dated.uploadTime = Date(timeIntervalSince1970: 1000)
        let change = try repo.merge([dated])
        XCTAssertEqual(change.revised.count, 0)
        XCTAssertEqual(change.unchanged.count, 1)
        XCTAssertEqual(try repo.all(childID: "child").first?.uploadTime, dated.uploadTime)
    }

    func testSamePaperCorrectionUpdatesInsteadOfInserting() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let upstream = RevisionStub()
        let sync = SyncPapers(upstream: upstream, repository: repo, credentialStore: FixtureCredentials())
        let initial = try await sync.run(childID: "child", year: 2026)
        XCTAssertEqual(initial.inserted, 1)
        await upstream.correct()
        let next = try await sync.run(childID: "child", year: 2026)
        XCTAssertEqual(next.inserted, 0)
        XCTAssertEqual(next.revised, 1)
        let papers = try repo.all(childID: "child")
        XCTAssertEqual(papers.count, 1)
        XCTAssertEqual(papers.first?.rawScore, 76)
        XCTAssertEqual(papers.first?.classRank, 12)
    }
}

private struct FixtureCredentials: CredentialStoring {
    func load() throws -> SchoolSession? { SchoolSession(accessToken: "fixture", refreshToken: "fixture", authorizationID: "fixture") }
    func save(_ session: SchoolSession) throws {}
    func clear() throws {}
}

private actor RevisionStub: SchoolPaperFetching {
    private var corrected = false
    private let paper = SchoolPaper(answerUID: "answer-1", subjectID: 5, title: "化学期中",
                                    uploadTime: Date(timeIntervalSince1970: 1000), listScore: nil)
    func correct() { corrected = true }
    func children(accessToken: String) async throws -> [SchoolChild] { [SchoolChild(id: "child", name: "同学")] }
    func years(childID: String, accessToken: String) async throws -> [Int] { [2026] }
    func latest(childID: String, accessToken: String) async throws -> SchoolPaper? { paper }
    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper] {
        subjectID == 5 ? [paper] : []
    }
    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot {
        PaperSnapshot(key: PaperKey(childID: childID, answerUID: paper.answerUID), subjectID: 5, title: paper.title,
                      rawScore: corrected ? 76 : 72, degreeScore: corrected ? 64 : 61,
                      classRank: corrected ? 12 : 18, gradeRank: corrected ? 240 : 320, wrongCount: 8)
    }
}
