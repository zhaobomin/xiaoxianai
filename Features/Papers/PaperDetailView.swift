import SwiftUI

/// 一张已落盘的题目图片。`id` 对应存储位置（storageID + 页码），
/// 供 SwiftUI 复用 UI 视图时判断是否需要换图。
struct QuestionImage: Identifiable, Equatable {
    let id: String
    let data: Data
}

@MainActor @Observable
final class PaperDetailModel {
    private(set) var paper: PaperSnapshot
    private let refreshScore: (@MainActor (PaperSnapshot) async throws -> PaperSnapshot)?
    private let credentials: any CredentialStoring
    private(set) var analysis: PaperAnalysis?
    private(set) var analysisBusy = false
    private(set) var analysisMessage: String?
    private let store: any PaperContentStoring
    private let images: PrivateImageStore
    private let downloader: DownloadPaperContent
    private(set) var content: PaperContent?
    private(set) var savedPages: [Int] = []
    private(set) var message: String?
    private(set) var busy = false
    private(set) var completed = 0
    private(set) var total = 0
    /// 题目图片按 storageID+页码缓存，避免列表滚动/详情重绘时反复读盘与校验。
    private var questionImageCache: [String: QuestionImage] = [:]
    private var questionImageOrder: [String] = []
    private var missingQuestionImages: Set<String> = []
    private var thumbnailCache: [String: UIImage] = [:]
    private var decodedImageCache: [String: UIImage] = [:]
    private let questionImageCacheLimit = 96
    private let thumbnailCacheLimit = 120
    private let decodedImageCacheLimit = 16

    init(paper: PaperSnapshot, store: any PaperContentStoring, images: PrivateImageStore,
         credentials: any CredentialStoring, downloader: DownloadPaperContent? = nil,
         refreshScore: (@MainActor (PaperSnapshot) async throws -> PaperSnapshot)? = nil) {
        self.credentials = credentials
        self.refreshScore = refreshScore
        self.paper = paper; self.store = store; self.images = images
        self.downloader = downloader ?? DownloadPaperContent(upstream: SchoolContentClient(), contentStore: store,
                                               images: images, credentials: credentials)
        load()
    }

    var contentStore: any PaperContentStoring { store }
    var imageStore: PrivateImageStore { images }
    var scoreRefresher: (@MainActor (PaperSnapshot) async throws -> PaperSnapshot)? { refreshScore }

    func load() {
        do {
            analysis = try (store as? any PaperAnalysisStoring)?.analysis(for: paper.key)
            content = try store.content(for: paper.key)
            savedPages = try images.pages(childID: paper.key.childID, answerUID: content?.imageStorageID ?? paper.key.answerUID)
        } catch { message = error.localizedDescription }
    }

    func checkScore() async {
        guard let refreshScore else { return }
        do { paper = try await refreshScore(paper) }
        catch is CancellationError { }
        catch { message = "暂未核对最新成绩，当前显示本机记录" }
    }

    func refreshAnalysis() async {
        guard !analysisBusy, let analysisStore = store as? any PaperAnalysisStoring else { return }
        analysisBusy = true; defer { analysisBusy = false }
        do {
            guard let session = try credentials.load() else { throw SchoolAuthError.expired }
            let result: (PaperAnalysis, Bool)
            do { result = try await SchoolAnalysisClient().refresh(paper, previous: analysis, token: session.accessToken) }
            catch SchoolAuthError.expired {
                let refreshed = try await SessionRefreshCoordinator.shared.refresh(session, credentials: credentials, authentication: SchoolAPIClient())
                result = try await SchoolAnalysisClient().refresh(paper, previous: analysis, token: refreshed.accessToken)
            }
            try Task.checkCancellation()
            try analysisStore.saveAnalysis(result.0); analysis = result.0
            analysisMessage = result.1 ? "部分分析暂未更新，已保留此前数据。" : nil
        } catch is CancellationError { }
        catch { analysisMessage = "暂未更新学校分析，已保存数据仍可查看。" }
    }

    func download() async {
        guard !busy else { return }
        busy = true; completed = 0; total = 0; message = nil
        defer { busy = false }
        do {
            content = try await downloader.run(paper, force: true) { [weak self] progress in
                await MainActor.run {
                    self?.completed = progress.savedPages
                    self?.total = progress.totalPages
                    self?.load()
                }
            }
            load()
            message = "错题和原卷已保存在本机"
        } catch { load(); message = "下载未完成，已保存的页仍可查看。\(error.localizedDescription)" }
    }

    func questionImages(_ embedded: [Data]?, pages: [Int]?) -> [QuestionImage] {
        let stored = storedQuestionImages(pages)
        return stored.isEmpty ? embeddedQuestionImages(embedded) : stored
    }

    /// 列表缩略图只需要第一张可用图片，避免把整题图片都读进内存。
    func firstQuestionImage(_ embedded: [Data]?, pages: [Int]?) -> QuestionImage? {
        storedQuestionImages(pages).first ?? embeddedQuestionImages(embedded).first
    }

    /// 列表行的缩略图：只解码第一张可用图片并缓存，滚动/重绘不再重复解码。
    func previewImage(_ embedded: [Data]?, pages: [Int]?) -> UIImage? {
        guard let item = firstQuestionImage(embedded, pages: pages) else { return nil }
        if let cached = thumbnailCache[item.id] { return cached }
        guard let image = UIImage(data: item.data) else { return nil }
        let thumbnail = image.preparingThumbnail(of: CGSize(width: 1200, height: 900)) ?? image
        thumbnailCache[item.id] = thumbnail
        if thumbnailCache.count > thumbnailCacheLimit { thumbnailCache.removeAll() }
        return thumbnail
    }

    /// 详情页大图：解码后缓存，切题/展开解析时不再重复解码。
    func decodedImage(_ item: QuestionImage) -> UIImage? {
        if let cached = decodedImageCache[item.id] { return cached }
        guard let image = UIImage(data: item.data) else { return nil }
        decodedImageCache[item.id] = image
        if decodedImageCache.count > decodedImageCacheLimit { decodedImageCache.removeAll() }
        return image
    }

    private func storedQuestionImages(_ pages: [Int]?) -> [QuestionImage] {
        guard let storageID = content?.questionStorageID, let pages else { return [] }
        var result: [QuestionImage] = []
        for page in pages {
            let id = "\(storageID)-\(page)"
            if let cached = questionImageCache[id] {
                result.append(cached)
                continue
            }
            if missingQuestionImages.contains(id) { continue }
            guard let data = try? images.read(childID: paper.key.childID, answerUID: storageID, page: page),
                  ImagePayloadValidator.isUsable(data) else {
                missingQuestionImages.insert(id)
                continue
            }
            let image = QuestionImage(id: id, data: data)
            questionImageCache[id] = image
            questionImageOrder.append(id)
            if questionImageOrder.count > questionImageCacheLimit {
                let evicted = questionImageOrder.removeFirst()
                questionImageCache.removeValue(forKey: evicted)
            }
            result.append(image)
        }
        return result
    }

    private func embeddedQuestionImages(_ embedded: [Data]?) -> [QuestionImage] {
        (embedded ?? []).enumerated().compactMap { index, data in
            guard ImagePayloadValidator.isUsable(data) else { return nil }
            return QuestionImage(id: "embedded-\(index)", data: data)
        }
    }

    func image(page: Int) -> UIImage? {
        guard let data = try? images.read(childID: paper.key.childID, answerUID: content?.imageStorageID ?? paper.key.answerUID, page: page) else { return nil }
        return UIImage(data: data)
    }

    func clear() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        do {
            try await downloader.clear(paper.key)
            content = nil; savedPages = []; message = "本机原卷与错题已清理"
        } catch { message = error.localizedDescription }
    }
}

struct PaperDetailView: View {
    @State var model: PaperDetailModel
    var exams: ExamModel? = nil
    @State private var confirmClear = false
    @State private var readingPage: Int?
    @State private var onlyLost = false
    @State private var lossOrder = false
    @State private var detailTab = "概览"
    @State private var questionPaging = ListPaging()
    private var history: [PaperSnapshot] {
        (exams?.snapshots ?? []).filter { $0.subjectID == model.paper.subjectID && $0.key != model.paper.key }
            .sorted { ($0.uploadTime ?? .distantPast) > ($1.uploadTime ?? .distantPast) }
    }
    /// 逐题列表的筛选/排序结果，供分页与自动加载使用。
    private var filteredQuestions: [PaperQuestion] {
        let questions = model.content?.questions ?? []
        return questions.filter { !onlyLost || ($0.lost ?? 0) > 0 }.sorted {
            lossOrder ? ($0.lost ?? -1) > ($1.lost ?? -1) : questions.firstIndex(of: $0)! < questions.firstIndex(of: $1)!
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.paper.title).font(XiaoXianTheme.heading())
                    if let date = model.paper.uploadTime { Text(date, style: .date).font(.caption).foregroundStyle(XiaoXianTheme.muted) }
                }
                CompactSummary {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("原始分").font(.caption)
                        Text(model.paper.rawScore?.description ?? "待补齐").font(XiaoXianTheme.number(.largeTitle))
                        if let full = model.paper.fullMarks { Text("满分 \(full)").font(.caption) }
                    }
                } action: {
                    VStack(alignment: .trailing, spacing: 4) {
                        if let score = model.paper.degreeScore { Text("赋分 \(score)").font(.headline) }
                        if let degree = model.paper.degree { Text(degree).font(.subheadline) }
                    }
                }
                HStack(spacing: 6) {
                    ForEach(["概览", "逐题", "原卷"], id: \.self) { tab in
                        Button { detailTab = tab } label: {
                            Text(tab).font(.subheadline.weight(detailTab == tab ? .semibold : .regular))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(alignment: .bottom) { if detailTab == tab { Capsule().fill(XiaoXianTheme.ink).frame(height: 3).padding(.horizontal, 25) } }
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                if detailTab == "概览" {
                section("排名与比较") {
                    VStack(spacing: 0) {
                        dataRow("班级排名", model.paper.classRank.map { "第 \($0) 名" } ?? "学校未提供")
                        CompactDivider()
                        dataRow("年级排名", model.paper.gradeRank.map { "第 \($0) 名" } ?? "学校未提供")
                        if let mean = model.paper.classMean { CompactDivider(); dataRow("班级均分", mean.description) }
                        if let mean = model.paper.gradeMean { CompactDivider(); dataRow("年级均分", mean.description) }
                    }
                }
                PaperAnalysisView(model: model)
                section("同科历史") {
                    VStack(alignment: .leading, spacing: 0) {
                        if history.isEmpty { Text("积累更多同科记录后，可在这里回顾表现。").padding(16) }
                        ForEach(Array(history.prefix(5).enumerated()), id: \.element.key) { index, paper in
                            if index > 0 { CompactDivider() }
                            NavigationLink {
                                PaperDetailView(model: PaperDetailModel(paper: paper, store: model.contentStore, images: model.imageStore, credentials: KeychainCredentialStore(), refreshScore: model.scoreRefresher), exams: exams)
                            } label: { PaperRow(paper: paper) }.buttonStyle(.plain)
                        }
                        Text("不同试卷难度与分制可能不同，不直接以分数变化判断进退。").font(.caption).foregroundStyle(XiaoXianTheme.muted).padding(16)
                    }
                }
                }
                if detailTab == "逐题" {
                section("逐题作答") {
                    VStack(alignment: .leading, spacing: 0) {
                        if let questions = model.content?.questions, !questions.isEmpty {
                            let summary = QuestionSummary(questions)
                            Text("满分 \(summary.full) 题 · 部分得分 \(summary.partial) 题 · 未得分 \(summary.zero) 题").font(.subheadline).padding(16)
                            if let score = summary.score, let maximum = summary.maximum {
                                Text("逐题合计 \(score) / \(maximum) 分").font(.caption).padding(.horizontal,16)
                                if score != model.paper.rawScore { Text("逐题合计与学校成绩不同，以学校发布成绩为准。").font(.caption).foregroundStyle(XiaoXianTheme.muted).padding(.horizontal,16) }
                            }
                            SegmentedChoice(title: "题目范围", selection: $onlyLost,
                                            options: [(false, "全部题"), (true, "失分题")])
                                .padding(16)
                            Toggle("按失分从多到少", isOn: $lossOrder)
                                .font(.caption)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                            let shown = filteredQuestions
                            let pagedShown = questionPaging.page(shown)
                            ForEach(pagedShown) { question in
                                CompactDivider()
                                NavigationLink {
                                    QuestionDetailView(questions: shown, initialID: question.id, model: model)
                                } label: {
                                    QuestionPreviewRow(question: question, model: model)
                                }.buttonStyle(.plain)
                            }
                            if questionPaging.remaining(total: shown.count) > 0 {
                                CompactDivider()
                                AutoLoadMoreRow(remaining: questionPaging.remaining(total: shown.count), unit: "题")
                                    .padding(.horizontal, 16)
                            }
                            Text("逐题统计不重复累计大题与子题；选做规则未确认时以学校总分为准。").font(.caption).foregroundStyle(XiaoXianTheme.muted).padding(16)
                        } else {
                            VStack(alignment: .leading, spacing: 12) {
                                Label("题目内容尚未补齐", systemImage: "text.book.closed").font(.headline)
                                Text("当前本机只有旧版错题摘要。获取完整内容后，可直接看到题目、得分与满分、孩子作答和解析。").font(.subheadline).foregroundStyle(XiaoXianTheme.muted)
                                Button { Task { await model.download() } } label: {
                                    HStack { if model.busy { ProgressView().tint(.white) }; Text(model.busy ? "正在获取题目与图片…" : "获取完整题目与作答") }
                                }.buttonStyle(XiaoXianPrimaryStyle()).disabled(model.busy)
                                if model.busy { Text("图片较多时需要一些时间，可继续查看已有成绩。").font(.caption).foregroundStyle(XiaoXianTheme.muted) }
                                if let message = model.message { Text(message).font(.caption).foregroundStyle(XiaoXianTheme.muted) }
                            }.padding(16)

                        }
                    }
                }
                }
                if detailTab == "原卷" {
                section("原卷") {
                    VStack(alignment: .leading, spacing: 12) {
                        if let first = model.savedPages.first, let image = model.image(page: first) {
                            Button { readingPage = first } label: {
                                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220).frame(maxWidth: .infinity)
                            }.buttonStyle(.plain).accessibilityLabel("打开原卷，共 \(model.savedPages.count) 页，可缩放")
                            Text("已保存 \(model.savedPages.count) 页 · 可离线阅读").font(.subheadline)
                        } else { Text("尚未保存原卷").foregroundStyle(XiaoXianTheme.muted) }
                        if let content = model.content {
                            Text("最近核对：\(content.checkedAt.formatted(date: .abbreviated, time: .shortened))").font(.caption)
                            if content.sourceSnapshot != model.paper { Text("当前为上次保存版本，可检查内容更新。").font(.caption) }
                            if model.savedPages.count < content.pages.count { Text("部分保存：\(model.savedPages.count)/\(content.pages.count) 页").font(.caption) }
                        }
                        CompactActionButton(title: model.busy ? "正在保存" : (model.content == nil ? "保存原卷与错题" : "检查内容更新"), symbol: "arrow.down.circle", busy: model.busy) { Task { await model.download() } }
                        if model.busy { ProgressView(value: Double(model.completed), total: Double(max(model.total, 1))) }
                    }.padding(16)
                }
                }
                if let exams {
                    section("所属考试") {
                        Menu {
                            ForEach(exams.groups) { group in Button(group.name) { exams.move(model.paper.key, to: group.id) } }
                            Button("移回待归类") { exams.move(model.paper.key, to: nil) }
                        } label: {
                            dataRow(exams.memberships.first { $0.paper == model.paper.key }.flatMap { item in exams.groups.first { $0.id == item.examID }?.name } ?? "未整理", "更改")
                        }.buttonStyle(.plain)
                        if let error = exams.error { Text(error).font(.footnote).foregroundStyle(.red) }
                    }
                }
                if let message = model.message { Text(message).font(.footnote).foregroundStyle(XiaoXianTheme.muted) }
            }.padding(20)
        }
        .foregroundStyle(XiaoXianTheme.ink).background(XiaoXianTheme.background)
        .navigationTitle("试卷详情").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button("重新核对成绩") { Task { await model.checkScore() } }
                Button("清理本机原卷与错题", role: .destructive) { confirmClear = true }.disabled(model.busy || model.savedPages.isEmpty)
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("更多操作") }
        }
        .fullScreenCover(isPresented: Binding(get: { readingPage != nil }, set: { if !$0 { readingPage = nil } })) {
            if let page = readingPage { OriginalPaperReader(model: model, initialPage: page) }
        }
        .task { await model.checkScore(); await model.refreshAnalysis() }
        .task(id: detailTab) {
            if detailTab == "逐题", model.content?.questions == nil { await model.download() }
            else { model.load() }
        }
        .onChange(of: onlyLost) { _, _ in questionPaging.reset() }
        .onChange(of: lossOrder) { _, _ in questionPaging.reset() }
        .autoPaging(enabled: detailTab == "逐题" && questionPaging.remaining(total: filteredQuestions.count) > 0) { questionPaging.loadMore() }
        .confirmationDialog("清理后可重新下载；成绩和考试归类仍保留。", isPresented: $confirmClear) {
            Button("清理本机原卷与错题", role: .destructive) { Task { await model.clear() } }
        }
    }
    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(XiaoXianTheme.heading(.headline)).accessibilityAddTraits(.isHeader)
            CompactGroup { content() }
        }
    }
    private func dataRow(_ title: String, _ value: String) -> some View {
        HStack { Text(title); Spacer(minLength: 12); Text(value).foregroundStyle(XiaoXianTheme.muted) }
            .font(.subheadline).padding(16).frame(minHeight: 44).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}


private struct OriginalPaperReader: View {
    @Environment(\.dismiss) private var dismiss
    let model: PaperDetailModel
    @State private var page: Int
    /// 只保留当前页 ±1 的已解码图片，避免一次把整卷大图读进内存。
    @State private var loadedImages: [Int: UIImage] = [:]

    init(model: PaperDetailModel, initialPage: Int) {
        self.model = model
        _page = State(initialValue: initialPage)
    }

    private var pageNumbers: [Int] { model.savedPages }

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                ForEach(pageNumbers, id: \.self) { number in
                    Group {
                        if let image = loadedImages[number] {
                            ZoomablePaperImage(image: image, identity: pageIdentity(number))
                        } else {
                            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .tag(number)
                    .accessibilityLabel("原卷第 \(number) 页")
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(XiaoXianTheme.background)
            .navigationTitle("第 \(page) 页 · 共 \(pageNumbers.count) 页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("上一页") { step(-1) }.disabled(page == pageNumbers.first)
                    Spacer()
                    Text("双指缩放 · 左右翻页").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("下一页") { step(1) }.disabled(page == pageNumbers.last)
                }
            }
        }
        .onAppear { focusPage(page) }
        .onChange(of: page) { _, newValue in focusPage(newValue) }
        .onChange(of: model.content?.imageStorageID) { _, _ in
            // 内容被强刷后同一页码可能是新图，重新按新存储目录加载。
            loadedImages = [:]
            focusPage(page)
        }
    }

    /// 加载当前页与前后各一页，并释放其它页的图片。
    private func focusPage(_ number: Int) {
        let numbers = pageNumbers
        guard !numbers.isEmpty else { return }
        if !numbers.contains(number) { page = numbers[0]; return }
        let index = numbers.firstIndex(of: number) ?? 0
        let wanted = Set([index - 1, index, index + 1]
            .filter { numbers.indices.contains($0) }
            .map { numbers[$0] })
        loadedImages = loadedImages.filter { wanted.contains($0.key) }
        for wantedNumber in wanted where loadedImages[wantedNumber] == nil {
            loadedImages[wantedNumber] = model.image(page: wantedNumber)
        }
    }

    /// 身份带上版本号：阅读期间若发生内容强刷（同页码、新存储目录），也要换成新图。
    private func pageIdentity(_ number: Int) -> String {
        let storage = model.content?.imageStorageID ?? model.paper.key.answerUID
        return "paper-\(storage)-\(number)"
    }

    private func step(_ offset: Int) {
        let numbers = pageNumbers
        guard let index = numbers.firstIndex(of: page), numbers.indices.contains(index + offset) else { return }
        page = numbers[index + offset]
    }
}

private struct ZoomablePaperImage: UIViewRepresentable {
    let image: UIImage
    /// 视图身份不变时 UIKit 会复用同一个 UIScrollView；必须靠这个键判断是否需要换图。
    let identity: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.accessibilityIdentifier = "original-paper-zoom"
        scroll.accessibilityValue = "100%"
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        context.coordinator.imageView = imageView
        context.coordinator.identity = identity
        return scroll
    }

    func updateUIView(_ view: UIScrollView, context: Context) {
        // makeUIView 只在视图第一次创建时设置图片；切题、重新下载等数据变化只会走到这里。
        // 之前这里是空实现，UIKit 复用旧视图时图片永远停在第一次渲染的那一张。
        guard context.coordinator.identity != identity else { return }
        context.coordinator.identity = identity
        context.coordinator.imageView?.image = image
        view.setZoomScale(view.minimumZoomScale, animated: false)
        view.contentOffset = .zero
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var imageView: UIImageView?
        var identity: String?
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            scrollView.accessibilityValue = "\(Int((scrollView.zoomScale * 100).rounded()))%"
        }
    }
}

struct QuestionDetailView: View {
    let questions: [PaperQuestion]
    let initialID: String
    let model: PaperDetailModel
    @State private var selectedID: String

    init(questions: [PaperQuestion], initialID: String, model: PaperDetailModel) {
        self.questions = questions
        self.initialID = initialID
        self.model = model
        // 不能等 onAppear 再切题：首帧会先渲染 questions[0]，图片视图拿到的就是第一题的图。
        _selectedID = State(initialValue: initialID)
    }

    private var index: Int { min(questions.firstIndex { $0.id == selectedID } ?? 0, max(questions.count - 1, 0)) }
    @ViewBuilder var body: some View {
        if questions.isEmpty {
            Text("没有可显示的题目").font(.caption).foregroundStyle(XiaoXianTheme.muted)
        } else {
            let question = questions[index]
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(question.score?.description ?? "—") / \(question.fullMark?.description ?? "—") 分").font(XiaoXianTheme.number(.largeTitle))
                    Text(question.lost.map { "失 \($0) 分 · \(question.status)" } ?? "评分数据待核对").foregroundStyle(XiaoXianTheme.muted)
                    // .id 强制每题使用独立的图片视图，避免 UIView 复用后沿用上一题的图片。
                    QuestionContentView(question: question, model: model).id(question.id)
                }.padding(16)
            }.background(XiaoXianTheme.background)
                .navigationTitle("第 \(question.name) 题").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("上一题") { selectedID = questions[index - 1].id }.disabled(index == 0)
                        Spacer()
                        Button("下一题") { selectedID = questions[index + 1].id }.disabled(index == questions.count - 1)
                    }
                }
        }
    }
}

private struct QuestionPreviewRow: View {
    let question: PaperQuestion
    let model: PaperDetailModel
    var body: some View {
        // 很多科目/题目上游只给作答图，没有题干图；列表先看题干，再回退到作答图。
        let stemPreview = model.previewImage(question.stemImages, pages: question.stemPages)
        let preview = stemPreview ?? model.previewImage(question.answerImages, pages: question.answerPages)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("第 \(question.name) 题").font(.subheadline.weight(.semibold))
                if question.optional == true { Text("选做").font(.caption2).foregroundStyle(XiaoXianTheme.muted) }
                Spacer()
                Text("\(question.score?.description ?? "—") / \(question.fullMark?.description ?? "—") 分").font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
            }
            HStack(spacing: 8) {
                Text(question.status)
                if let lost = question.lost, lost > 0 { Text("失 \(lost) 分").foregroundStyle(.red) }
            }.font(.caption).foregroundStyle(XiaoXianTheme.muted)
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 150, alignment: .topLeading)
                    .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel(stemPreview == nil ? "第 \(question.name) 题作答预览（学校未提供题干图）" : "第 \(question.name) 题原题预览")
                Text(stemPreview == nil ? "原始作答预览 · 学校未提供题干" : "原题预览")
                    .font(.caption2).foregroundStyle(XiaoXianTheme.muted)
            } else {
                Text("学校未提供题干图片，点击查看作答与评分详情").font(.caption).foregroundStyle(XiaoXianTheme.muted)
            }
            if !question.knowledge.isEmpty { Text(question.knowledge.prefix(3).joined(separator: " · ")).font(.caption2).foregroundStyle(XiaoXianTheme.muted).lineLimit(2) }
            if let answer = question.studentAnswer, !answer.isEmpty { Text("作答：" + answer).font(.caption).foregroundStyle(XiaoXianTheme.muted).lineLimit(2) }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

struct QuestionContentView: View {
    let question: PaperQuestion
    let model: PaperDetailModel
    @State private var answerExpanded = false

    @ViewBuilder private func imageSection(_ images: [QuestionImage], empty: String) -> some View {
        if images.isEmpty {
            Text(empty).font(.caption).foregroundStyle(XiaoXianTheme.muted)
        } else {
            ForEach(images) { item in
                if let image = model.decodedImage(item) {
                    ZoomablePaperImage(image: image, identity: item.id)
                        .frame(height: 320)
                        .background(.white)
                }
            }
        }
    }

    var body: some View {
        let stem = model.questionImages(question.stemImages, pages: question.stemPages)
        let answer = model.questionImages(question.answerImages, pages: question.answerPages)
        let solution = model.questionImages(question.solutionImages, pages: question.solutionPages)
        VStack(alignment: .leading, spacing: 16) {
                Text("原题").font(.headline)
                imageSection(stem, empty: "学校未提供题干图片")
                Text("孩子的作答与批阅").font(.headline)
                imageSection(answer, empty: "学校未提供作答图片")
                Text(question.studentAnswer ?? "学校暂未提供文字作答，请查看已保存作答图片或原卷。").modifier(SoftCard())
                if let note = question.markingNote { Text("批阅明细").font(.headline); Text(note).modifier(SoftCard()) }
                DisclosureGroup("标准答案与解析", isExpanded: $answerExpanded) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(question.rightAnswer ?? "学校暂未提供文字答案")
                        imageSection(solution, empty: "学校未提供解析图片")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical,12)
                }.modifier(SoftCard())
                if !question.knowledge.isEmpty { Text("知识点").font(.headline); Text(question.knowledge.joined(separator: " · ")) }
        }
    }
}
