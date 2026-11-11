import XCTest
@testable import XiaoXian

final class PaperContentMigrationTests: XCTestCase {
    func testOldContentWithoutSnapshotDecodesAndImagesSurviveReopen() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = PaperKey(childID: "child", answerUID: "answer")
        let content = PaperContent(key: key, wrongQuestions: [WrongQuestion(number: "2.3", score: 2)],
                                   pages: [1], checkedAt: Date(timeIntervalSince1970: 100))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(content)) as? [String: Any])
        json.removeValue(forKey: "sourceSnapshot")
        let decoded = try JSONDecoder().decode(PaperContent.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded, content)
        let url = root.appending(path: "data.sqlite")
        do {
            let store = try SQLitePaperContentRepository(database: Database(url: url))
            try store.save(decoded)
        }
        let reopened = try SQLitePaperContentRepository(database: Database(url: url))
        XCTAssertEqual(try reopened.content(for: key)?.wrongQuestions, content.wrongQuestions)
    }

    func testAutomaticDownloadSuppressionPersistsAndIsIndependentPerPaper() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "data.sqlite")
        let key = PaperKey(childID: "child", answerUID: "one")
        let store = try SQLitePaperContentRepository(database: Database(url: url))
        try store.setAutomaticDownload(false, for: key)
        let reopened = try SQLitePaperContentRepository(database: Database(url: url))
        XCTAssertFalse(try reopened.automaticDownloadAllowed(for: key))
        XCTAssertTrue(try reopened.automaticDownloadAllowed(for: PaperKey(childID: "child", answerUID: "two")))
        try reopened.setAutomaticDownload(true, for: key)
        XCTAssertTrue(try reopened.automaticDownloadAllowed(for: key))
    }

    func testClearingOnePaperKeepsOthers() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root)
        let bytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/BvsAAAAASUVORK5CYII=")!
        _ = try images.save(bytes, childID: "child", answerUID: "one", page: 1)
        _ = try images.save(bytes, childID: "child", answerUID: "two", page: 1)
        try images.clear(childID: "child", answerUID: "one")
        XCTAssertNil(try images.read(childID: "child", answerUID: "one", page: 1))
        XCTAssertEqual(try images.read(childID: "child", answerUID: "two", page: 1), bytes)
    }
}
