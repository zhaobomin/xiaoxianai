#if DEBUG
import Foundation

/// Explicit UI-test launch only. Never reads the real Keychain or application-support store.
enum IsolatedPreviewEnvironment {
    static var scenario: String? {
        guard ProcessInfo.processInfo.arguments.contains("--isolated-ui") else { return nil }
        return ProcessInfo.processInfo.environment["XIAOXIAN_UI_SCENARIO"] ?? "cached"
    }
    static var root: URL {
        let input = ProcessInfo.processInfo.environment["XIAOXIAN_UI_RUN"] ?? "default"
        let run = UUID(uuidString: input)?.uuidString ?? "default"
        return FileManager.default.temporaryDirectory.appending(path: "xiaoxian-isolated-ui-" + run)
    }
    static var isRecovery: Bool { scenario?.hasPrefix("recovery") == true }
    static func folder() throws -> URL {
        if scenario == "storage-failure" {
            let blocked = root.appending(path: "papers.sqlite")
            try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        }
        return isRecovery ? try AccountDataLocations(base: root).folder(scope: "fixture-account") : root
    }
    static func restore() throws -> Bool {
        try AccountDataLocations(base: root).claimLegacy(scope: "fixture-account", verifiedChildIDs: ["fixture-child"], confirmedByOwner: true)
    }
    static func seed(_ repository: SQLitePaperRepository) throws {
        guard scenario != "empty", !ProcessInfo.processInfo.arguments.contains("--isolated-read-only") else { return }
        let marker = root.appending(path: "seed-complete")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        try repository.saveChildren([SchoolChild(id: "fixture-child", name: "示例孩子")])
        _ = try repository.merge([PaperSnapshot(key: PaperKey(childID: "fixture-child", answerUID: "fixture-paper"),
            subjectID: 1, title: "示例学校 高一上学期期中考试语文试卷", rawScore: 103,
            degreeScore: nil, classRank: 7, gradeRank: 42, wrongCount: 3)])
        try repository.setContentPaused(true, childID: "fixture-child")
        if scenario == "management" {
            _ = try repository.merge((1...2).map { index in
                PaperSnapshot(key: PaperKey(childID: "fixture-child", answerUID: "extra-\(index)"),
                    subjectID: index + 1, title: "示例待归类试卷\(index)", rawScore: Decimal(80 + index),
                    degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
            })
            let exams = try SQLiteExamRepository(database: Database(url: root.appending(path: "papers.sqlite")))
            _ = try exams.create(childID: "fixture-child", name: "示例场次甲")
            _ = try exams.create(childID: "fixture-child", name: "示例场次乙")
        }
        if scenario == "revision" {
            let exams = try SQLiteExamRepository(database: Database(url: root.appending(path: "papers.sqlite")))
            let key = PaperKey(childID: "fixture-child", answerUID: "fixture-paper")
            let group = try exams.create(childID: "fixture-child", name: "示例期中考试", papers: [key])
            try exams.setIncluded(key, included: true)
            try exams.setRanks(examID: group.id, childID: "fixture-child", classRank: 8, gradeRank: 80)
        }
        if isRecovery {
            let old = try Database(url: root.appending(path: "papers.sqlite"))
            let oldPapers = try SQLitePaperRepository(database: old)
            try oldPapers.saveChildren([SchoolChild(id: "fixture-child", name: "示例孩子")])
            _ = try oldPapers.merge([PaperSnapshot(key: PaperKey(childID: "fixture-child", answerUID: "legacy-paper"),
                subjectID: 2, title: "旧版独有数学试卷", rawScore: 96, degreeScore: nil,
                classRank: nil, gradeRank: nil, wrongCount: 0)])
            if scenario == "recovery-failure" {
                try SQLitePaperContentRepository(database: old).save(PaperContent(
                    key: PaperKey(childID: "fixture-child", answerUID: "legacy-paper"), wrongQuestions: [], pages: [1], checkedAt: Date()))
            }
        }
        try Data("1".utf8).write(to: marker, options: .atomic)
    }
}

struct IsolatedRevisionSchool: SchoolPaperFetching {
    func children(accessToken: String) async throws -> [SchoolChild] { [SchoolChild(id: "fixture-child", name: "示例孩子")] }
    func years(childID: String, accessToken: String) async throws -> [Int] { [2026] }
    func latest(childID: String, accessToken: String) async throws -> SchoolPaper? { record }
    private var record: SchoolPaper { SchoolPaper(answerUID: "fixture-paper", subjectID: 1,
        title: "示例学校 高一上学期期中考试语文试卷", uploadTime: Date(), listScore: 109) }
    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper] { subjectID == 1 ? [record] : [] }
    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot {
        PaperSnapshot(key: PaperKey(childID: childID, answerUID: paper.answerUID), subjectID: 1,
            title: paper.title, rawScore: 109, degreeScore: nil, classRank: 5, gradeRank: 30, wrongCount: 2)
    }
}

struct IsolatedCredentials: CredentialStoring {
    func load() throws -> SchoolSession? { SchoolSession(accessToken: "fixture", refreshToken: "fixture", authorizationID: "fixture", accountScope: IsolatedPreviewEnvironment.isRecovery ? "fixture-account" : nil) }
    func save(_ session: SchoolSession) throws { }
    func clear() throws { }
}
struct IsolatedOfflineSchool: SchoolPaperFetching {
    func children(accessToken: String) async throws -> [SchoolChild] { throw URLError(.notConnectedToInternet) }
    func years(childID: String, accessToken: String) async throws -> [Int] { throw URLError(.notConnectedToInternet) }
    func latest(childID: String, accessToken: String) async throws -> SchoolPaper? { throw URLError(.notConnectedToInternet) }
    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper] { throw URLError(.notConnectedToInternet) }
    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot { throw URLError(.notConnectedToInternet) }
}
#endif
