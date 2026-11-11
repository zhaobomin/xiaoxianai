import XCTest
@testable import XiaoXian

final class PaperComparisonTests: XCTestCase {
    func testComparisonFieldsPersistAndCountAsRevision() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "test.sqlite")))
        let original = PaperSnapshot(key: PaperKey(childID: "c", answerUID: "p"), subjectID: 1,
            title: "试卷", rawScore: 100, degreeScore: nil, classRank: 7, gradeRank: 40, wrongCount: 2)
        _ = try repo.merge([original])
        var updated = original
        updated.fullMarks = 150; updated.classMean = 95; updated.gradeMean = 98; updated.degree = "优秀"
        XCTAssertFalse(original.hasSameResult(as: updated))
        _ = try repo.merge([updated])
        let saved = try XCTUnwrap(repo.all(childID: "c").first)
        XCTAssertEqual(saved, updated)
        let decoded = try JSONDecoder().decode(PaperSnapshot.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(decoded.fullMarks, 150)
        XCTAssertEqual(decoded.classMean, 95)
    }
}
