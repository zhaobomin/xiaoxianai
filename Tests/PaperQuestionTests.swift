import XCTest
@testable import XiaoXian

final class PaperQuestionTests: XCTestCase {
    func testSummaryDoesNotCountParentTwiceOrSumOptionalQuestions() {
        let parent = PaperQuestion(number: "1", name: "1", score: 3, fullMark: 5, questionType: nil, knowledge: [], rightAnswer: nil, studentAnswer: nil)
        var child = PaperQuestion(number: "1.1", name: "1.1", score: 3, fullMark: 5, questionType: nil, knowledge: [], rightAnswer: nil, studentAnswer: nil)
        XCTAssertEqual(QuestionSummary([parent, child]).score, 3)
        XCTAssertEqual(QuestionSummary([parent, child]).partial, 1)
        child.optional = true
        XCTAssertNil(QuestionSummary([child]).score)
    }

    func testPartialAndInvalidScoresAreHonest() {
        let q = PaperQuestion(number: "1", name: "1", score: 2, fullMark: 4, questionType: nil, knowledge: [], rightAnswer: nil, studentAnswer: nil)
        XCTAssertEqual(q.lost, 2)
        XCTAssertEqual(q.status, "部分得分")
        let invalid = PaperQuestion(number: "2", name: "2", score: 5, fullMark: 4, questionType: nil, knowledge: [], rightAnswer: nil, studentAnswer: nil)
        XCTAssertNil(invalid.lost)
        XCTAssertEqual(invalid.status, "待核对")
    }

    func testDraftSaveIsAtomicAndRejectsStaleManualWork() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SQLiteExamRepository(database: Database(url: root.appending(path: "draft.sqlite")))
        let key = PaperKey(childID: "c", answerUID: "p")
        let original = try store.create(childID: "c", name: "原名", papers: [key])
        let expected = try store.memberships(childID: "c")
        var updated = original; updated.name = "新名"; updated.classRank = 8
        let chosen = ExamMembership(paper: key, examID: original.id, countsInTotal: true, scoreBasis: .degree)
        try store.saveDraft(original: original, expected: expected, updated: updated, members: [chosen])
        XCTAssertEqual(try store.groups(childID: "c").first, updated)
        XCTAssertEqual(try store.memberships(childID: "c"), [chosen])
        XCTAssertThrowsError(try store.saveDraft(original: original, expected: expected, updated: original, members: []))
        XCTAssertEqual(try store.memberships(childID: "c"), [chosen])
    }
}
