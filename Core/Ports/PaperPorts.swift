import Foundation

struct SchoolChild: Sendable, Decodable {
    let id: String
    let name: String
}

struct SchoolPaper: Sendable, Codable {
    let answerUID: String
    let subjectID: Int
    let title: String
    let uploadTime: Date
    let listScore: Decimal?
}

protocol SchoolPaperFetching: Sendable {
    func children(accessToken: String) async throws -> [SchoolChild]
    func years(childID: String, accessToken: String) async throws -> [Int]
    func latest(childID: String, accessToken: String) async throws -> SchoolPaper?
    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper]
    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot
}

protocol PaperStoring: Sendable {
    func syncState(childID: String) throws -> PaperSyncState
    func saveSyncState(_ state: PaperSyncState, childID: String) throws
    func acknowledgeUpdates(childID: String, noticeID: UUID) throws
    func contentPaused(childID: String) throws -> Bool
    func setContentPaused(_ paused: Bool, childID: String) throws
    func cachedChildren() throws -> [SchoolChild]
    func saveChildren(_ children: [SchoolChild]) throws
    func all(childID: String) throws -> [PaperSnapshot]
    func merge(_ snapshots: [PaperSnapshot]) throws -> PaperMergeResult
    func pending(childID: String) throws -> [SchoolPaper]
    func stage(_ papers: [SchoolPaper], childID: String) throws
    func complete(_ paper: SchoolPaper, childID: String, snapshot: PaperSnapshot) throws -> PaperMergeResult
}
