import Foundation

struct WrongQuestion: Codable, Equatable, Identifiable, Sendable {
    let number: String
    let score: Decimal?
    var id: String { number }
}

struct PaperContent: Codable, Equatable, Sendable {
    let key: PaperKey
    let wrongQuestions: [WrongQuestion]
    var questionStorageID: String? = nil
    var questions: [PaperQuestion]? = nil
    let pages: [Int]
    let checkedAt: Date
    var sourceSnapshot: PaperSnapshot? = nil
    var imageStorageID: String? = nil
    var pageHashes: [Int: String]? = nil

    private enum CodingKeys: String, CodingKey { case key, wrongQuestions, questions, questionStorageID, pages, checkedAt, sourceSnapshot, imageStorageID, pageHashes }

    init(key: PaperKey, wrongQuestions: [WrongQuestion], pages: [Int], checkedAt: Date,
         sourceSnapshot: PaperSnapshot? = nil, imageStorageID: String? = nil, pageHashes: [Int: String]? = nil, questions: [PaperQuestion]? = nil, questionStorageID: String? = nil) {
        self.questionStorageID = questionStorageID
        self.questions = questions
        self.key = key; self.wrongQuestions = wrongQuestions; self.pages = pages
        self.checkedAt = checkedAt; self.sourceSnapshot = sourceSnapshot; self.imageStorageID = imageStorageID; self.pageHashes = pageHashes
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(key: try values.decode(PaperKey.self, forKey: .key),
                  wrongQuestions: try values.decode([WrongQuestion].self, forKey: .wrongQuestions),
                  pages: try values.decode([Int].self, forKey: .pages),
                  checkedAt: try values.decode(Date.self, forKey: .checkedAt),
                  sourceSnapshot: try values.decodeIfPresent(PaperSnapshot.self, forKey: .sourceSnapshot),
                  imageStorageID: try values.decodeIfPresent(String.self, forKey: .imageStorageID),
                  pageHashes: try values.decodeIfPresent([Int: String].self, forKey: .pageHashes),
                  questions: try values.decodeIfPresent([PaperQuestion].self, forKey: .questions),
                  questionStorageID: try values.decodeIfPresent(String.self, forKey: .questionStorageID))
    }
}

protocol PaperContentFetching: Sendable {
    func wrongQuestions(answerUID: String, subjectID: Int, token: String) async throws -> [WrongQuestion]
    func questions(answerUID: String, subjectID: Int, token: String) async throws -> [PaperQuestion]
    func pageSources(answerUID: String, token: String) async throws -> [PaperPageSource]
    func image(from source: PaperPageSource) async throws -> Data
}

struct PaperPageSource: Sendable {
    let number: Int
    let url: URL
}

protocol PaperContentStoring: Sendable {
    func content(for key: PaperKey) throws -> PaperContent?
    func save(_ content: PaperContent) throws
    func automaticDownloadAllowed(for key: PaperKey) throws -> Bool
    func setAutomaticDownload(_ allowed: Bool, for key: PaperKey) throws
    func remove(for key: PaperKey) throws
}

extension PaperContentFetching {
    func questions(answerUID: String, subjectID: Int, token: String) async throws -> [PaperQuestion] { [] }
}
