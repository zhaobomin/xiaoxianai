import SwiftUI

@MainActor @Observable
final class PaperPreviewModel {
    private let credentials: any CredentialStoring
    private let upstream: any SchoolPaperFetching
    private let repository: any PaperStoring
    var paperStore: any PaperStoring { repository }
    private let sync: SyncPapers
    private let authentication: any SchoolAuthenticating
    let downloader: DownloadPaperContent?
    let contentSync: SyncPaperContents?
    private var lifecycle = UUID()
    private var suspended = false
    private var starting = false
    private let historyDelay: Duration
    private var historyContinuation: Task<Void, Never>?
    private var backgroundContentTask: Task<Void, Never>?
    private(set) var papers: [PaperSnapshot] = []
    private(set) var children: [SchoolChild] = []
    private(set) var selectedChild: SchoolChild?
    private(set) var status = "读取本机成绩…"
    private(set) var syncing = false
    private(set) var authenticationExpired = false
    private(set) var missingPaperIDs: Set<String> = []
    private(set) var updateNotice: PaperUpdateNotice?
    private(set) var lastCheckedAt: Date?

    private func validSession() async throws -> SchoolSession {
        guard let session = try credentials.load() else { throw SchoolAuthError.expired }
        return session
    }

    private func fetchYears(childID: String) async throws -> [Int] {
        let session = try await validSession()
        do { return try await upstream.years(childID: childID, accessToken: session.accessToken) }
        catch SchoolAuthError.expired {
            let refreshed = try await SessionRefreshCoordinator.shared.refresh(session, credentials: credentials, authentication: authentication)
            return try await upstream.years(childID: childID, accessToken: refreshed.accessToken)
        }
    }

    init(credentials: any CredentialStoring, upstream: any SchoolPaperFetching, repository: any PaperStoring,
         contentStore: (any PaperContentStoring)? = nil, images: PrivateImageStore? = nil,
         authentication: any SchoolAuthenticating = SchoolAPIClient(), historyDelay: Duration = .seconds(60)) {
        self.historyDelay = historyDelay
        self.credentials = credentials
        self.upstream = upstream
        self.repository = repository
        self.authentication = authentication
        self.sync = SyncPapers(upstream: upstream, repository: repository, credentialStore: credentials, authentication: authentication)
        if let contentStore, let images {
            let downloader = DownloadPaperContent(upstream: SchoolContentClient(), contentStore: contentStore,
                images: images, credentials: credentials, authentication: authentication)
            self.downloader = downloader
            self.contentSync = SyncPaperContents(repository: repository, content: contentStore, downloader: downloader, images: images)
        } else { self.contentSync = nil; self.downloader = nil }
    }

    func stop() async {
        suspended = true
        historyContinuation?.cancel()
        historyContinuation = nil
        lifecycle = UUID()
        backgroundContentTask?.cancel()
        backgroundContentTask = nil
        for child in children { await contentSync?.suspend(childID: child.id) }
        await sync.cancelAll()
        await downloader?.cancelAll()
    }

    func resume() { suspended = false }

    func start() async {
        guard !suspended else { return }
        guard !starting else { return }
        starting = true
        defer { starting = false }
        let generation = lifecycle
        guard let session = try? credentials.load() else { status = "请重新登录"; return }
        do {
            children = try repository.cachedChildren()
            if selectedChild == nil { selectedChild = children.first }
            if let child = selectedChild {
                papers = try repository.all(childID: child.id)
                let state = try repository.syncState(childID: child.id)
                updateNotice = state.notice
                lastCheckedAt = state.checks.values.compactMap(\.checkedAt).max()
                missingPaperIDs = Set((state.missingFromList ?? [:]).keys)
            }
        } catch {
            status = "无法读取本机成绩，请检查可用空间后重试"
            return
        }
        status = "已有 \(papers.count) 张本机成绩 · 检查更新中"
        do {
            let fetchedChildren: [SchoolChild]
            do { fetchedChildren = try await upstream.children(accessToken: session.accessToken) }
            catch SchoolAuthError.expired {
                let refreshed = try await SessionRefreshCoordinator.shared.refresh(session, credentials: credentials, authentication: authentication)
                fetchedChildren = try await upstream.children(accessToken: refreshed.accessToken)
            }
            guard generation == lifecycle, !Task.isCancelled else { return }
            authenticationExpired = false
            try repository.saveChildren(fetchedChildren)
            children = fetchedChildren
            if selectedChild == nil || !children.contains(where: { $0.id == selectedChild?.id }) { selectedChild = children.first }
            if selectedChild == nil {
                papers = []
                status = "当前学校账号未关联孩子"
            } else { await refresh() }
        } catch {
            guard generation == lifecycle, !Task.isCancelled else { return }
            status = offlineStatus(error)
        }
    }

    private func scheduleHistoryContinuation(childID: String) {
        historyContinuation?.cancel()
        let generation = lifecycle
        let delay = historyDelay
        historyContinuation = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !self.suspended, self.lifecycle == generation,
                  self.selectedChild?.id == childID else { return }
            do {
                let now = Date()
                let state = try self.repository.syncState(childID: childID)
                let due = state.checks.values.contains {
                    ($0.checkedAt.map { now.timeIntervalSince($0) >= 86400 } ?? true) &&
                    ($0.retryAt.map { $0 <= now } ?? true)
                }
                let pending = try self.repository.pending(childID: childID)
                let pendingDue = pending.contains {
                    state.checks[$0.answerUID]?.retryAt.map { $0 <= now } ?? true
                }
                if due || pendingDue {
                    await self.refresh()
                } else if !pending.isEmpty {
                    // Keep the timer alive without requesting school lists during backoff.
                    self.scheduleHistoryContinuation(childID: childID)
                }
            } catch { /* Leave the persisted queue for the next successful refresh. */ }
        }
    }

    private func offlineStatus(_ error: Error) -> String {
        if case SchoolAuthError.expired = error {
            authenticationExpired = true
            AuthenticationRecovery.shared.report(scope: try? credentials.load()?.accountScope)
            return "登录已失效，请重新登录 · 本机成绩仍可查看"
        }
        if papers.isEmpty { return "首次获取成绩需要联网，请联网后重试" }
        if let network = error as? URLError {
            switch network.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "当前离线 · 本机成绩仍可查看"
            case .timedOut:
                return "连接超时 · 本机成绩仍可查看"
            default:
                return "暂时无法连接学校 · 本机成绩仍可查看"
            }
        }
        if case SchoolAuthError.expired = error {
            authenticationExpired = true
            return "登录已失效，请重新登录 · 本机成绩仍可查看"
        }
        return "暂未完成更新 · 本机成绩仍可查看"
    }

    func acknowledgeUpdates() {
        guard let child = selectedChild else { return }
        do {
            guard let notice = updateNotice else { return }
            try repository.acknowledgeUpdates(childID: child.id, noticeID: notice.id)
            updateNotice = try repository.syncState(childID: child.id).notice
        } catch { status = "无法保存已读状态，请重试" }
    }

    func choose(_ child: SchoolChild) async {
        backgroundContentTask?.cancel()
        if let old = selectedChild { await contentSync?.suspend(childID: old.id) }
        papers = []; updateNotice = nil; missingPaperIDs = []; lastCheckedAt = nil
        selectedChild = child
        await refresh()
    }

    func refreshPaper(_ paper: PaperSnapshot) async throws -> PaperSnapshot {
        guard !suspended else { throw CancellationError() }
        let generation = lifecycle
        let priority = await contentSync?.beginScoreCheck(childID: paper.key.childID)
        defer {
            if generation == lifecycle, selectedChild?.id == paper.key.childID, let contentSync {
                backgroundContentTask = Task(priority: .background) {
                    if let priority { await contentSync.endScoreCheck(priority, childID: paper.key.childID) }
                    _ = try? await contentSync.run(childID: paper.key.childID)
                }
            } else if let contentSync, let priority {
                Task { await contentSync.endScoreCheck(priority, childID: paper.key.childID) }
            }
        }
        let updated = try await sync.refreshPaper(paper)
        guard generation == lifecycle, selectedChild?.id == paper.key.childID else { throw CancellationError() }
        papers = try repository.all(childID: paper.key.childID)
        let state = try repository.syncState(childID: paper.key.childID)
        updateNotice = state.notice
        missingPaperIDs = Set((state.missingFromList ?? [:]).keys)
        return updated
    }

    func refresh(full: Bool = false) async {
        guard !suspended else { return }
        guard let child = selectedChild else { return }
        let generation = lifecycle
        do {
            papers = try repository.all(childID: child.id)
            let state = try repository.syncState(childID: child.id)
            lastCheckedAt = state.checks.values.compactMap(\.checkedAt).max()
            updateNotice = state.notice
            missingPaperIDs = Set((state.missingFromList ?? [:]).keys)
        } catch {
            status = "无法读取本机成绩，请重试"
            return
        }
        let priority = await contentSync?.beginScoreCheck(childID: child.id)
        syncing = true
        status = "已有 \(papers.count) 张本机成绩 · 检查更新中"
        defer {
            if selectedChild?.id == child.id { syncing = false }
            if let contentSync, let priority {
                backgroundContentTask = Task(priority: .background) {
                    await contentSync.endScoreCheck(priority, childID: child.id)
                    if self.lifecycle == generation, self.selectedChild?.id == child.id {
                        _ = try? await contentSync.run(childID: child.id)
                    }
                }
            }
        }
        do {
            let years = try await fetchYears(childID: child.id)
            let result = try await sync.run(childID: child.id, years: years, full: full) { [weak self] progress in
                await MainActor.run {
                    guard let self, self.lifecycle == generation, self.selectedChild?.id == child.id else { return }
                    self.papers = (try? self.repository.all(childID: child.id)) ?? self.papers
                    switch progress {
                    case .latestChecked: self.status = "最新成绩已保存 · 正在查找历史试卷"
                    case .discovered(let count): self.status = "发现 \(count) 张试卷 · 正在核对修订"
                    case .checked(let done, let total): self.status = "已核对 \(done)/\(total) 张试卷"
                    }
                }
            }
            guard lifecycle == generation, selectedChild?.id == child.id else { return }
            papers = try repository.all(childID: child.id)
            let state = try repository.syncState(childID: child.id)
            lastCheckedAt = state.checks.values.compactMap(\.checkedAt).max()
            updateNotice = state.notice
            missingPaperIDs = Set((state.missingFromList ?? [:]).keys)
            scheduleHistoryContinuation(childID: child.id)
            status = "已保存 \(papers.count) 张 · 本次核对 \(result.checked) 张 · 新增 \(result.inserted) · 修订 \(result.revised)" +
                (result.failures > 0 ? " · \(result.failures) 项待重试" : "")

        } catch {
            guard lifecycle == generation, selectedChild?.id == child.id else { return }
            status = offlineStatus(error)
        }
    }
}

struct PaperPreviewView: View {
    @State var login: LoginModel
    @State var model: PaperPreviewModel
    let contentStore: any PaperContentStoring
    let images: PrivateImageStore

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(model.status).font(.subheadline)
                    if model.syncing { ProgressView() }
                    Button("检查更新") { Task { await model.refresh() } }.disabled(model.syncing)
                }
                if model.children.count > 1 {
                    Section("孩子") {
                        ForEach(model.children, id: \.id) { child in
                            Button(child.name) { Task { await model.choose(child) } }
                        }
                    }
                }
                Section("已保存的单科成绩") {
                    ForEach(model.papers.sorted { ($0.uploadTime ?? .distantPast) > ($1.uploadTime ?? .distantPast) }, id: \.key) { paper in
                        NavigationLink {
                            PaperDetailView(model: PaperDetailModel(paper: paper, store: contentStore, images: images, credentials: KeychainCredentialStore(), downloader: model.downloader, refreshScore: model.refreshPaper))
                        } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(paper.title).font(.body.weight(.semibold))
                            HStack {
                                if let value = paper.rawScore { Text("原始分 \(value.description)") }
                                if let value = paper.degreeScore { Text("赋分 \(value.description)") }
                            }.font(.subheadline)
                            if let rank = paper.classRank { Text("班排 \(rank)").font(.caption).foregroundStyle(.secondary) }
                        }.padding(.vertical, 3)
                        }
                    }
                }
                Section {
                    Button("退出登录", role: .destructive) { login.logout() }
                }
            }
            .navigationTitle("小闲 · 成绩")
            .scrollContentBackground(.hidden)
            .background(XiaoXianTheme.background)
            .tint(XiaoXianTheme.ink)
            .task { await model.start() }
        }
    }
}
