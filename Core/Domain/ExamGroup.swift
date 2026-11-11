import Foundation

struct ExamGroup: Identifiable, Equatable, Sendable {
    let id: String
    let childID: String
    var name: String
    var classRank: Int?
    var gradeRank: Int?
    var reflection: String = ""
    var note: String = ""
}

enum ScoreBasis: String, Sendable { case raw, degree, unconfirmed }

struct ExamMembership: Equatable, Sendable {
    let paper: PaperKey
    let examID: String
    let countsInTotal: Bool
    var scoreBasis: ScoreBasis = .raw
}

enum ExamTotal: Equatable, Sendable {
    case noSelection
    case missing(Int)
    case available(Decimal, Int)
}

struct CalculateExamTotal {
    func callAsFunction(_ papers: [PaperSnapshot], memberships: [ExamMembership]) -> ExamTotal {
        let chosen = memberships.filter(\.countsInTotal)
        guard !chosen.isEmpty else { return .noSelection }
        let indexed = Dictionary(uniqueKeysWithValues: papers.map { ($0.key, $0) })
        var sum: Decimal = 0
        var missing = 0
        for item in chosen {
            guard item.scoreBasis != .unconfirmed, let paper = indexed[item.paper], let score = item.scoreBasis == .raw ? paper.rawScore : paper.degreeScore else {
                missing += 1; continue
            }
            sum += score
        }
        return missing == 0 ? .available(sum, chosen.count) : .missing(missing)
    }
}
