import SwiftUI

/// Two browsing modes for the same locally stored results.
struct ResultsView: View {
    @State var papers: PaperPreviewModel
    @State var exams: ExamModel
    let content: SQLitePaperContentRepository
    let images: PrivateImageStore
    @State private var examMode = false
    @State private var search = ""
    @State private var subject: Int?
    @State private var unassigned = false
    @State private var selecting = false
    @State private var selected: Set<PaperKey> = []
    @State private var destination = false
    @State private var creating = false
    @State private var reflectionGroup: ExamGroup?
    @State private var paging = ListPaging()
    @State private var examPaging = ListPaging()
    @State private var exporting = false
    private var visible: [PaperSnapshot] {
        papers.papers.filter { paper in
            (subject == nil || subject == paper.subjectID) &&
            (!unassigned || !exams.memberships.contains { $0.paper == paper.key }) &&
            (search.isEmpty || paper.title.localizedCaseInsensitiveContains(search) || SubjectNames.name(paper.subjectID).contains(search))
        }.sorted { ($0.uploadTime ?? .distantPast) > ($1.uploadTime ?? .distantPast) }
    }
    /// 当前分页实际渲染的试卷；筛选变化时由 filterKey 复位。
    private var pagedVisible: [PaperSnapshot] { paging.page(visible) }
    private var days: [Date] { Array(Set(pagedVisible.map { day($0) })).sorted(by: >) }
    private func day(_ p: PaperSnapshot) -> Date { p.uploadTime.map { Calendar.current.startOfDay(for: $0) } ?? .distantPast }
    /// 筛选或浏览方式变化后回到第一页。
    private var filterKey: String { "\(subject.map(String.init) ?? "-")|\(unassigned)|\(search)|\(examMode)" }
    /// 默认显示全部成绩；“只看未整理”只是可选筛选，开启时在列表上方明确提示并可一键恢复。
    private var hasActiveFilter: Bool { unassigned || subject != nil || !search.isEmpty }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    homeHeader
                    SegmentedChoice(title: "浏览方式", selection: $examMode,
                                    options: [(false, "按试卷"), (true, "按考试")], disabled: selecting)
                    if examMode {
                        examList
                    } else {
                    HStack {
                        Text(selecting ? "选择试卷 · 已选 \(selected.count) 张" : "成绩记录").font(XiaoXianTheme.heading(.headline))
                        Spacer()
                        Button { exporting = true } label: {
                            Label("导出", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .padding(.vertical, 13)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(selecting)
                            .accessibilityIdentifier("home-export")
                        Button { selecting.toggle(); selected = [] } label: {
                            Text(selecting ? "取消" : "整理")
                                .font(.subheadline.weight(.semibold))
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(XiaoXianTheme.muted)
                        TextField("搜索试卷或科目", text: $search, axis: .vertical)
                            .submitLabel(.search)
                            .lineLimit(1...2)
                            .padding(.vertical, 12)
                            .accessibilityIdentifier("results-search")
                        Menu {
                            Picker("成绩范围", selection: $unassigned) {
                                Text("全部成绩").tag(false)
                                Text("只看未整理").tag(true)
                            }
                            Divider()
                            Button("清除筛选") { subject = nil; unassigned = false; search = "" }
                        } label: {
                            Image(systemName: hasActiveFilter ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                                .frame(width: 36, height: 44)
                                .accessibilityLabel("筛选成绩")
                                .accessibilityValue(unassigned ? "当前只看未整理" : "当前显示全部成绩")
                        }
                    }.font(.subheadline).padding(.horizontal, 12).background(XiaoXianTheme.field, in: RoundedRectangle(cornerRadius: 12))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            FilterChip(title: "全部", selected: subject == nil) { subject = nil }
                            ForEach(Set(papers.papers.map(\.subjectID)).sorted(), id: \.self) { id in
                                FilterChip(title: SubjectNames.name(id), selected: subject == id) { subject = id }
                            }
                        }
                    }
                    if let notice = papers.updateNotice {
                        HStack {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text("新增 \(notice.inserted) 张 · 修订 \(notice.revised) 张").font(.caption)
                            Spacer()
                            Button("知道了") { papers.acknowledgeUpdates() }.font(.caption.weight(.semibold))
                        }.padding(12).background(XiaoXianTheme.accent.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if papers.syncing { ProgressView().frame(maxWidth: .infinity, alignment: .leading) }
                    Text(papers.status).font(.caption2).foregroundStyle(XiaoXianTheme.muted).accessibilityIdentifier("papers-sync-status")
                    if unassigned {
                        Button { unassigned = false } label: {
                            HStack(spacing: 4) {
                                Text("只看未整理")
                                Image(systemName: "xmark.circle.fill")
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .foregroundStyle(XiaoXianTheme.ink)
                            .background(XiaoXianTheme.accent.opacity(0.55), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("当前只看未整理试卷，点按恢复全部成绩")
                    }
                    if let error = exams.error { InlineMessage(text: error) }
                    if visible.isEmpty { ContentUnavailableView("没有匹配的成绩", systemImage: "doc.text.magnifyingglass", description: Text("试试其他筛选，或检查学校更新。")) }
                    ForEach(days, id: \.self) { date in
                        Text(date == .distantPast ? "日期未提供" : date.formatted(.dateTime.month().day())).font(.caption).foregroundStyle(XiaoXianTheme.muted).padding(.top, 5)
                        CompactGroup {
                            ForEach(Array(pagedVisible.filter { day($0) == date }.enumerated()), id: \.element.key) { index, paper in
                                if index > 0 { CompactDivider() }
                                row(paper)
                            }
                        }
                    }
                    if paging.remaining(total: visible.count) > 0 {
                        AutoLoadMoreRow(remaining: paging.remaining(total: visible.count), unit: "张")
                            .padding(.top, 4)
                    }
                    }
                }.padding(20)
            }
            .navigationTitle(selecting ? "选择试卷" : "成绩").navigationBarTitleDisplayMode(.inline)
            .background(XiaoXianTheme.background).foregroundStyle(XiaoXianTheme.ink)
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await papers.refresh() }
            .autoPaging(enabled: !examMode && paging.remaining(total: visible.count) > 0) { paging.loadMore() }
            .autoPaging(enabled: examMode && examPaging.remaining(total: exams.groups.count) > 0) { examPaging.loadMore() }
            .onChange(of: filterKey) { _, _ in paging.reset(); examPaging.reset() }
            .safeAreaInset(edge: .bottom) {
                if selecting {
                    Button("已选 \(selected.count) 张 · 加入考试") { destination = true }
                        .buttonStyle(XiaoXianPrimaryStyle()).disabled(selected.isEmpty).padding(16).background(XiaoXianTheme.background)
                }
            }
            .confirmationDialog("加入考试", isPresented: $destination, titleVisibility: .visible) {
                ForEach(exams.groups) { group in Button(group.name) { exams.move(selected, to: group.id); if exams.error == nil { selected = []; selecting = false } } }
                Button("新建考试") { creating = true }
            } message: { Text("已归类的试卷会移到所选考试。") }
            .sheet(item: $reflectionGroup) { group in ExamReflectionView(model: exams, group: group) }
            .sheet(isPresented: $creating) { CreateExamView(model: exams, initialSelection: selected) }
            .sheet(isPresented: $exporting) {
                if let child = papers.selectedChild {
                    NavigationStack {
                        ExportView(papers: papers, exams: exams, content: content, child: child)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) { Button("关闭") { exporting = false } }
                            }
                    }
                }
            }
            .onChange(of: exams.memberships) { _, _ in selected = []; selecting = false }
        }
    }
    private var homeHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 16) {
                HStack(spacing: 9) {
                    Image("BrandMark").resizable().scaledToFit().frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 11)).accessibilityHidden(true)
                    Text("小闲").font(XiaoXianTheme.heading(.title2))
                }
                Spacer(minLength: 8)
                if papers.children.count > 1 {
                    Menu {
                        ForEach(papers.children, id: \.id) { child in Button(child.name) { Task { await papers.choose(child) } } }
                    } label: { Image(systemName: "person.2").font(.subheadline).frame(width: 44, height: 44).accessibilityLabel("切换学生") }
                }
                Button { Task { await papers.refresh() } } label: {
                    VStack(alignment: .trailing, spacing: 5) {
                        Text(papers.selectedChild.map { "\($0.name)的学习记录" } ?? "陪孩子记录每一次成长")
                            .font(.caption).multilineTextAlignment(.trailing)
                        HStack(spacing: 5) {
                            if papers.syncing { ProgressView().controlSize(.mini) }
                            Text(papers.syncing ? "正在更新…" : papers.authenticationExpired ? "登录已过期" : papers.lastCheckedAt.map { "更新于 " + $0.formatted(.dateTime.hour().minute().locale(Locale(identifier: "zh_CN"))) } ?? "点击检查更新")
                            if !papers.syncing { Image(systemName: "arrow.clockwise").font(.caption2) }
                        }.font(.caption2)
                    }.foregroundStyle(XiaoXianTheme.muted).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(papers.syncing).accessibilityLabel("学校成绩更新状态，点击刷新")
            }
            if let group = exams.groups.first {
                NavigationLink { examDetail(group) } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text("最近整理的考试").font(.caption).foregroundStyle(XiaoXianTheme.muted); Spacer(); Image(systemName: "chevron.right").font(.caption) }
                        Text(group.name).font(XiaoXianTheme.heading(.title3))
                        examMetrics(group)
                        if !group.reflection.isEmpty { Text(group.reflection).font(.caption.weight(.semibold)) }
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(XiaoXianTheme.accent, in: RoundedRectangle(cornerRadius: 16))
                }.buttonStyle(.plain)
            } else {
                Button { creating = true } label: {
                    HStack { Image(systemName: "books.vertical"); Text("把各科试卷整理成一次考试"); Spacer(); Image(systemName: "plus") }
                        .font(.subheadline).padding(14).background(XiaoXianTheme.accent.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain)
            }
        }.padding(.top, 4)
    }
    private var examList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("我整理的考试").font(XiaoXianTheme.heading(.headline))
                Spacer()
                Button { exporting = true } label: {
                    Label("导出", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }.buttonStyle(.plain).accessibilityIdentifier("home-export-exams")
                Button { creating = true } label: { Label("新建考试", systemImage: "plus").font(.subheadline).frame(minHeight: 44) }
            }
            if let error = exams.error { InlineMessage(text: error) }
            if exams.groups.isEmpty { ContentUnavailableView("还没有整理考试", systemImage: "books.vertical", description: Text("选择各科试卷，手动归入同一次考试。")) }
            ForEach(Array(exams.groups.prefix(examPaging.limit))) { group in
                VStack(alignment: .leading, spacing: 8) {
                    NavigationLink { examDetail(group) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(group.name).font(XiaoXianTheme.heading(.headline))
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                            }
                            Text("\(exams.papers(in: group).count) 张试卷 · 手动整理").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                            examMetrics(group)
                            if !group.reflection.isEmpty { Text(group.reflection).font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 5).background(XiaoXianTheme.accent.opacity(0.4), in: Capsule()) }
                            if !group.note.isEmpty { Text(group.note).font(.caption).foregroundStyle(XiaoXianTheme.muted).lineLimit(2) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    examPaperSublist(group)
                    Rectangle().fill(XiaoXianTheme.border).frame(height: 1)
                    Button { reflectionGroup = group } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.and.pencil").font(.caption)
                            Text(group.reflection.isEmpty && group.note.isEmpty ? "添加标签与笔记" : "编辑标签与笔记").font(.caption.weight(.medium))
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                        }
                        .foregroundStyle(XiaoXianTheme.ink)
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.modifier(SoftCard())
            }
            if examPaging.remaining(total: exams.groups.count) > 0 {
                AutoLoadMoreRow(remaining: examPaging.remaining(total: exams.groups.count), unit: "场")
            }
            if !exams.ungrouped.isEmpty {
                Button { examMode = false; unassigned = true; subject = nil; search = "" } label: {
                    HStack { Text("还有 \(exams.ungrouped.count) 张试卷未整理"); Spacer(); Image(systemName: "chevron.right") }.font(.subheadline).frame(minHeight: 44)
                }.buttonStyle(.plain)
            }
        }
    }
    private func examDetail(_ group: ExamGroup) -> some View {
        ExamDetailView(model: exams, groupID: group.id, contentStore: content, images: images, downloader: papers.downloader, refreshScore: papers.refreshPaper)
            .toolbar(.visible, for: .navigationBar)
    }
    private static let examSublistLimit = 9
    /// 考试卡片里的成绩列表：不再套独立容器，直接作为卡片内容逐行排布，
    /// 用细分隔线区分科目，和考试信息共用同一张卡片背景。
    @ViewBuilder private func examPaperSublist(_ group: ExamGroup) -> some View {
        let groupPapers = exams.papers(in: group)
        if !groupPapers.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(groupPapers.prefix(Self.examSublistLimit).enumerated()), id: \.element.key) { index, paper in
                    if index > 0 { sublistDivider }
                    NavigationLink {
                        PaperDetailView(model: PaperDetailModel(paper: paper, store: content, images: images, credentials: KeychainCredentialStore(), downloader: papers.downloader, refreshScore: papers.refreshPaper), exams: exams)
                            .toolbar(.visible, for: .navigationBar)
                    } label: {
                        ExamPaperCompactRow(paper: paper)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("exam-list-paper-\(paper.key.answerUID)")
                }
                if groupPapers.count > Self.examSublistLimit {
                    sublistDivider
                    NavigationLink { examDetail(group) } label: {
                        HStack {
                            Text("还有 \(groupPapers.count - Self.examSublistLimit) 张试卷").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                        }
                        .frame(minHeight: 38).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
    private var sublistDivider: some View {
        Rectangle().fill(XiaoXianTheme.border.opacity(0.85)).frame(height: 1).padding(.leading, 0)
    }
    private func examMetrics(_ group: ExamGroup) -> some View {
        HStack(alignment: .top, spacing: 0) {
            metric("手动总分", value: { if case .available(let score, _) = exams.total(in: group) { return score.description }; return "—" }())
            metric("班级排名 · 手填", value: group.classRank.map { "\($0)" } ?? "—")
            metric("年级排名 · 手填", value: group.gradeRank.map { "\($0)" } ?? "—")
        }.padding(.vertical, 6)
    }
    private func metric(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(XiaoXianTheme.number(.title3)).monospacedDigit().lineLimit(1)
            Text(label).font(.caption2).foregroundStyle(XiaoXianTheme.muted)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func totalText(_ group: ExamGroup) -> String {
        switch exams.total(in: group) {
        case .noSelection: "尚未设置总分"
        case .missing(let count): "\(count) 张成绩待补齐"
        case .available(let score, let count): "手动汇总 \(score) 分 · 计入 \(count) 张卷"
        }
    }
    private func rankText(_ group: ExamGroup) -> String {
        [group.classRank.map { "班级第 \($0) 名" }, group.gradeRank.map { "年级第 \($0) 名" }].compactMap { $0 }.joined(separator: " · ") + " · 手填"
    }
    @ViewBuilder private func row(_ paper: PaperSnapshot) -> some View {
        if selecting {
            Button { if !selected.insert(paper.key).inserted { selected.remove(paper.key) } } label: {
                HStack(spacing: 0) { Image(systemName: selected.contains(paper.key) ? "checkmark.circle.fill" : "circle").padding(.leading,16); PaperRow(paper: paper) }
            }.buttonStyle(.plain).accessibilityValue(selected.contains(paper.key) ? "已选择" : "未选择")
        } else {
            NavigationLink {
                PaperDetailView(model: PaperDetailModel(paper: paper, store: content, images: images, credentials: KeychainCredentialStore(), downloader: papers.downloader, refreshScore: papers.refreshPaper), exams: exams)
                    .toolbar(.visible, for: .navigationBar)
            } label: { PaperRow(paper: paper, needsVerification: papers.missingPaperIDs.contains(paper.key.answerUID)) }.buttonStyle(.plain)
                .accessibilityIdentifier("results-paper-\(paper.key.answerUID)")
        }
    }
}


/// 考试卡片内的成绩行：科目、分数与班排/校排在同一行，读起来像卡片内容而不是表格。
struct ExamPaperCompactRow: View {
    let paper: PaperSnapshot
    var body: some View {
        HStack(spacing: 8) {
            Text(SubjectNames.name(paper.subjectID))
                .font(.subheadline.weight(.medium))
                .frame(width: 42, alignment: .leading)
            Text(paper.rawScore.map { "\($0)" } ?? "—")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            Spacer(minLength: 8)
            Text(ranks)
                .font(.caption).foregroundStyle(XiaoXianTheme.muted)
                .lineLimit(1)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
        }
        .padding(.vertical, 9)
        .frame(minHeight: 40)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(SubjectNames.name(paper.subjectID)) \(paper.rawScore.map { "\($0) 分" } ?? "待补齐") 班排 \(paper.classRank.map { "\($0)" } ?? "未提供") 校排 \(paper.gradeRank.map { "\($0)" } ?? "未提供")")
        .accessibilityHint("打开这张试卷的详情")
    }
    private var ranks: String {
        "班排 \(paper.classRank.map { "\($0)" } ?? "—") · 校排 \(paper.gradeRank.map { "\($0)" } ?? "—")"
    }
}
