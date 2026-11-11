import Foundation
import CryptoKit

struct PaperContentProgress: Sendable {
    let savedPages: Int
    let totalPages: Int
}

actor DownloadPaperContent {
    private struct Active {
        let id: UUID
        let paper: PaperSnapshot
        let force: Bool
        let background: Bool
        let task: Task<PaperContent, Error>
    }
    private var generation = UUID()
    private var foregroundRequests = 0
    private func waitForForeground(background: Bool) async throws {
        while background && foregroundRequests > 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
        try Task.checkCancellation()
    }

    private func finishForeground() { foregroundRequests -= 1 }

    private var clearing: Set<PaperKey> = []
    private var running: [PaperKey: Active] = [:]
    private let upstream: any PaperContentFetching
    private let contentStore: any PaperContentStoring
    private let images: any PaperImageStoring
    private let credentials: any CredentialStoring
    private let authentication: any SchoolAuthenticating

    init(upstream: any PaperContentFetching, contentStore: any PaperContentStoring,
         images: any PaperImageStoring, credentials: any CredentialStoring,
         authentication: any SchoolAuthenticating) {
        self.upstream = upstream; self.contentStore = contentStore
        self.images = images; self.credentials = credentials; self.authentication = authentication
    }

    func run(_ paper: PaperSnapshot, force: Bool = false, background: Bool = false, onProgress: (@Sendable (PaperContentProgress) async -> Void)? = nil) async throws -> PaperContent {
        try Task.checkCancellation()
        let entryGeneration = generation
        if !background { foregroundRequests += 1 }
        defer { if !background { finishForeground() } }
        try await waitForForeground(background: background)
        guard generation == entryGeneration else { throw CancellationError() }
        guard !clearing.contains(paper.key) else { throw CancellationError() }
        if let active = running[paper.key], active.background && !background {
            active.task.cancel()
            _ = try? await active.task.value
            if running[paper.key]?.id == active.id { running[paper.key] = nil }
            try Task.checkCancellation()
            guard generation == entryGeneration, !clearing.contains(paper.key) else { throw CancellationError() }
        }
        if let active = running[paper.key] {
            let result = try await active.task.value
            try Task.checkCancellation()
            guard generation == entryGeneration, !clearing.contains(paper.key) else { throw CancellationError() }
            if active.paper == paper && (!force || active.force) { return result }
            if running[paper.key]?.id == active.id { running[paper.key] = nil }
            return try await run(paper, force: force, background: background, onProgress: onProgress)
        }
        let id = UUID()
        let task = Task { try await self.perform(paper, force: force, background: background, onProgress: onProgress) }
        running[paper.key] = Active(id: id, paper: paper, force: force, background: background, task: task)
        defer { if running[paper.key]?.id == id { running[paper.key] = nil } }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
    }

    func cancelAll() async {
        generation = UUID()
        let tasks = running.values.map(\.task)
        for task in tasks { task.cancel() }
        for task in tasks { _ = try? await task.value }
    }

    func clear(_ key: PaperKey) async throws {
        clearing.insert(key)
        defer { clearing.remove(key) }
        // Persist suppression before waiting: queued automatic scans must skip this paper.
        try contentStore.setAutomaticDownload(false, for: key)
        if let active = running[key] {
            active.task.cancel()
            _ = try? await active.task.value
            if running[key]?.id == active.id { running[key] = nil }
        }
        let existing = try contentStore.content(for: key)
        // 先删索引再删图片：如果中途失败，宁可留下可被下次下载清理的孤儿文件，
        // 也不要出现「还有内容记录、但图片已经没了」的空白页面。
        try contentStore.remove(for: key)
        try images.clear(childID: key.childID, answerUID: existing?.imageStorageID ?? key.answerUID)
        if let questionID = existing?.questionStorageID { try images.clear(childID: key.childID, answerUID: questionID) }
    }

    private func perform(_ paper: PaperSnapshot, force: Bool, background: Bool, onProgress: (@Sendable (PaperContentProgress) async -> Void)?) async throws -> PaperContent {
        if force { try contentStore.setAutomaticDownload(true, for: paper.key) }
        else if try !contentStore.automaticDownloadAllowed(for: paper.key) { throw CancellationError() }
        guard let session = try credentials.load() else { throw SchoolAuthError.expired }
        do { return try await download(paper, token: session.accessToken, force: force, background: background, onProgress: onProgress) }
        catch SchoolAuthError.expired {
            let updated = try await SessionRefreshCoordinator.shared.refresh(session, credentials: credentials, authentication: authentication)
            return try await download(paper, token: updated.accessToken, force: force, background: background, onProgress: onProgress)
        }
    }

    private func download(_ paper: PaperSnapshot, token: String, force: Bool, background: Bool,
                          onProgress: (@Sendable (PaperContentProgress) async -> Void)?) async throws -> PaperContent {
        try await waitForForeground(background: background)
        let wrong = try await upstream.wrongQuestions(answerUID: paper.key.answerUID, subjectID: paper.subjectID, token: token)
        var questions = try await upstream.questions(answerUID: paper.key.answerUID, subjectID: paper.subjectID, token: token)
        var sources = try await upstream.pageSources(answerUID: paper.key.answerUID, token: token)
        guard !sources.isEmpty else { throw SchoolAuthError.invalidResponse }
        let existing = try contentStore.content(for: paper.key)
        try images.removeUncommittedVersions(childID: paper.key.childID, answerUID: paper.key.answerUID,
                                             keeping: existing?.imageStorageID,
                                             keepingQuestions: existing?.questionStorageID)
        let recheckExisting = force || existing != nil && (existing?.sourceSnapshot == nil || existing?.sourceSnapshot != paper)
        let storageID = recheckExisting ? paper.key.answerUID + "-v-" + UUID().uuidString : (existing?.imageStorageID ?? paper.key.answerUID)
        var committed = false
        defer {
            if recheckExisting && !committed { try? images.clear(childID: paper.key.childID, answerUID: storageID) }
        }
        var hashes: [Int: String] = [:]
        var saved = 0
        for index in sources.indices {
            try await waitForForeground(background: background)
            let source = sources[index]
            if try recheckExisting || images.read(childID: paper.key.childID, answerUID: storageID, page: source.number) == nil {
                // Signed links are deliberately never persisted. On failure the next run obtains fresh links.
                let bytes: Data
                do { bytes = try await upstream.image(from: source) }
                catch is CancellationError { throw CancellationError() }
                catch {
                    try Task.checkCancellation()
                    let renewed = try await upstream.pageSources(answerUID: paper.key.answerUID, token: token)
                    guard let replacement = renewed.first(where: { $0.number == source.number }) else { throw error }
                    bytes = try await upstream.image(from: replacement)
                    sources[index] = replacement
                }
                try Task.checkCancellation()
                _ = try images.save(bytes, childID: paper.key.childID, answerUID: storageID, page: source.number)
            }
            guard let localBytes = try images.read(childID: paper.key.childID, answerUID: storageID, page: source.number) else { throw ImageStoreError.invalid }
            hashes[source.number] = SHA256.hash(data: localBytes).map { String(format: "%02x", $0) }.joined()
            saved += 1
            await onProgress?(PaperContentProgress(savedPages: saved, totalPages: sources.count))
        }
        // 上游偶发返回空题目（接口抖动）时，不能把已经保存的逐题图片一并淘汰：
        // 保留旧 questions / questionStorageID，否则每轮同步都会重下 2 份却始终没有内容。
        let keepsExistingQuestions = questions.isEmpty && (existing?.questions?.isEmpty == false)
        let newQuestionStorageID = questions.isEmpty
            ? nil
            : paper.key.answerUID + "-questions-" + UUID().uuidString
        var questionCommitted = false
        defer {
            if let newQuestionStorageID, !questionCommitted {
                try? images.clear(childID: paper.key.childID, answerUID: newQuestionStorageID)
            }
        }
        var pageIndex = 0
        if let newQuestionStorageID {
            for index in questions.indices {
                func persist(_ data: [Data]?) throws -> [Int] {
                    try (data ?? []).map { bytes in
                        try Task.checkCancellation()
                        pageIndex += 1
                        _ = try images.save(bytes, childID: paper.key.childID, answerUID: newQuestionStorageID, page: pageIndex)
                        return pageIndex
                    }
                }
                questions[index].stemPages = try persist(questions[index].stemImages)
                questions[index].answerPages = try persist(questions[index].answerImages)
                questions[index].solutionPages = try persist(questions[index].solutionImages)
                questions[index].stemImages = nil; questions[index].answerImages = nil; questions[index].solutionImages = nil
            }
        }
        try Task.checkCancellation()
        let storedQuestions = keepsExistingQuestions ? existing?.questions : (questions.isEmpty ? nil : questions)
        let storedQuestionStorageID = keepsExistingQuestions ? existing?.questionStorageID : newQuestionStorageID
        let content = PaperContent(key: paper.key, wrongQuestions: wrong,
                                   pages: sources.map(\.number), checkedAt: Date(), sourceSnapshot: paper, imageStorageID: storageID, pageHashes: hashes, questions: storedQuestions, questionStorageID: storedQuestionStorageID)
        try contentStore.save(content)
        committed = true
        questionCommitted = true
        if let newQuestionStorageID, let old = existing?.questionStorageID, old != newQuestionStorageID {
            try? images.clear(childID: paper.key.childID, answerUID: old)
        }
        if recheckExisting {
            let priorID = existing?.imageStorageID ?? paper.key.answerUID
            if priorID != storageID { try? images.clear(childID: paper.key.childID, answerUID: priorID) }
        }
        return content
    }
}
