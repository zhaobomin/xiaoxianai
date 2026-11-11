import XCTest
@testable import XiaoXian

final class ExamRulesTests: XCTestCase {
    @MainActor
    func testFailedChildSwitchDoesNotExposePreviousChildExams() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try Database(url: root.appending(path: "exam.sqlite"))
        let store = try SQLiteExamRepository(database: database)
        let papers = try SQLitePaperRepository(database: database)
        _ = try store.create(childID: "a", name: "A的考试")
        let model = ExamModel(store: store, papers: papers)
        model.load(childID: "a")
        XCTAssertEqual(model.groups.count, 1)
        try database.execute("DROP TABLE exams")
        model.load(childID: "b")
        XCTAssertTrue(model.groups.isEmpty)
        XCTAssertTrue(model.memberships.isEmpty)
        XCTAssertTrue(model.snapshots.isEmpty)
        XCTAssertNotNil(model.error)
    }

    func testManualImportRetainsDestinationConflictAndRetriesIdempotently() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SQLiteExamRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let key = PaperKey(childID: "c", answerUID: "p")
        let current = try store.create(childID: "c", name: "当前", papers: [key])
        try store.setIncluded(key, included: true)
        let imported = ExamGroup(id: "old", childID: "c", name: "旧考试", classRank: 8, gradeRank: 80)
        let second = PaperKey(childID: "c", answerUID: "q")
        let items = [ExamMembership(paper: key, examID: "old", countsInTotal: false),
                     ExamMembership(paper: second, examID: "old", countsInTotal: true, scoreBasis: .degree)]
        try store.importManualWork(groups: [imported], memberships: items)
        try store.importManualWork(groups: [imported], memberships: items)
        XCTAssertEqual(try store.groups(childID: "c").count, 2)
        XCTAssertEqual(try store.groups(childID: "c").first { $0.id == "old" }, imported)
        let memberships = try store.memberships(childID: "c")
        XCTAssertEqual(memberships.first { $0.paper == key }?.examID, current.id)
        XCTAssertEqual(memberships.first { $0.paper == second }?.scoreBasis, .degree)
        XCTAssertEqual(memberships.first { $0.paper == second }?.countsInTotal, true)
    }

    func testManualImportIDCollisionRollsBackWholeBatch() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SQLiteExamRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let current = try store.create(childID: "c", name: "当前")
        let newGroup = ExamGroup(id: "new", childID: "c", name: "新", classRank: nil, gradeRank: nil)
        var conflict = current
        conflict.name = "冲突"
        XCTAssertThrowsError(try store.importManualWork(groups: [newGroup, conflict], memberships: []))
        XCTAssertEqual(try store.groups(childID: "c"), [current])
    }

    func testLegacyMembershipRequiresBasisConfirmationAndPreservesRanks() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try Database(url: root.appending(path: "legacy.sqlite"))
        try database.execute("CREATE TABLE exam_papers(child_id TEXT NOT NULL, answer_uid TEXT NOT NULL, exam_id TEXT NOT NULL, included INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(child_id,answer_uid))")
        try database.execute("INSERT INTO exam_papers VALUES('c','p','e',1)")
        let store = try SQLiteExamRepository(database: database)
        try database.execute("INSERT INTO exams(id,child_id,name,class_rank,grade_rank) VALUES('e','c','期中',8,80)")
        let membership = try XCTUnwrap(store.memberships(childID: "c").first)
        XCTAssertEqual(membership.scoreBasis.rawValue, "unconfirmed")
        XCTAssertTrue(membership.countsInTotal)
        let paper = PaperSnapshot(key: membership.paper, subjectID: 4, title: "卷", rawScore: 50,
            degreeScore: 45, classRank: nil, gradeRank: nil, wrongCount: nil)
        XCTAssertEqual(CalculateExamTotal()([paper], memberships: [membership]), .missing(1))
        try store.setScoreBasis(membership.paper, basis: .degree)
        let reopened = try SQLiteExamRepository(database: database)
        XCTAssertEqual(CalculateExamTotal()([paper], memberships: try reopened.memberships(childID: "c")), .available(45, 1))
        XCTAssertEqual(try reopened.groups(childID: "c").first?.gradeRank, 80)
    }

    func testExplicitScoreBasisPersistsAndDoesNotGuessBySubject() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try Database(url: root.appending(path: "exam.sqlite"))
        let store = try SQLiteExamRepository(database: database)
        let key = PaperKey(childID: "c", answerUID: "p")
        _ = try store.create(childID: "c", name: "测试", papers: [key])
        try store.setIncluded(key, included: true)
        let paper = PaperSnapshot(key: key, subjectID: 4, title: "测试卷", rawScore: 50,
            degreeScore: 45, classRank: nil, gradeRank: nil, wrongCount: nil)
        XCTAssertEqual(CalculateExamTotal()([paper], memberships: try store.memberships(childID: "c")), .available(50, 1))
        try store.setScoreBasis(key, basis: .degree)
        let reopened = try SQLiteExamRepository(database: database)
        XCTAssertEqual(try reopened.memberships(childID: "c").first?.scoreBasis, .degree)
        XCTAssertEqual(CalculateExamTotal()([paper], memberships: try reopened.memberships(childID: "c")), .available(45, 1))
    }

    func testManualMembershipRanksAndCorrectionStayIndependent() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "data.sqlite")
        let papers = try SQLitePaperRepository(database: Database(url: url))
        let exams = try SQLiteExamRepository(database: Database(url: url))
        let key = PaperKey(childID: "child", answerUID: "a")
        let first = PaperSnapshot(key: key, subjectID: 1, title: "语文", rawScore: 90,
                                  degreeScore: nil, classRank: 8, gradeRank: nil, wrongCount: nil)
        _ = try papers.merge([first])
        let group = try exams.create(childID: "child", name: "期中")
        try exams.move([key], to: group.id)
        try exams.setIncluded(key, included: true)
        try exams.setRanks(examID: group.id, childID: "child", classRank: 10, gradeRank: 70)
        XCTAssertEqual(CalculateExamTotal()(try papers.all(childID: "child"), memberships: try exams.memberships(childID: "child")), .available(90, 1))
        let corrected = PaperSnapshot(key: key, subjectID: 1, title: "语文", rawScore: 95,
                                  degreeScore: nil, classRank: 7, gradeRank: nil, wrongCount: nil)
        XCTAssertEqual(try papers.merge([corrected]).revised, [key])
        XCTAssertEqual(CalculateExamTotal()(try papers.all(childID: "child"), memberships: try exams.memberships(childID: "child")), .available(95, 1))
        XCTAssertEqual(try exams.groups(childID: "child").first?.classRank, 10)
        XCTAssertEqual(try exams.memberships(childID: "child").first?.countsInTotal, true)
        try exams.move([key], to: nil)
        XCTAssertTrue(try exams.memberships(childID: "child").isEmpty)
        XCTAssertEqual(try papers.all(childID: "child").count, 1)
    }

    func testMovingToAnotherExamResetsIncludedAndPersistsAcrossReopen() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "data.sqlite")
        let key = PaperKey(childID: "child", answerUID: "one")
        do {
            let store = try SQLiteExamRepository(database: Database(url: url))
            let first = try store.create(childID: "child", name: "期中")
            let second = try store.create(childID: "child", name: "月考")
            try store.move([key], to: first.id)
            try store.setIncluded(key, included: true)
            try store.move([key], to: first.id)
            XCTAssertTrue(try XCTUnwrap(store.memberships(childID: "child").first).countsInTotal)
            try store.move([key], to: second.id)
            XCTAssertFalse(try XCTUnwrap(store.memberships(childID: "child").first).countsInTotal)
            try store.setRanks(examID: second.id, childID: "child", classRank: 5, gradeRank: nil)
        }
        let reopened = try SQLiteExamRepository(database: Database(url: url))
        XCTAssertEqual(try reopened.memberships(childID: "child").count, 1)
        XCTAssertEqual(try reopened.groups(childID: "child").first?.classRank, 5)
        let moved = try XCTUnwrap(reopened.memberships(childID: "child").first)
        try reopened.delete(examID: moved.examID, childID: "child")
        XCTAssertTrue(try reopened.memberships(childID: "child").isEmpty)
    }

    func testBatchMoveFailureRollsBackMembershipBasisAndKeepsContent() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try Database(url: root.appending(path: "data.sqlite"))
        let store = try SQLiteExamRepository(database: database)
        let content = try SQLitePaperContentRepository(database: database)
        let keys = ["a", "b"].map { PaperKey(childID: "c", answerUID: $0) }
        let first = try store.create(childID: "c", name: "期中", papers: keys)
        let second = try store.create(childID: "c", name: "月考")
        try store.setScoreBasis(keys[0], basis: .degree)
        try store.setIncluded(keys[0], included: true)
        try store.setRanks(examID: first.id, childID: "c", classRank: 8, gradeRank: 80)
        try content.save(PaperContent(key: keys[0], wrongQuestions: [], pages: [1], checkedAt: Date()))
        try database.execute("CREATE TRIGGER reject_move BEFORE UPDATE ON exam_papers WHEN NEW.answer_uid='b' BEGIN SELECT RAISE(ABORT, 'fixture'); END")
        XCTAssertThrowsError(try store.move(keys, to: second.id))
        let unchanged = try store.memberships(childID: "c")
        XCTAssertTrue(unchanged.allSatisfy { $0.examID == first.id })
        XCTAssertEqual(unchanged.first { $0.paper == keys[0] }?.scoreBasis, .degree)
        XCTAssertEqual(unchanged.first { $0.paper == keys[0] }?.countsInTotal, true)
        try database.execute("DROP TRIGGER reject_move")
        try store.move(keys, to: second.id)
        let moved = try store.memberships(childID: "c")
        XCTAssertTrue(moved.allSatisfy { $0.examID == second.id && !$0.countsInTotal })
        XCTAssertEqual(moved.first { $0.paper == keys[0] }?.scoreBasis, .degree)
        XCTAssertEqual(try store.groups(childID: "c").first { $0.id == first.id }?.gradeRank, 80)
        try store.delete(examID: second.id, childID: "c")
        XCTAssertTrue(try store.memberships(childID: "c").isEmpty)
        XCTAssertEqual(try content.content(for: keys[0])?.pages, [1])
    }

    func testCreateAndBatchAssignmentRollBackTogetherOnWriteFailure() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try Database(url: root.appending(path: "data.sqlite"))
        let store = try SQLiteExamRepository(database: database)
        try database.execute("CREATE TRIGGER reject_second BEFORE INSERT ON exam_papers WHEN NEW.answer_uid='b' BEGIN SELECT RAISE(ABORT, 'fixture'); END")
        let keys = ["a", "b"].map { PaperKey(childID: "child", answerUID: $0) }
        XCTAssertThrowsError(try store.create(childID: "child", name: "期中", papers: keys))
        XCTAssertTrue(try store.groups(childID: "child").isEmpty)
        XCTAssertTrue(try store.memberships(childID: "child").isEmpty)
        try database.execute("DROP TRIGGER reject_second")
        let group = try store.create(childID: "child", name: "期中", papers: keys)
        XCTAssertEqual(try store.memberships(childID: "child").map(\.examID), [group.id, group.id])
        XCTAssertFalse(try store.memberships(childID: "child").contains { $0.countsInTotal })
    }

    func testNinePaperExamSurvivesReopenCorrectionAndDeletionWithoutLosingScores() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "data.sqlite")
        let snapshots = (1...9).map { subject in
            PaperSnapshot(key: PaperKey(childID: "child", answerUID: "paper-\(subject)"), subjectID: subject,
                title: "学校原始标题 \(subject)", rawScore: subject == 1 ? 0 : 90,
                degreeScore: subject > 3 ? 60 : nil, classRank: nil, gradeRank: nil, wrongCount: nil)
        }
        let id: String
        do {
            let papers = try SQLitePaperRepository(database: Database(url: url))
            let exams = try SQLiteExamRepository(database: Database(url: url))
            _ = try papers.merge(snapshots)
            let group = try exams.create(childID: "child", name: "家长整理期中", papers: snapshots.map(\.key))
            id = group.id
            for paper in snapshots {
                try exams.setIncluded(paper.key, included: true)
                try exams.setScoreBasis(paper.key, basis: paper.subjectID > 3 ? .degree : .raw)
            }
            try exams.setRanks(examID: id, childID: "child", classRank: 8, gradeRank: 80)
            XCTAssertEqual(CalculateExamTotal()(try papers.all(childID: "child"), memberships: try exams.memberships(childID: "child")), .available(540, 9))
        }
        let papers = try SQLitePaperRepository(database: Database(url: url))
        let exams = try SQLiteExamRepository(database: Database(url: url))
        let corrected = PaperSnapshot(key: snapshots[0].key, subjectID: 1, title: snapshots[0].title,
            rawScore: 10, degreeScore: nil, classRank: 1, gradeRank: 10, wrongCount: nil)
        _ = try papers.merge([corrected])
        XCTAssertEqual(CalculateExamTotal()(try papers.all(childID: "child"), memberships: try exams.memberships(childID: "child")), .available(550, 9))
        XCTAssertEqual(try exams.groups(childID: "child").first?.classRank, 8)
        XCTAssertEqual(try exams.groups(childID: "child").first?.gradeRank, 80)
        try exams.setIncluded(snapshots[1].key, included: false)
        XCTAssertEqual(try exams.groups(childID: "child").first?.gradeRank, 80)
        try exams.delete(examID: id, childID: "child")
        XCTAssertTrue(try exams.memberships(childID: "child").isEmpty)
        XCTAssertEqual(try papers.all(childID: "child").count, 9)
    }

    func testTwoPapersSameSubjectAndMissingScore() throws {
        let keys = ["a", "b"].map { PaperKey(childID: "c", answerUID: $0) }
        let papers = [PaperSnapshot(key: keys[0], subjectID: 4, title: "物理一", rawScore: 50, degreeScore: 45, classRank: nil, gradeRank: nil, wrongCount: nil),
                      PaperSnapshot(key: keys[1], subjectID: 4, title: "物理二", rawScore: 60, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)]
        let selections = keys.map { ExamMembership(paper: $0, examID: "e", countsInTotal: true, scoreBasis: .degree) }
        XCTAssertEqual(CalculateExamTotal()(papers, memberships: selections), .missing(1))
        XCTAssertEqual(CalculateExamTotal()(papers, memberships: [selections[0]]), .available(45, 1))
    }
}
