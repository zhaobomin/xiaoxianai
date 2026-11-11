import XCTest
@testable import XiaoXian

final class AccountLocationTests: XCTestCase {
    func testRecoveryDoesNotRestoreContentExplicitlyClearedInCurrentAccount() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let current = root.appending(path: "current"), legacy = root.appending(path: "legacy")
        let destination = root.appending(path: "recovered")
        let key = PaperKey(childID: "c", answerUID: "p")
        let paper = PaperSnapshot(key: key, subjectID: 1, title: "fixture", rawScore: 90,
            degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
        let currentDB = try Database(url: current.appending(path: "papers.sqlite"))
        _ = try SQLitePaperRepository(database: currentDB).merge([paper])
        try SQLitePaperContentRepository(database: currentDB).setAutomaticDownload(false, for: key)
        let oldDB = try Database(url: legacy.appending(path: "papers.sqlite"))
        let oldPapers = try SQLitePaperRepository(database: oldDB)
        try oldPapers.saveChildren([SchoolChild(id: "c", name: "fixture")])
        _ = try oldPapers.merge([paper])
        try SQLitePaperContentRepository(database: oldDB).save(PaperContent(key: key, wrongQuestions: [], pages: [1], checkedAt: Date()))
        let bytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/BvsAAAAASUVORK5CYII=")!
        _ = try PrivateImageStore(root: legacy.appending(path: "paper-images")).save(bytes, childID: "c", answerUID: "p", page: 1)
        try RecoveredAccountBuilder().build(current: current, legacy: legacy, destination: destination, childIDs: ["c"])
        let content = try SQLitePaperContentRepository(database: Database(url: destination.appending(path: "papers.sqlite")))
        XCTAssertFalse(try content.automaticDownloadAllowed(for: key))
        XCTAssertNil(try content.content(for: key))
        XCTAssertEqual(try PrivateImageStore(root: destination.appending(path: "paper-images")).size(), 0)
    }

    func testRecoveryRejectsUnverifiedChildRecordsAndLeavesSourcesIntact() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let current = root.appending(path: "current"), legacy = root.appending(path: "legacy")
        let destination = root.appending(path: "recovered")
        let currentDB = try Database(url: current.appending(path: "papers.sqlite"))
        let currentPapers = try SQLitePaperRepository(database: currentDB)
        try currentPapers.saveChildren([SchoolChild(id: "verified", name: "fixture")])
        let other = PaperSnapshot(key: PaperKey(childID: "other", answerUID: "p"), subjectID: 1,
            title: "fixture", rawScore: 80, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
        _ = try currentPapers.merge([other])
        let old = try SQLitePaperRepository(database: Database(url: legacy.appending(path: "papers.sqlite")))
        try old.saveChildren([SchoolChild(id: "verified", name: "fixture")])
        XCTAssertThrowsError(try RecoveredAccountBuilder().build(current: current, legacy: legacy,
            destination: destination, childIDs: ["verified"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(try currentPapers.all(childID: "other"), [other])
    }

    func testRecoveryBuilderKeepsCurrentScoresAndMergesLegacyManualWorkAndImages() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let current = root.appending(path: "current"), legacy = root.appending(path: "legacy")
        let destination = root.appending(path: "recovered")
        let key = PaperKey(childID: "c", answerUID: "p")
        func paper(_ score: Decimal) -> PaperSnapshot {
            PaperSnapshot(key: key, subjectID: 1, title: "fixture", rawScore: score,
                degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
        }
        let currentDB = try Database(url: current.appending(path: "papers.sqlite"))
        let currentPapers = try SQLitePaperRepository(database: currentDB)
        _ = try currentPapers.merge([paper(95)])
        let legacyDB = try Database(url: legacy.appending(path: "papers.sqlite"))
        let legacyPapers = try SQLitePaperRepository(database: legacyDB)
        try legacyPapers.saveChildren([SchoolChild(id: "c", name: "fixture")])
        _ = try legacyPapers.merge([paper(80)])
        let oldExams = try SQLiteExamRepository(database: legacyDB)
        let group = try oldExams.create(childID: "c", name: "旧场次", papers: [key])
        try oldExams.setRanks(examID: group.id, childID: "c", classRank: 8, gradeRank: 80)
        let bytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/BvsAAAAASUVORK5CYII=")!
        let oldImages = try PrivateImageStore(root: legacy.appending(path: "paper-images"))
        _ = try oldImages.save(bytes, childID: "c", answerUID: "p", page: 1)
        try SQLitePaperContentRepository(database: legacyDB).save(PaperContent(key: key, wrongQuestions: [], pages: [1], checkedAt: Date()))
        try RecoveredAccountBuilder().build(current: current, legacy: legacy, destination: destination, childIDs: ["c"])
        let recovered = try Database(url: destination.appending(path: "papers.sqlite"))
        XCTAssertEqual(try SQLitePaperRepository(database: recovered).all(childID: "c").first?.rawScore, 95)
        XCTAssertEqual(try SQLiteExamRepository(database: recovered).groups(childID: "c").first?.classRank, 8)
        let content = try XCTUnwrap(SQLitePaperContentRepository(database: recovered).content(for: key))
        let images = try PrivateImageStore(root: destination.appending(path: "paper-images"))
        XCTAssertEqual(try images.read(childID: "c", answerUID: XCTUnwrap(content.imageStorageID), page: 1), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appending(path: "legacy-snapshot.sqlite").path))
        XCTAssertEqual(try currentPapers.all(childID: "c").first?.rawScore, 95)
        XCTAssertEqual(try legacyPapers.all(childID: "c").first?.rawScore, 80)
        XCTAssertEqual(try oldImages.read(childID: "c", answerUID: "p", page: 1), bytes)
    }

    func testRecoveryMissingIndexedPageRollsBackDestinationAndKeepsSources() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appending(path: "legacy"), current = root.appending(path: "current")
        let destination = root.appending(path: "recovered")
        let database = try Database(url: legacy.appending(path: "papers.sqlite"))
        let papers = try SQLitePaperRepository(database: database)
        let paper = PaperSnapshot(key: PaperKey(childID: "c", answerUID: "p"), subjectID: 1,
            title: "fixture", rawScore: 80, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
        _ = try papers.merge([paper])
        try papers.saveChildren([SchoolChild(id: "c", name: "fixture")])
        try SQLitePaperContentRepository(database: database).save(PaperContent(key: paper.key,
            wrongQuestions: [], pages: [1], checkedAt: Date()))
        XCTAssertThrowsError(try RecoveredAccountBuilder().build(current: current, legacy: legacy,
            destination: destination, childIDs: ["c"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: current.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.appending(path: "paper-images").path))
        XCTAssertEqual(try papers.all(childID: "c"), [paper])
        // Snapshot migration must not create exam tables in the original source.
        let readOnly = try Database(url: legacy.appending(path: "papers.sqlite"))
        try readOnly.execute("CREATE TABLE exams (sentinel TEXT)")
    }

    func testMissingRecoveredDatabaseFailsWithoutCreatingEmptyStore() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folder = "recovered-" + UUID().uuidString
        let data = try JSONSerialization.data(withJSONObject: ["scope": "account", "folder": folder])
        try data.write(to: root.appending(path: "recovered-account.json"))
        XCTAssertThrowsError(try AccountDataLocations(base: root).folder(scope: "account"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: folder).path))
    }

    func testRecoveryMappingWriteFailureKeepsBothDataLocations() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        try legacy.saveChildren([SchoolChild(id: "child", name: "fixture")])
        let locations = AccountDataLocations(base: root)
        let scoped = try locations.folder(scope: "account")
        let current = try SQLitePaperRepository(database: Database(url: scoped.appending(path: "papers.sqlite")))
        try current.saveChildren([SchoolChild(id: "child", name: "fixture")])
        // A non-file at the mapping destination deterministically simulates a failed commit.
        let blocked = root.appending(path: "recovered-account.json")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        XCTAssertThrowsError(try locations.claimLegacy(scope: "account", verifiedChildIDs: ["child"], confirmedByOwner: true))
        try FileManager.default.removeItem(at: blocked)
        XCTAssertEqual(try locations.folder(scope: "account"), scoped)
        XCTAssertEqual(try current.cachedChildren().map(\.id), ["child"])
        XCTAssertEqual(try legacy.cachedChildren().map(\.id), ["child"])
        XCTAssertTrue(try locations.claimLegacy(scope: "account", verifiedChildIDs: ["child"], confirmedByOwner: true))
        XCTAssertNotEqual(try locations.folder(scope: "account"), scoped)
        XCTAssertTrue(FileManager.default.fileExists(atPath: scoped.appending(path: "papers.sqlite").path))
    }

    func testRestoreDoesNotHideNewManualExams() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let papers = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        try papers.saveChildren([SchoolChild(id: "child", name: "fixture")])
        let locations = AccountDataLocations(base: root)
        let scoped = try locations.folder(scope: "account")
        let exams = try SQLiteExamRepository(database: Database(url: scoped.appending(path: "papers.sqlite")))
        _ = try exams.create(childID: "child", name: "已整理考试")
        XCTAssertTrue(try locations.claimLegacy(scope: "account", verifiedChildIDs: ["child"], confirmedByOwner: true))
        let recovered = try locations.folder(scope: "account")
        XCTAssertNotEqual(recovered, scoped)
        let recoveredExams = try SQLiteExamRepository(database: Database(url: recovered.appending(path: "papers.sqlite")))
        XCTAssertEqual(try recoveredExams.groups(childID: "child").count, 1)
        XCTAssertTrue(try locations.claimLegacy(scope: "account", verifiedChildIDs: ["child"], confirmedByOwner: true))
        XCTAssertEqual(try locations.folder(scope: "account"), recovered)
        XCTAssertFalse(try locations.claimLegacy(scope: "other", verifiedChildIDs: ["child"], confirmedByOwner: true))
        XCTAssertEqual(try exams.groups(childID: "child").count, 1)
    }

    func testLegacyDirectoryCanOnlyBeClaimedOnceByVerifiedMatchingChildren() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let papers = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        try papers.saveChildren([SchoolChild(id: "legacy-child", name: "fixture")])
        let locations = AccountDataLocations(base: root)
        XCTAssertFalse(try locations.claimLegacy(scope: "account-b", verifiedChildIDs: ["other"]))
        XCTAssertFalse(try locations.claimLegacy(scope: "account-a", verifiedChildIDs: ["legacy-child"]))
        XCTAssertTrue(try locations.claimLegacy(scope: "account-a", verifiedChildIDs: ["legacy-child"], confirmedByOwner: true))
        XCTAssertEqual(try locations.folder(scope: "account-a"), root)
        XCTAssertFalse(try locations.claimLegacy(scope: "account-b", verifiedChildIDs: ["legacy-child"]))
        XCTAssertNotEqual(try locations.folder(scope: "account-b"), root)
        XCTAssertEqual(try AccountDataLocations(base: root).folder(scope: "account-a"), root)
        XCTAssertFalse(try locations.claimLegacy(scope: "account-a", verifiedChildIDs: [], confirmedByOwner: true))
        XCTAssertFalse(try locations.claimLegacy(scope: "account-a", verifiedChildIDs: ["other"], confirmedByOwner: true))
    }
}
