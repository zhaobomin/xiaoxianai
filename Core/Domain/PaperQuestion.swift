import Foundation

struct PaperQuestion: Codable, Equatable, Identifiable, Sendable {
    let number: String
    let name: String
    let score: Decimal?
    let fullMark: Decimal?
    let questionType: Int?
    let knowledge: [String]
    let rightAnswer: String?
    let studentAnswer: String?
    var stemImages: [Data]? = nil
    var answerImages: [Data]? = nil
    var solutionImages: [Data]? = nil
    var stemPages: [Int]? = nil
    var answerPages: [Int]? = nil
    var solutionPages: [Int]? = nil
    var optional: Bool? = nil
    var markingNote: String? = nil
    var id: String { number }
    var lost: Decimal? {
        guard let score, let fullMark, score >= 0, fullMark >= score else { return nil }
        return fullMark - score
    }
    var status: String {
        guard let lost else { return "待核对" }
        if lost == 0 { return "满分" }
        return score == 0 ? "未得分" : "部分得分"
    }
}

struct QuestionSummary {
    let full: Int
    let partial: Int
    let zero: Int
    let score: Decimal?
    let maximum: Decimal?
    init(_ questions: [PaperQuestion]) {
        let leaves = questions.filter { q in !questions.contains { $0.number.hasPrefix(q.number + ".") } }
        full = leaves.filter { $0.lost == 0 }.count
        partial = leaves.filter { ($0.lost ?? 0) > 0 && ($0.score ?? 0) > 0 }.count
        zero = leaves.filter { $0.score == 0 && ($0.fullMark ?? 0) > 0 }.count
        let safe = !leaves.isEmpty && leaves.allSatisfy { $0.lost != nil && $0.optional != true }
        score = safe ? leaves.reduce(Decimal.zero) { $0 + ($1.score ?? 0) } : nil
        maximum = safe ? leaves.reduce(Decimal.zero) { $0 + ($1.fullMark ?? 0) } : nil
    }
}
