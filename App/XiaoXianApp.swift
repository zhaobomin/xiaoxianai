import SwiftUI

@main
struct XiaoXianApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var login = LoginModel(client: SchoolAPIClient(), credentials: Self.credentials())
    @State private var recovery = AuthenticationRecovery.shared
    @State private var restoring = false
    @State private var storageAttempt = 0
    @State private var models: (PaperPreviewModel, ExamModel, SQLitePaperContentRepository, PrivateImageStore, StorageModel)? = Self.makeModels()

    private static func credentials() -> any CredentialStoring {
        #if DEBUG
        if IsolatedPreviewEnvironment.scenario != nil { return IsolatedCredentials() }
        #endif
        return KeychainCredentialStore()
    }

    private static func makeModels() -> (PaperPreviewModel, ExamModel, SQLitePaperContentRepository, PrivateImageStore, StorageModel)? {
        do {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let session = try credentials().load()
            // Existing authenticated installations retain their original database and images.
            // Newly authenticated accounts receive an independent database and file root.
            var folder: URL
            var upstream: any SchoolPaperFetching = SchoolPaperClient()
            #if DEBUG
            if IsolatedPreviewEnvironment.scenario != nil {
                folder = try IsolatedPreviewEnvironment.folder()
                upstream = IsolatedPreviewEnvironment.scenario == "revision"
                    ? IsolatedRevisionSchool() as any SchoolPaperFetching : IsolatedOfflineSchool() as any SchoolPaperFetching
            } else { folder = try AccountDataLocations(base: base).folder(scope: session?.accountScope) }
            #else
            folder = try AccountDataLocations(base: base).folder(scope: session?.accountScope)
            #endif
            let repository = try SQLitePaperRepository(database: Database(url: folder.appending(path: "papers.sqlite")))
            #if DEBUG
            if IsolatedPreviewEnvironment.scenario != nil { try IsolatedPreviewEnvironment.seed(repository) }
            #endif
            let exams = try SQLiteExamRepository(database: Database(url: folder.appending(path: "papers.sqlite")))
            let content = try SQLitePaperContentRepository(database: Database(url: folder.appending(path: "papers.sqlite")))
            let images = try PrivateImageStore(root: folder.appending(path: "paper-images"))
            let preview = PaperPreviewModel(credentials: credentials(), upstream: upstream, repository: repository,
                                            contentStore: content, images: images)
            let storage = StorageModel(images: images, content: content, papers: repository,
                credentials: credentials(), downloader: preview.downloader, worker: preview.contentSync)
            return (preview, ExamModel(store: exams, papers: repository), content, images, storage)
        } catch { return nil }
    }

    var body: some Scene {
        WindowGroup {
            Group {
            if login.session != nil, let models {
                TabView {
                    ResultsView(papers: models.0, exams: models.1, content: models.2, images: models.3)
                        .tabItem { Label("成绩", systemImage: "chart.bar.xaxis") }
                    WrongbookView(papers: models.0, store: models.2, images: models.3)
                        .tabItem { Label("错题本", systemImage: "book.closed") }
                    SettingsView(login: login, papers: models.0, storage: models.4, exams: models.1, content: models.2, restore: {
                        guard !restoring else { return }
                        restoring = true
                        await models.0.stop()
                        if await login.restoreLegacyData() {
                            self.models = Self.makeModels()
                            storageAttempt += 1
                        } else {
                            models.0.resume()
                            await models.0.start()
                        }
                        restoring = false
                        if let refreshed = self.models {
                            refreshed.0.resume()
                            await refreshed.0.start()
                        }
                    })
                        .tabItem { Label("我的", systemImage: "person.crop.circle") }
                }
                .id(storageAttempt)
                .disabled(restoring)
                .overlay {
                    if restoring {
                        ProgressView("正在恢复本机数据…")
                            .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                    }
                }
                .tint(XiaoXianTheme.ink)
                .onChange(of: models.0.papers) { _, _ in
                    if let childID = models.0.selectedChild?.id { models.1.load(childID: childID) }
                }
                .onChange(of: models.0.selectedChild?.id) { _, childID in
                    if let childID { models.1.load(childID: childID) }
                }
                .task { await models.0.start() }
                .onDisappear { Task { await models.0.stop() } }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active, !restoring { Task { models.0.resume(); await models.0.start() } }
                    else if phase == .background { Task { await models.0.stop() } }
                }
                .onChange(of: login.session?.accountScope) { _, _ in self.models = Self.makeModels() }
            } else if login.session != nil {
                ContentUnavailableView {
                    Label("无法打开本机数据", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text("登录状态仍保留。请检查手机可用空间后重试；本机成绩和考试整理不会被自动清除。")
                } actions: {
                    Button("重试") { models = Self.makeModels(); storageAttempt += 1 }
                }
                .id(storageAttempt)
            } else {
                LoginView(model: login)
                    .onChange(of: login.session) { _, session in
                        if session != nil { models = Self.makeModels() }
                    }
            }
            }
            .safeAreaInset(edge: .top) {
                if recovery.required && !recovery.presented && login.session?.accountScope == recovery.expiredScope {
                    Button { recovery.retry() } label: {
                        Label("学校登录已失效，点击重新连接", systemImage: "exclamationmark.circle")
                            .font(.caption).frame(maxWidth: .infinity, minHeight: 36).background(XiaoXianTheme.accent)
                    }.buttonStyle(.plain)
                }
            }
            .sheet(isPresented: Binding(get: { recovery.presented && scenePhase == .active && login.session?.accountScope == recovery.expiredScope }, set: { recovery.presented = $0 })) {
                LoginView(model: login, reauthenticating: true)
            }
            .onChange(of: login.session) { old, new in
                if new == nil { recovery.resolved() }
                else if old != new && recovery.required {
                    recovery.resolved()
                    if let models { Task { models.0.resume(); await models.0.start() } }
                }
            }
            .preferredColorScheme(.light)
        }
    }
}
