import Foundation
import CryptoKit

struct WrongbookState: Codable, Equatable, Sendable {
    var reviewedFingerprint: String? = nil
    var reviewedAt: Date? = nil
    var hidden = false
    var note = ""
}
struct WrongbookEntry: Identifiable, Sendable {
    let paper: PaperSnapshot
    let question: PaperQuestion
    var state: WrongbookState
    var id: String { paper.key.answerUID + ":" + question.number }
    var corrected: Bool { question.lost == 0 }
    var fingerprint: String {
        let parts = [question.score?.description ?? "", question.fullMark?.description ?? "", question.rightAnswer ?? "", question.studentAnswer ?? "", question.markingNote ?? ""] + question.knowledge
        return SHA256.hash(data: Data(parts.joined(separator: "\u{1f}").utf8)).map { String(format: "%02x", $0) }.joined()
    }
    var reviewed: Bool { state.reviewedFingerprint == fingerprint }
}
protocol WrongbookStoring: Sendable {
    func wrongbookState(paper: PaperKey, number: String) throws -> WrongbookState?
    func saveWrongbookState(_ state: WrongbookState, paper: PaperKey, number: String) throws
}
/// Only verified leaf questions enter the cross-paper book.
struct WrongbookRules {
    func questions(_ questions: [PaperQuestion]) -> [PaperQuestion] {
        questions.filter { q in
            q.lost != nil && !questions.contains { $0.number.hasPrefix(q.number + ".") }
        }
    }
}
