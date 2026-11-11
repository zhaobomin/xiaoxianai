import XCTest
@testable import XiaoXian

final class StorageTests: XCTestCase {
    func testDatabaseRollsBackFailedTransaction() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try Database(url: root.appending(path: "cache.sqlite"))
        XCTAssertThrowsError(try database.transaction {
            try database.execute("INSERT INTO metadata VALUES ('test','first')")
            try database.execute("INSERT INTO metadata VALUES ('test','duplicate')")
        })
        try database.transaction { try database.execute("INSERT INTO metadata VALUES ('test','after-rollback')") }
    }

    func testStaleScanStateCannotOverwriteNewerPaperCheck() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "cache.sqlite")))
        var old = PaperSyncState()
        old.checks["paper"] = PaperCheckState(year: 2024, checkedAt: Date(timeIntervalSince1970: 100))
        try repo.saveSyncState(old, childID: "child")
        var newer = old
        newer.checks["paper"] = PaperCheckState(year: 2024, checkedAt: Date(timeIntervalSince1970: 200))
        try repo.saveSyncState(newer, childID: "child")
        old.checks["other"] = PaperCheckState(year: 2026)
        try repo.saveSyncState(old, childID: "child")
        XCTAssertEqual(try repo.syncState(childID: "child").checks["paper"]?.checkedAt, Date(timeIntervalSince1970: 200))
        XCTAssertNotNil(try repo.syncState(childID: "child").checks["other"])
    }

    func testNoticeFailureRollsBackScoreAndPendingRemoval() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try Database(url: root.appending(path: "cache.sqlite"))
        let repo = try SQLitePaperRepository(database: database)
        let paper = SchoolPaper(answerUID: "paper", subjectID: 1, title: "测试卷", uploadTime: Date(), listScore: 90)
        let snapshot = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "paper"), subjectID: 1,
            title: "测试卷", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)
        try repo.stage([paper], childID: "child")
        try database.execute("CREATE TRIGGER reject_notice BEFORE INSERT ON metadata BEGIN SELECT RAISE(ABORT, 'fixture'); END")
        XCTAssertThrowsError(try repo.complete(paper, childID: "child", snapshot: snapshot))
        XCTAssertTrue(try repo.all(childID: "child").isEmpty)
        XCTAssertEqual(try repo.pending(childID: "child").count, 1)
        try database.execute("DROP TRIGGER reject_notice")
        _ = try repo.complete(paper, childID: "child", snapshot: snapshot)
        let notice = try XCTUnwrap(repo.syncState(childID: "child").notice)
        XCTAssertEqual(notice.inserted, 1)
        var stale = try repo.syncState(childID: "child")
        try repo.acknowledgeUpdates(childID: "child", noticeID: notice.id)
        stale.discoveredAt = Date()
        try repo.saveSyncState(stale, childID: "child")
        XCTAssertNil(try repo.syncState(childID: "child").notice)
        XCTAssertTrue(try repo.pending(childID: "child").isEmpty)
        let revised = PaperSnapshot(key: snapshot.key, subjectID: 1, title: "测试卷", rawScore: 95,
            degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)
        _ = try repo.complete(paper, childID: "child", snapshot: revised)
        let newer = try XCTUnwrap(repo.syncState(childID: "child").notice)
        XCTAssertNotEqual(newer.id, notice.id)
        try repo.acknowledgeUpdates(childID: "child", noticeID: notice.id)
        XCTAssertEqual(try repo.syncState(childID: "child").notice?.id, newer.id)
        XCTAssertEqual(newer.revised, 1)
        XCTAssertEqual(try repo.all(childID: "child").count, 1)
    }

    func testInterruptedVersionCleanupPreservesCommittedAndResumablePages() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try PrivateImageStore(root: root)
        let bytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/BvsAAAAASUVORK5CYII=")!
        let live = "paper-v-" + UUID().uuidString
        let orphan = "paper-v-" + UUID().uuidString
        let liveQuestions = "paper-questions-" + UUID().uuidString
        let orphanQuestions = "paper-questions-" + UUID().uuidString
        for id in ["paper", live, orphan, "other-v-keep", liveQuestions, orphanQuestions, "paper-questions-not-a-version"] {
            _ = try store.save(bytes, childID: "child", answerUID: id, page: 1)
        }
        _ = try store.save(bytes, childID: "other-child", answerUID: orphan, page: 1)
        try store.removeUncommittedVersions(childID: "child", answerUID: "paper",
                                           keeping: live, keepingQuestions: liveQuestions)
        XCTAssertEqual(try store.pages(childID: "child", answerUID: "paper"), [1])
        XCTAssertEqual(try store.pages(childID: "child", answerUID: live), [1])
        XCTAssertTrue(try store.pages(childID: "child", answerUID: orphan).isEmpty)
        XCTAssertEqual(try store.pages(childID: "child", answerUID: "other-v-keep"), [1])
        XCTAssertEqual(try store.pages(childID: "other-child", answerUID: orphan), [1])
        // 逐题图片目录同样只保留当前版本；非 UUID 后缀的学校 ID 不是版本目录，不能删。
        XCTAssertEqual(try store.pages(childID: "child", answerUID: liveQuestions), [1])
        XCTAssertTrue(try store.pages(childID: "child", answerUID: orphanQuestions).isEmpty)
        XCTAssertEqual(try store.pages(childID: "child", answerUID: "paper-questions-not-a-version"), [1])
    }

    func testImagePersistsAndReportsSize() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try PrivateImageStore(root: root)
        let bytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/BvsAAAAASUVORK5CYII=")!
        let url = try store.save(bytes, childID: "child", answerUID: "paper", page: 1)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertEqual(try store.size(), Int64(bytes.count))
        let replacement = bytes
        let updated = try store.save(replacement, childID: "child", answerUID: "paper", page: 1)
        XCTAssertEqual(try Data(contentsOf: updated), replacement)
        XCTAssertEqual(try store.size(), Int64(bytes.count))
    }
}
