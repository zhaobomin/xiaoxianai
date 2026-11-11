import XCTest
@testable import XiaoXian

final class PaperReconcilerTests: XCTestCase {
    func testCorrectedScoreAndRanksReplaceSamePaper() {
        let key = PaperKey(childID: "child-a", answerUID: "answer-1")
        let old = sample(key: key, score: 72, classRank: 18, gradeRank: 320)
        let corrected = sample(key: key, score: 76, classRank: 12, gradeRank: 240)
        var stored = [key: old]

        let result = PaperReconciler().merge([corrected], into: &stored)

        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored[key], corrected)
        XCTAssertEqual(result.revised, [key])
        XCTAssertTrue(result.inserted.isEmpty)
    }

    func testSamePaperSecondRefreshIsIdempotent() {
        let key = PaperKey(childID: "child-a", answerUID: "answer-1")
        let paper = sample(key: key, score: 76, classRank: 12, gradeRank: 240)
        var stored = [key: paper]
        let result = PaperReconciler().merge([paper], into: &stored)
        XCTAssertEqual(result.unchanged, [key])
        XCTAssertTrue(result.revised.isEmpty)
    }

    func testSameAnswerUIDForDifferentChildDoesNotOverwrite() {
        let first = PaperKey(childID: "child-a", answerUID: "answer-1")
        let second = PaperKey(childID: "child-b", answerUID: "answer-1")
        var stored = [first: sample(key: first, score: 72, classRank: 18, gradeRank: 320)]
        let result = PaperReconciler().merge([sample(key: second, score: 80, classRank: 5, gradeRank: 100)], into: &stored)
        XCTAssertEqual(stored.count, 2)
        XCTAssertEqual(result.inserted, [second])
    }

    private func sample(key: PaperKey, score: Decimal, classRank: Int, gradeRank: Int) -> PaperSnapshot {
        PaperSnapshot(key: key, subjectID: 5, title: "化学期中", rawScore: score, degreeScore: nil,
                      classRank: classRank, gradeRank: gradeRank, wrongCount: 8)
    }
}
