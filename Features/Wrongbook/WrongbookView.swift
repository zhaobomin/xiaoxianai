import SwiftUI

struct WrongbookView: View {
    @State var papers: PaperPreviewModel
    let store: SQLitePaperContentRepository
    let images: PrivateImageStore
    @State private var entries: [WrongbookEntry] = []
    @State private var subject: Int?
    @State private var status = "待回看"
    @State private var search = ""
    @State private var lossFirst = false
    @State private var management = ""
    @State private var source: PaperKey?
    @State private var zeroOnly = false
    @State private var hasStem = false
    /// 「有原题图片」筛选：只有实际可用（非占位/非透明）的题干图才算有图。
    @State private var usableStem: Set<String> = []
    @State private var usableImageCache: [String: Bool] = [:]
    @State private var message: String?
    @State private var paging = ListPaging()
    private var visible: [WrongbookEntry] {
        entries.filter { entry in
            (management == "已隐藏" ? entry.state.hidden : management == "学校已更正" ? entry.corrected && !entry.state.hidden : !entry.corrected && !entry.state.hidden) &&
            (subject == nil || subject == entry.paper.subjectID) &&
            (source == nil || source == entry.paper.key) &&
            (!zeroOnly || entry.question.score == 0) &&
            (!hasStem || usableStem.contains(entry.id)) &&
            (status == "全部" || (status == "已回看" ? entry.reviewed : !entry.reviewed)) &&
            (search.isEmpty || (entry.paper.title + entry.question.number + entry.question.knowledge.joined()).localizedCaseInsensitiveContains(search))
        }.sorted { lossFirst ? ($0.question.lost ?? 0) > ($1.question.lost ?? 0) : ($0.paper.uploadTime ?? .distantPast) > ($1.paper.uploadTime ?? .distantPast) }
    }
    private var pagedVisible: [WrongbookEntry] { paging.page(visible) }
    /// 筛选或排序变化后回到第一页。
    private var filterKey: String {
        "\(management)|\(subject.map(String.init) ?? "-")|\(status)|\(search)|\(lossFirst)|\(zeroOnly)|\(hasStem)|\(source?.answerUID ?? "-")"
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(entries.filter { !$0.corrected && !$0.state.hidden && !$0.reviewed }.count) 道待回看").font(XiaoXianTheme.heading(.title2))
                            Text("已回看 \(entries.filter { !$0.corrected && !$0.state.hidden && $0.reviewed }.count) 道 · 本机记录").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                        }
                        Spacer()
                        if let first = visible.first {
                            NavigationLink { detail(first, sequence: visible) } label: {
                                Text("开始回看").font(.subheadline.weight(.semibold))
                                    .padding(.vertical, 13).padding(.horizontal, 4)
                                    .contentShape(Rectangle())
                            }
                        }
                    }.padding(16).background(XiaoXianTheme.accent, in: RoundedRectangle(cornerRadius: 16))
                    TextField("搜索知识点、试卷或题号", text: $search, axis: .vertical)
                        .lineLimit(1...2)
                        .padding(12).background(XiaoXianTheme.field, in: RoundedRectangle(cornerRadius: 12))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack { FilterChip(title: "全部", selected: subject == nil) { subject = nil }
                            ForEach(Set(entries.map { $0.paper.subjectID }).sorted(), id: \.self) { id in FilterChip(title: SubjectNames.name(id), selected: subject == id) { subject = id } }
                        }
                    }
                    SegmentedChoice(title: "回看状态", selection: $status,
                                    options: [("待回看", "待回看"), ("全部", "全部"), ("已回看", "已回看")])
                    HStack {
                        Text(management.isEmpty ? "\(visible.count) 道题" : management).font(.caption).foregroundStyle(XiaoXianTheme.muted)
                        Spacer()
                        Button { lossFirst.toggle() } label: {
                            Text(lossFirst ? "失分优先 ↓" : "最新优先 ↓").font(.caption)
                                .padding(.vertical, 13).padding(.horizontal, 4)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Menu {
                            Button("全部试卷") { source = nil }
                            ForEach(papers.papers, id: \.key) { paper in Button(paper.title) { source = paper.key } }
                            Toggle("只看未得分", isOn: $zeroOnly)
                            Toggle("有原题图片", isOn: $hasStem)
                            Button("清除筛选") { source = nil; subject = nil; zeroOnly = false; hasStem = false; management = ""; search = "" }
                        } label: { Image(systemName: "line.3.horizontal.decrease").frame(width: 44, height: 44).accessibilityLabel("筛选错题") }
                        if !management.isEmpty { Button("清除") { management = "" }.font(.caption) }
                    }
                    if source != nil || zeroOnly || hasStem { Text("筛选已启用，可从右侧筛选菜单清除").font(.caption2).foregroundStyle(XiaoXianTheme.muted) }
                    if let message { InlineMessage(text: message) }
                    if visible.isEmpty { ContentUnavailableView("当前没有匹配的错题", systemImage: "book.closed", description: Text("题目随原卷在前台逐步补齐。可切换全部或检查下载状态。")) }
                    ForEach(pagedVisible) { entry in
                        NavigationLink { detail(entry, sequence: visible) } label: { WrongbookPreview(entry: entry, store: store, images: images) }.buttonStyle(.plain)
                    }
                    if paging.remaining(total: visible.count) > 0 {
                        AutoLoadMoreRow(remaining: paging.remaining(total: visible.count), unit: "道")
                    }
                    Text("已保存的题目可离线回看；未获取的试卷会分批补齐。").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                }.padding(20)
            }.background(XiaoXianTheme.background).foregroundStyle(XiaoXianTheme.ink)
                .navigationTitle("错题本").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    Menu {
                        Button("已隐藏") { management = "已隐藏"; status = "全部" }
                        Button("学校已更正") { management = "学校已更正"; status = "全部" }
                        Button("刷新本机列表") { load() }
                        NavigationLink("下载与补齐状态") {
                            if let childID = papers.selectedChild?.id {
                                StorageView(model: StorageModel(images: images, content: store, papers: papers.paperStore, credentials: KeychainCredentialStore(), downloader: papers.downloader, worker: papers.contentSync), childID: childID)
                            }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
                .task(id: papers.selectedChild?.id) {
                    while !Task.isCancelled { load(); do { try await Task.sleep(for: .seconds(3)) } catch { return } }
                }
                .onChange(of: filterKey) { _, _ in paging.reset() }
                .onChange(of: hasStem) { _, _ in load() }
                .autoPaging(enabled: paging.remaining(total: visible.count) > 0) { paging.loadMore() }
        }
    }
    private func detail(_ entry: WrongbookEntry, sequence: [WrongbookEntry]) -> some View {
        WrongbookDetail(sequence: sequence, initialID: entry.id, store: store, images: images, downloader: papers.downloader, refreshScore: papers.refreshPaper, changed: load)
    }
    private func load() {
        do {
            var result: [WrongbookEntry] = []
            var stems = Set<String>()
            for paper in papers.papers {
                let content = try store.content(for: paper.key)
                for question in WrongbookRules().questions(content?.questions ?? []) {
                    let saved = try store.wrongbookState(paper: paper.key, number: question.number)
                    guard (question.lost ?? 0) > 0 || saved != nil else { continue }
                    let entry = WrongbookEntry(paper: paper, question: question, state: saved ?? WrongbookState())
                    result.append(entry)
                    if hasStem, let content, usableStemImage(entry: entry, content: content) {
                        stems.insert(entry.id)
                    }
                }
            }
            entries = result
            usableStem = stems
            message = nil
        } catch { message = "读取错题失败，请检查可用空间后重试。" }
    }

    /// 题干图是否真的可显示。纯白/全透明占位图不算；结果按 storageID+页码缓存，
    /// 避免 3 秒轮询重复解码同一批图片。
    private func usableStemImage(entry: WrongbookEntry, content: PaperContent) -> Bool {
        guard let pages = entry.question.stemPages, !pages.isEmpty,
              let storage = content.questionStorageID else { return false }
        for page in pages {
            let key = "\(entry.paper.key.answerUID)|\(storage)|\(page)"
            if let cached = usableImageCache[key] {
                if cached { return true }
                continue
            }
            let usable = ((try? images.read(childID: entry.paper.key.childID, answerUID: storage, page: page)) ?? nil)
                .map(ImagePayloadValidator.isUsable) ?? false
            if usableImageCache.count > 4000 { usableImageCache.removeAll() }
            usableImageCache[key] = usable
            if usable { return true }
        }
        return false
    }
}

private struct WrongbookPreview: View {
    let entry: WrongbookEntry
    let store: SQLitePaperContentRepository
    let images: PrivateImageStore
    @State private var preview: UIImage?
    @State private var isAnswer = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("\(SubjectNames.name(entry.paper.subjectID)) · 第 \(entry.question.name) 题").font(.subheadline.weight(.semibold)); Spacer(); Text("\(entry.question.score?.description ?? "—") / \(entry.question.fullMark?.description ?? "—")").font(.subheadline.bold()) }
            if let preview {
                Text(isAnswer ? "原始作答预览 · 学校未提供题干" : "原题预览").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                Image(uiImage: preview).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 150, alignment: .leading)
            } else { Text("图片未保存，可进入详情补齐或查看原卷").font(.caption).foregroundStyle(XiaoXianTheme.muted).padding(.vertical, 12) }
            if !entry.question.knowledge.isEmpty { Text(entry.question.knowledge.prefix(2).joined(separator: " · ")).font(.caption).foregroundStyle(XiaoXianTheme.muted) }
            Text(entry.paper.title).font(.caption2).foregroundStyle(XiaoXianTheme.muted).fixedSize(horizontal: false, vertical: true)
            HStack { Text(entry.corrected ? "学校已更正" : "失 \(entry.question.lost?.description ?? "—") 分"); Spacer(); Text(entry.reviewed ? "✓ 已回看" : entry.state.reviewedAt == nil ? "待回看" : "修订待回看") }.font(.caption).foregroundStyle(XiaoXianTheme.muted)
        }.modifier(SoftCard())
        .task(id: entry.id) {
            guard let content = try? store.content(for: entry.paper.key), let storage = content.questionStorageID else { return }
            // 题干图不一定存在，还可能是一张纯白占位图；按「题干 → 作答」顺序挑第一张可用图片。
            let candidates: [(pages: [Int], isAnswer: Bool)] = [
                (entry.question.stemPages ?? [], false),
                (entry.question.answerPages ?? [], true)
            ]
            for candidate in candidates {
                for page in candidate.pages {
                    guard let bytes = try? images.read(childID: entry.paper.key.childID, answerUID: storage, page: page),
                          ImagePayloadValidator.isUsable(bytes),
                          let image = UIImage(data: bytes) else { continue }
                    preview = image.preparingThumbnail(of: CGSize(width: 650, height: 300)) ?? image
                    isAnswer = candidate.isAnswer
                    return
                }
            }
        }
    }
}

private struct WrongbookDetail: View {
    let sequence: [WrongbookEntry]
    let initialID: String
    let store: SQLitePaperContentRepository
    let images: PrivateImageStore
    let downloader: DownloadPaperContent?
    let refreshScore: (@MainActor (PaperSnapshot) async throws -> PaperSnapshot)?
    let changed: () -> Void
    @State private var index: Int
    @State private var state = WrongbookState()
    @State private var note = ""
    @State private var editing = false
    @State private var message: String?
    private var entry: WrongbookEntry { sequence[min(index, max(sequence.count - 1, 0))] }
    private var reviewed: Bool { state.reviewedFingerprint == entry.fingerprint }

    init(sequence: [WrongbookEntry], initialID: String, store: SQLitePaperContentRepository,
         images: PrivateImageStore, downloader: DownloadPaperContent?,
         refreshScore: (@MainActor (PaperSnapshot) async throws -> PaperSnapshot)?, changed: @escaping () -> Void) {
        self.sequence = sequence
        self.initialID = initialID
        self.store = store
        self.images = images
        self.downloader = downloader
        self.refreshScore = refreshScore
        self.changed = changed
        // 与逐题详情一致：首帧就定位到点击的那一题，避免先渲染 sequence[0] 再纠正。
        _index = State(initialValue: sequence.firstIndex { $0.id == initialID } ?? 0)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(SubjectNames.name(entry.paper.subjectID)) · \(entry.question.score?.description ?? "—") / \(entry.question.fullMark?.description ?? "—") 分").font(XiaoXianTheme.heading())
                Text(entry.paper.title).font(.caption).foregroundStyle(XiaoXianTheme.muted)
                QuestionContentView(question: entry.question, model: PaperDetailModel(paper: entry.paper, store: store, images: images, credentials: KeychainCredentialStore(), downloader: downloader, refreshScore: refreshScore)).id(entry.id)
                NavigationLink("查看来源试卷与原卷") { PaperDetailView(model: PaperDetailModel(paper: entry.paper, store: store, images: images, credentials: KeychainCredentialStore(), downloader: downloader, refreshScore: refreshScore)) }.font(.subheadline)
                SectionHeading(title: "我的笔记")
                Button { note = state.note; editing = true } label: { Text(state.note.isEmpty ? "记下这次回看的发现…" : state.note).frame(maxWidth: .infinity, alignment: .leading).modifier(SoftCard()) }.buttonStyle(.plain)
                if let message { InlineMessage(text: message) }
                Text("已回看只记录回看进度，不代表已经掌握。").font(.caption).foregroundStyle(XiaoXianTheme.muted)
            }.padding(20)
        }.background(XiaoXianTheme.background).navigationTitle("第 \(entry.question.name) 题").navigationBarTitleDisplayMode(.inline)
            .onAppear { load() }
            .toolbar { Button(state.hidden ? "恢复" : "隐藏") { var next = state; next.hidden.toggle(); save(next) } }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button("上一题") { index -= 1; load() }.disabled(index == 0)
                    Button(reviewed ? "已回看 · 改回" : "标记已回看") { var next = state; next.reviewedFingerprint = reviewed ? nil : entry.fingerprint; next.reviewedAt = reviewed ? nil : Date(); save(next) }.buttonStyle(XiaoXianPrimaryStyle())
                    Button("下一题") { index += 1; load() }.disabled(index == sequence.count - 1)
                }.font(.caption).padding(12).background(.regularMaterial)
            }
            .sheet(isPresented: $editing) {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("记录思路、疑问或下次需要注意的地方").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                        TextEditor(text: $note).font(.subheadline).padding(8).scrollContentBackground(.hidden)
                            .background(.white, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(XiaoXianTheme.border, lineWidth: 1))
                    }.padding(20).background(XiaoXianTheme.background).navigationTitle("我的笔记").navigationBarTitleDisplayMode(.inline).toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { editing = false } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") { var next = state; next.note = note; save(next); if message == nil { editing = false } } }
                } }.interactiveDismissDisabled()
            }
    }
    private func load() { do { state = try store.wrongbookState(paper: entry.paper.key, number: entry.question.number) ?? WrongbookState(); message = nil } catch { message = "读取回看记录失败" } }
    private func save(_ value: WrongbookState) { do { try store.saveWrongbookState(value, paper: entry.paper.key, number: entry.question.number); state = value; message = nil; changed() } catch { message = "保存失败，请重试" } }
}
