import XCTest
@testable import XiaoXian

final class ExamReflectionTests: XCTestCase {
    func testReflectionSurvivesRankEditAndDatabaseReopen() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "db")
        let repo = try SQLiteExamRepository(database: Database(url: url))
        let group = try repo.create(childID: "child", name: "期中")
        try repo.setReflection(examID: group.id, childID: "child", reflection: "符合预期", note: "复习节奏合适")
        try repo.update(examID: group.id, childID: "child", name: "期中考试", classRank: 5, gradeRank: 20)
        let reopened = try SQLiteExamRepository(database: Database(url: url))
        let saved = try XCTUnwrap(reopened.groups(childID: "child").first)
        XCTAssertEqual(saved.reflection, "符合预期")
        XCTAssertEqual(saved.note, "复习节奏合适")
        XCTAssertEqual(saved.classRank, 5)
        XCTAssertTrue(try reopened.groups(childID: "other").isEmpty)
    }
}
