import Foundation

struct ScoreDistribution: Codable, Equatable, Sendable {
    struct Bin: Codable, Equatable, Sendable {
        let interval: String
        let count: Int
        enum CodingKeys: String, CodingKey { case interval = "dis", count = "number" }
    }
    struct Population: Codable, Equatable, Sendable {
        let bins: [Bin]
        let highest: Decimal?
        let lowest: Decimal?
        enum CodingKeys: String, CodingKey { case bins = "score_dis", highest = "highest_score", lowest = "lowest_score" }
    }
    let studentInterval: String?
    let classroom: Population?
    let grade: Population?
    enum CodingKeys: String, CodingKey { case studentInterval = "student_dis", classroom = "class", grade }
}
struct DifficultyAnalysis: Codable, Equatable, Sendable {
    struct Level: Codable, Equatable, Sendable { let full: Decimal?; let lost: Decimal?; let rate: Double? }
    let levels: [String: Level]?
}
struct KnowledgeAnalysis: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        let name: String
        let student: Double?
        let classroom: Double?
        enum CodingKeys: String, CodingKey { case name, student, classroom = "class" }
    }
    var knowledges: [Item]?
    let pageCount: Int?
    enum CodingKeys: String, CodingKey { case knowledges, pageCount = "page_count" }
}
struct PaperAnalysis: Codable, Equatable, Sendable {
    let key: PaperKey
    var checkedAt: Date
    var distribution: ScoreDistribution? = nil
    var difficulty: DifficultyAnalysis? = nil
    var knowledge: KnowledgeAnalysis? = nil
    var sourceSnapshot: PaperSnapshot? = nil
    var distributionCheckedAt: Date? = nil
    var difficultyCheckedAt: Date? = nil
    var knowledgeCheckedAt: Date? = nil
}
protocol PaperAnalysisStoring: Sendable {
    func analysis(for key: PaperKey) throws -> PaperAnalysis?
    func saveAnalysis(_ value: PaperAnalysis) throws
}
