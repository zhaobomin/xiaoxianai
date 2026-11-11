import SwiftUI

@MainActor @Observable
final class StorageModel {
    private let images: PrivateImageStore
    private let content: any PaperContentStoring
    private let papers: any PaperStoring
    private let downloader: DownloadPaperContent
    private let worker: SyncPaperContents
    private let credentials: any CredentialStoring
    private var syncTask: Task<Void, Never>?
    private(set) var bytes: Int64 = 0
    private(set) var savedCount = 0
    private(set) var status = "读取本机内容…"
    private(set) var syncing = false
    private(set) var paused = false

    init(images: PrivateImageStore, content: any PaperContentStoring, papers: any PaperStoring,
         credentials: any CredentialStoring, downloader: DownloadPaperContent? = nil, worker: SyncPaperContents? = nil) {
        self.downloader = downloader ?? DownloadPaperContent(upstream: SchoolContentClient(), contentStore: content, images: images, credentials: credentials)
        self.worker = worker ?? SyncPaperContents(repository: papers, content: content, downloader: self.downloader, images: images)
        self.images = images; self.content = content; self.papers = papers; self.credentials = credentials
    }

    func load(childID: String) {
        do {
            paused = try papers.contentPaused(childID: childID)
            bytes = try images.size()
            savedCount = try papers.all(childID: childID).filter { try content.content(for: $0.key) != nil }.count
            if !syncing { status = (paused ? "后台补齐已暂停 · " : "") + "已保存 \(savedCount) 张卷的内容" }
        } catch { status = error.localizedDescription }
    }

    func observe(childID: String) async {
        while !Task.isCancelled {
            load(childID: childID)
            if let progress = await worker.currentProgress(childID: childID) {
                syncing = true
                status = "已处理 \(progress.completed)/\(progress.total) 张 · \(progress.failures) 张待重试"
            } else if syncTask == nil || !syncing { syncing = false }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        }
    }

    func sync(childID: String) {
        guard !syncing else { return }
        syncing = true
        status = "准备核对原卷与错题…"
        syncTask = Task {
            do {
                try await worker.setPaused(false, childID: childID)
                paused = false
                let result = try await worker.run(childID: childID) { [weak self] progress in
                    await MainActor.run {
                        self?.status = "已处理 \(progress.completed)/\(progress.total) 张 · \(progress.failures) 张待重试"
                        self?.load(childID: childID)
                    }
                }
                status = "已处理 \(result.completed)/\(result.total) 张 · \(result.failures) 张待重试"
            } catch is CancellationError { status = "已暂停，下次继续核对" }
            catch { status = "核对中断：\(error.localizedDescription)" }
            syncing = false
            syncTask = nil
            load(childID: childID)
        }
    }

    func stop(childID: String) {
        Task {
            do {
                try await worker.setPaused(true, childID: childID)
                paused = true
                syncTask?.cancel()
                syncing = false
                status = "后台补齐已暂停"
            } catch { status = "无法保存暂停状态，请重试" }
        }
    }
}

struct StorageView: View {
    @State var model: StorageModel
    let childID: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("本机内容").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                    Text(ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file)).font(XiaoXianTheme.number(.largeTitle))
                    Text("已保存 \(model.savedCount) 张卷 · 原卷与逐题内容长期保存").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(XiaoXianTheme.accent, in: RoundedRectangle(cornerRadius: 18))
                SectionHeading(title: "后台补齐")
                CompactGroup {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(model.status).font(.subheadline)
                        if model.syncing { ProgressView() }
                        Button(model.paused ? "继续后台补齐" : "暂停后台补齐") {
                            if model.paused { model.sync(childID: childID) } else { model.stop(childID: childID) }
                        }.frame(minHeight: 44)
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("成绩优先可用，原卷、题干、作答与解析会逐步保存。清理入口在具体试卷内，成绩与考试归类始终保留。").font(.footnote).foregroundStyle(XiaoXianTheme.muted).lineSpacing(4)
            }.padding(20)
        }
        .navigationTitle("本机存储").navigationBarTitleDisplayMode(.inline)
        .background(XiaoXianTheme.background).foregroundStyle(XiaoXianTheme.ink)
        .task(id: childID) { await model.observe(childID: childID) }
    }
}
