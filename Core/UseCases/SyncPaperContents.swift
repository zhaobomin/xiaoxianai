import Foundation

struct ContentSyncProgress: Sendable {
    let completed: Int
    let total: Int
    let failures: Int
}

actor SyncPaperContents {
    private let repository: any PaperStoring
    private let content: any PaperContentStoring
    private let downloader: DownloadPaperContent
    private let images: any PaperImageStoring

    init(repository: any PaperStoring, content: any PaperContentStoring, downloader: DownloadPaperContent,
         images: any PaperImageStoring) {
        self.repository = repository; self.content = content; self.downloader = downloader; self.images = images
    }

    private var scoreChecks: [String: Set<UUID>] = [:]

    func beginScoreCheck(childID: String) async -> UUID {
        let id = UUID()
        scoreChecks[childID, default: []].insert(id)
        await suspend(childID: childID)
        return id
    }

    func endScoreCheck(_ id: UUID, childID: String) {
        scoreChecks[childID]?.remove(id)
        if scoreChecks[childID]?.isEmpty == true { scoreChecks[childID] = nil }
    }

    private var progress: [String: ContentSyncProgress] = [:]
    func currentProgress(childID: String) -> ContentSyncProgress? {
        active[childID] == nil ? nil : progress[childID]
    }

    private var active: [String: (id: UUID, task: Task<ContentSyncProgress, Error>)] = [:]

    func setPaused(_ paused: Bool, childID: String) async throws {
        try repository.setContentPaused(paused, childID: childID)
        if paused { await suspend(childID: childID) }
    }

    func suspend(childID: String) async {
        guard let running = active[childID] else { return }
        running.task.cancel()
        _ = try? await running.task.value
        if active[childID]?.id == running.id { active[childID] = nil }
    }

    func run(childID: String, onProgress: (@Sendable (ContentSyncProgress) async -> Void)? = nil) async throws -> ContentSyncProgress {
        try Task.checkCancellation()
        guard scoreChecks[childID] == nil, try !repository.contentPaused(childID: childID) else { throw CancellationError() }
        if let running = active[childID] { return try await running.task.value }
        let id = UUID()
        let task = Task { try await self.perform(childID: childID, onProgress: onProgress) }
        active[childID] = (id, task)
        defer { if active[childID]?.id == id { active[childID] = nil } }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func perform(childID: String, onProgress: (@Sendable (ContentSyncProgress) async -> Void)? = nil) async throws -> ContentSyncProgress {
        let papers = try repository.all(childID: childID).sorted { ($0.uploadTime ?? .distantPast) > ($1.uploadTime ?? .distantPast) }
        var downloaded = 0
        var syncState = try repository.syncState(childID: childID)
        var retries = syncState.contentRetries ?? [:]
        progress[childID] = ContentSyncProgress(completed: 0, total: papers.count, failures: 0)
        var completed = 0, failures = 0
        for paper in papers {
            try Task.checkCancellation()
            guard scoreChecks[childID] == nil, try !repository.contentPaused(childID: childID) else { throw CancellationError() }
            do {
                // Fetch missing content and refresh when the school has revised this paper.
                guard try content.automaticDownloadAllowed(for: paper.key) else {
                    completed += 1
                    progress[childID] = ContentSyncProgress(completed: completed, total: papers.count, failures: failures)
                    await onProgress?(progress[childID]!)
                    continue
                }
                if let retry = retries[paper.key.answerUID], retry > Date() { continue }
                let stored = try content.content(for: paper.key)
                let localPages = try Set(images.pages(childID: childID, answerUID: stored?.imageStorageID ?? paper.key.answerUID))
                let expired = stored.map { Date().timeIntervalSince($0.checkedAt) >= 7 * 86400 } ?? false
                // 原卷页之外还要确认逐题图片都在：只校验原卷页时，题图被系统清理或写盘中断后
                // 会一直显示缺图，直到 7 天过期或手动检查更新。
                let questionPages = Set((stored?.questions ?? []).flatMap { ($0.stemPages ?? []) + ($0.answerPages ?? []) + ($0.solutionPages ?? []) })
                let localQuestionPages: Set<Int>
                if let questionStorageID = stored?.questionStorageID {
                    localQuestionPages = try Set(images.pages(childID: childID, answerUID: questionStorageID))
                } else {
                    localQuestionPages = []
                }
                if stored == nil || stored?.questions == nil || stored?.sourceSnapshot != paper || expired
                    || !Set(stored?.pages ?? []).isSubset(of: localPages)
                    || !questionPages.isSubset(of: localQuestionPages) {
                    guard downloaded < 2 else { continue }
                    downloaded += 1
                    _ = try await downloader.run(paper, force: expired, background: true)
                    retries[paper.key.answerUID] = nil
                }
            } catch is CancellationError { throw CancellationError() }
            catch {
                failures += 1
                retries[paper.key.answerUID] = Date().addingTimeInterval(15 * 60)
            }
            try Task.checkCancellation()
            completed += 1
            progress[childID] = ContentSyncProgress(completed: completed, total: papers.count, failures: failures)
            await onProgress?(progress[childID]!)
        }
        syncState = try repository.syncState(childID: childID)
        syncState.contentRetries = retries
        try repository.saveSyncState(syncState, childID: childID)
        return ContentSyncProgress(completed: completed, total: papers.count, failures: failures)
    }
}
