import XCTest
@testable import XiaoXian

final class SQLitePaperRepositoryTests: XCTestCase {
    func testLegacyPapersRemainVisibleBeforeChildrenNetworkRequest() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "data.sqlite")
        let paper = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "old"), subjectID: 1,
                                  title: "语文", rawScore: 90, degreeScore: nil,
                                  classRank: nil, gradeRank: nil, wrongCount: nil)
        let repository = try SQLitePaperRepository(database: Database(url: url))
        _ = try repository.merge([paper])
        XCTAssertEqual(try repository.cachedChildren().map(\.id), ["child"])
        try repository.saveChildren([SchoolChild(id: "child", name: "同学")])
        XCTAssertEqual(try repository.cachedChildren().map(\.name), ["同学"])
        XCTAssertEqual(try repository.all(childID: "child"), [paper])
    }

    func testAuthoritativeEmptyChildrenDoesNotResurrectLegacyPaperOwner() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "data.sqlite")
        let repository = try SQLitePaperRepository(database: Database(url: url))
        let paper = PaperSnapshot(key: PaperKey(childID: "old-child", answerUID: "a"), subjectID: 1,
            title: "历史卷", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)
        _ = try repository.merge([paper])
        try repository.saveChildren([SchoolChild(id: "old-child", name: "孩子")])
        try repository.saveChildren([SchoolChild(id: "new-child", name: "新关联")])
        XCTAssertEqual(try repository.cachedChildren().map(\.id), ["new-child"])
        try repository.saveChildren([])
        let reopened = try SQLitePaperRepository(database: Database(url: url))
        XCTAssertTrue(try reopened.cachedChildren().isEmpty)
        XCTAssertEqual(try reopened.all(childID: "old-child"), [paper])
    }

    func testCorrectionReplacesExistingRowAcrossReopen() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "data.sqlite")
        let key = PaperKey(childID: "child", answerUID: "same-answer")
        let before = PaperSnapshot(key: key, subjectID: 5, title: "化学", rawScore: 72, degreeScore: 61, classRank: 18, gradeRank: 320, wrongCount: 8)
        let after = PaperSnapshot(key: key, subjectID: 5, title: "化学", rawScore: 76, degreeScore: 64, classRank: 12, gradeRank: 240, wrongCount: 6)
        do {
            let repository = try SQLitePaperRepository(database: Database(url: url))
            XCTAssertEqual(try repository.merge([before]).inserted, [key])
            XCTAssertEqual(try repository.merge([after]).revised, [key])
            XCTAssertEqual(try repository.merge([after]).unchanged, [key])
        }
        let reopened = try SQLitePaperRepository(database: Database(url: url))
        XCTAssertEqual(try reopened.all(childID: "child"), [after])
        XCTAssertTrue(try reopened.all(childID: "other-child").isEmpty)
    }
}
