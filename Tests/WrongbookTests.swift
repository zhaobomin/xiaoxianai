import XCTest
@testable import XiaoXian

final class WrongbookTests: XCTestCase {
    func testManualStateIsIsolatedAndReplaced() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "db")))
        let key = PaperKey(childID: "a", answerUID: "paper")
        var state = WrongbookState(); state.note = "保留笔记"; state.hidden = true
        try repo.saveWrongbookState(state, paper: key, number: "2.3")
        XCTAssertEqual(try repo.wrongbookState(paper: key, number: "2.3"), state)
        XCTAssertNil(try repo.wrongbookState(paper: PaperKey(childID: "b", answerUID: "paper"), number: "2.3"))
        state.hidden = false
        try repo.saveWrongbookState(state, paper: key, number: "2.3")
        XCTAssertEqual(try repo.wrongbookState(paper: key, number: "2.3")?.note, "保留笔记")
    }
    func testLeafAndUnknownScoring() {
        func q(_ n: String, _ score: Decimal?) -> PaperQuestion { PaperQuestion(number: n, name: n, score: score, fullMark: 4, questionType: nil, knowledge: [], rightAnswer: nil, studentAnswer: nil) }
        XCTAssertEqual(WrongbookRules().questions([q("2",2),q("2.1",1),q("3",nil)]).map(\.number), ["2.1"])
    }
}
