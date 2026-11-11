import Foundation

protocol ExamStoring: Sendable {
    func saveDraft(original: ExamGroup, expected: [ExamMembership], updated: ExamGroup, members: [ExamMembership]) throws
    func setReflection(examID: String, childID: String, reflection: String, note: String) throws
    func groups(childID: String) throws -> [ExamGroup]
    func memberships(childID: String) throws -> [ExamMembership]
    func create(childID: String, name: String) throws -> ExamGroup
    func create(childID: String, name: String, papers: [PaperKey]) throws -> ExamGroup
    func rename(examID: String, childID: String, name: String) throws
    func update(examID: String, childID: String, name: String, classRank: Int?, gradeRank: Int?) throws
    func setRanks(examID: String, childID: String, classRank: Int?, gradeRank: Int?) throws
    func move(_ papers: [PaperKey], to examID: String?) throws
    func setScoreBasis(_ paper: PaperKey, basis: ScoreBasis) throws
    func setIncluded(_ paper: PaperKey, included: Bool) throws
    func delete(examID: String, childID: String) throws
}
