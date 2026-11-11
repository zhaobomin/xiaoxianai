import SwiftUI

@MainActor @Observable
final class ExamModel {
    private let store: any ExamStoring
    private let papers: any PaperStoring
    var childID: String?
    private(set) var groups: [ExamGroup] = []
    private(set) var memberships: [ExamMembership] = []
    private(set) var snapshots: [PaperSnapshot] = []
    var error: String?

    init(store: any ExamStoring, papers: any PaperStoring) { self.store = store; self.papers = papers }

    func load(childID: String) {
        if self.childID != childID {
            groups = []; memberships = []; snapshots = []
        }
        self.childID = childID
        do {
            let loadedGroups = try store.groups(childID: childID)
            let loadedMemberships = try store.memberships(childID: childID)
            let loadedSnapshots = try papers.all(childID: childID)
            groups = loadedGroups
            memberships = loadedMemberships
            snapshots = loadedSnapshots
            error = nil
        } catch { self.error = "无法保存或读取考试，请检查可用空间后重试" }
    }

    var ungrouped: [PaperSnapshot] {
        let assigned = Set(memberships.map(\.paper))
        return snapshots.filter { !assigned.contains($0.key) }.sorted { ($0.uploadTime ?? .distantPast) > ($1.uploadTime ?? .distantPast) }
    }

    func papers(in group: ExamGroup) -> [PaperSnapshot] {
        let keys = Set(memberships.filter { $0.examID == group.id }.map(\.paper))
        return snapshots.filter { keys.contains($0.key) }.sorted { ($0.uploadTime ?? .distantPast) > ($1.uploadTime ?? .distantPast) }
    }

    func total(in group: ExamGroup) -> ExamTotal {
        CalculateExamTotal()(snapshots, memberships: memberships.filter { $0.examID == group.id })
    }

    func included(_ key: PaperKey) -> Bool { memberships.first { $0.paper == key }?.countsInTotal ?? false }

    func create(name: String, selected: Set<PaperKey>) {
        guard let childID else { return }
        error = nil
        do {
            _ = try store.create(childID: childID, name: name, papers: Array(selected))
            load(childID: childID)
        } catch { self.error = "无法保存或读取考试，请检查可用空间后重试" }
    }

    func move(_ key: PaperKey, to groupID: String?) { change { try store.move([key], to: groupID) } }
    func move(_ keys: Set<PaperKey>, to groupID: String) { change { try store.move(Array(keys), to: groupID) } }
    func basis(_ key: PaperKey) -> ScoreBasis { memberships.first { $0.paper == key }?.scoreBasis ?? .raw }
    func setBasis(_ key: PaperKey, _ basis: ScoreBasis) { change { try store.setScoreBasis(key, basis: basis) } }
    func include(_ key: PaperKey, _ value: Bool) { change { try store.setIncluded(key, included: value) } }
    func rename(_ group: ExamGroup, name: String) { change { try store.rename(examID: group.id, childID: group.childID, name: name) } }
    func ranks(_ group: ExamGroup, classRank: Int?, gradeRank: Int?) {
        change { try store.setRanks(examID: group.id, childID: group.childID, classRank: classRank, gradeRank: gradeRank) }
    }
    func edit(_ group: ExamGroup, name: String, classRank: Int?, gradeRank: Int?) {
        change {
            try store.update(examID: group.id, childID: group.childID, name: name,
                             classRank: classRank, gradeRank: gradeRank)
        }
    }
    func saveDraft(original: ExamGroup, expected: [ExamMembership], updated: ExamGroup, members: [ExamMembership]) {
        change { try store.saveDraft(original: original, expected: expected, updated: updated, members: members) }
    }
    func reflection(_ group: ExamGroup, tag: String, note: String) {
        change { try store.setReflection(examID: group.id, childID: group.childID, reflection: tag, note: note) }
    }
    func delete(_ group: ExamGroup) { change { try store.delete(examID: group.id, childID: group.childID) } }

    private func change(_ action: () throws -> Void) {
        error = nil
        do { try action(); if let childID { load(childID: childID) } }
        catch { self.error = error.localizedDescription }
    }
}

struct ExamView: View {
    @State var model: ExamModel
    let childID: String
    let contentStore: any PaperContentStoring
    let images: PrivateImageStore
    let downloader: DownloadPaperContent?
    var refreshScore: (@MainActor (PaperSnapshot) async throws -> PaperSnapshot)? = nil
    @State private var showingCreate = false
    @State private var addingTo: ExamGroup?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("考试由你来整理，每张卷只归入你选择的场次。")
                    .font(.subheadline).foregroundStyle(XiaoXianTheme.muted)
                if let error = model.error { Text(error).foregroundStyle(.red) }
                VStack(alignment: .leading, spacing: 10) {
                    Text("我整理的考试").font(XiaoXianTheme.heading())
                    if model.groups.isEmpty {
                        Text("还没有考试场次。新建后可以勾选计入总分的试卷，并填写整场排名。")
                            .font(.subheadline).foregroundStyle(XiaoXianTheme.muted)
                            .modifier(SoftCard())
                    }
                    if !model.groups.isEmpty { CompactGroup {
                    ForEach(Array(model.groups.enumerated()), id: \.element.id) { index, group in
                        if index > 0 { CompactDivider() }
                        NavigationLink(value: group.id) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(group.name).font(XiaoXianTheme.heading(.headline))
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption.bold())
                                }
                                Text(totalLabel(model.total(in: group)))
                                    .font(.subheadline).foregroundStyle(XiaoXianTheme.muted)
                            }.padding(.horizontal, 16).padding(.vertical, 14)
                        }.buttonStyle(.plain)
                    }
                    } }
                }
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .navigationTitle("考试")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("新建考试", systemImage: "plus") { showingCreate = true } }
        .background(XiaoXianTheme.background)
        .foregroundStyle(XiaoXianTheme.ink)
        .tint(XiaoXianTheme.ink)
        .task(id: childID) { model.load(childID: childID) }
        .navigationDestination(for: String.self) { groupID in
            ExamDetailView(model: model, groupID: groupID, contentStore: contentStore, images: images,
                           downloader: downloader, refreshScore: refreshScore)
        }
        .sheet(isPresented: $showingCreate) { CreateExamView(model: model) }
        .sheet(item: $addingTo) { group in AddPapersView(model: model, group: group) }
    }
}

struct CreateExamView: View {
    @Environment(\.dismiss) private var dismiss
    @State var model: ExamModel
    @State private var name = ""
    @State private var selected: Set<PaperKey> = []
    var initialSelection: Set<PaperKey> = []
    @FocusState private var editingName: Bool
    @State private var availablePapers: [PaperSnapshot] = []
    @State private var paging = ListPaging()
    @State private var naming = false

    private var pagedPapers: [PaperSnapshot] { paging.page(availablePapers) }

    var body: some View {
        NavigationStack {
            ScrollView {
              VStack(alignment: .leading, spacing: 12) {
                if naming {
                    CompactGroup {
                        FormTextRow(title: "考试名称", placeholder: "例如：高一期中考试", text: $name)
                            .focused($editingName).submitLabel(.done).onSubmit { editingName = false }
                    }
                    Text("已选 \(selected.count) 张卷，创建后可以调整计分与排名。").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                }
                if let error = model.error { Text(error).foregroundStyle(.red) }
                Text("选择试卷 · \(selected.count) 张").font(XiaoXianTheme.heading(.headline)).accessibilityAddTraits(.isHeader)
                if availablePapers.isEmpty { ContentUnavailableView("还没有可选试卷", systemImage: "doc.text", description: Text("先在成绩页获取学校成绩，再整理考试。")) }
                CompactGroup {
                    ForEach(Array(pagedPapers.enumerated()), id: \.element.key) { index, paper in
                        if index > 0 { CompactDivider() }
                        Button {
                            if !selected.insert(paper.key).inserted { selected.remove(paper.key) }
                        } label: {
                            SelectablePaperRow(paper: paper, selected: selected.contains(paper.key))
                        }
                        .buttonStyle(.plain)

                        .accessibilityIdentifier("create-paper-\(index)")
                    .accessibilityValue(selected.contains(paper.key) ? "已选择" : "未选择")
                        .accessibilityHint("双击切换是否加入考试")
                    }
                    if paging.remaining(total: availablePapers.count) > 0 {
                        CompactDivider()
                        AutoLoadMoreRow(remaining: paging.remaining(total: availablePapers.count), unit: "张")
                            .padding(.horizontal, 16)
                    }
                }
              }.padding(20)
            }
            .onAppear { availablePapers = model.snapshots.sorted { ($0.uploadTime ?? .distantPast) > ($1.uploadTime ?? .distantPast) }; selected = initialSelection; naming = !initialSelection.isEmpty }
            .scrollDismissesKeyboard(.immediately)
            .autoPaging(enabled: paging.remaining(total: availablePapers.count) > 0) { paging.loadMore() }
            .background(XiaoXianTheme.background)
            .navigationTitle("新建考试").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .principal) {
                    Text(naming ? "命名考试" : "选择试卷").font(.headline).accessibilityIdentifier("create-selection-count")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(naming ? "创建" : "下一步") {
                        if naming { model.create(name: name, selected: selected); if model.error == nil { dismiss() } }
                        else { naming = true; editingName = true }
                    }.disabled(naming ? name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : selected.isEmpty)
                }
            }
        }
    }
}

struct ExamDetailView: View {
    @State var model: ExamModel
    let groupID: String
    let contentStore: any PaperContentStoring
    let images: PrivateImageStore
    let downloader: DownloadPaperContent?
    var refreshScore: (@MainActor (PaperSnapshot) async throws -> PaperSnapshot)? = nil
    var body: some View {
        if let group = model.groups.first(where: { $0.id == groupID }) {
            EditExamView(model: model, group: group, contentStore: contentStore, images: images, downloader: downloader, refreshScore: refreshScore)
        } else { ContentUnavailableView("考试已移除", systemImage: "books.vertical") }
    }
}

private struct AddPapersView: View {
    @Environment(\.dismiss) private var dismiss
    @State var model: ExamModel
    let group: ExamGroup
    @State private var selected: Set<PaperKey> = []
    @State private var availablePapers: [PaperSnapshot] = []
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error = model.error { Text(error).foregroundStyle(.red) }
                    if availablePapers.isEmpty {
                        ContentUnavailableView("没有待归类试卷", systemImage: "checkmark.circle")
                    } else {
                        CompactGroup {
                            ForEach(Array(availablePapers.enumerated()), id: \.element.key) { index, paper in
                                if index > 0 { CompactDivider() }
                                Button {
                                    if !selected.insert(paper.key).inserted { selected.remove(paper.key) }
                                } label: { SelectablePaperRow(paper: paper, selected: selected.contains(paper.key)) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("add-paper-\(index)")
                                .accessibilityValue(selected.contains(paper.key) ? "已选择" : "未选择")
                            }
                        }
                    }
                }.padding(16)
            }
            .background(XiaoXianTheme.background)
            .onAppear { availablePapers = model.ungrouped }
            .navigationTitle("加入试卷").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入 \(selected.count) 张") {
                        model.move(selected, to: group.id)
                        if model.error == nil { dismiss() }
                    }.disabled(selected.isEmpty)
                }
            }
        }
    }
}

private struct EditExamView: View {
    @Environment(\.dismiss) private var dismiss
    @State var model: ExamModel
    let group: ExamGroup
    @State private var name = ""
    @State private var classRank = ""
    @State private var gradeRank = ""
    @State private var expected: [ExamMembership] = []
    @State private var draft: [ExamMembership] = []
    var contentStore: (any PaperContentStoring)? = nil
    var images: PrivateImageStore? = nil
    var downloader: DownloadPaperContent? = nil
    var refreshScore: (@MainActor (PaperSnapshot) async throws -> PaperSnapshot)? = nil
    @State private var original: ExamGroup?
    @State private var initialized = false
    @State private var adding = false
    @State private var reflecting = false
    @State private var addPaging = ListPaging()
    @State private var draftPaging = ListPaging()
    @State private var leaving = false
    @State private var deleting = false
    @State private var saved = false
    private var dirty: Bool { name != (original ?? group).name || classRank != ((original ?? group).classRank.map(String.init) ?? "") || gradeRank != ((original ?? group).gradeRank.map(String.init) ?? "") || draft != expected }
    /// 可加入当前草稿的试卷（不在草稿中的全部试卷）。
    private var addCandidates: [PaperSnapshot] {
        model.snapshots.filter { paper in !draft.contains { $0.paper == paper.key } }
    }
    /// 已加入当前草稿的试卷，按快照顺序展示。
    private var draftPapers: [PaperSnapshot] {
        model.snapshots.filter { paper in draft.contains { $0.paper == paper.key } }
    }
    private var valid: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (classRank.isEmpty || (Int(classRank) ?? 0) > 0) && (gradeRank.isEmpty || (Int(gradeRank) ?? 0) > 0) }

    var body: some View {
        ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("总分预览").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                        Text(totalLabel(CalculateExamTotal()(model.snapshots, memberships: draft)))
                            .font(XiaoXianTheme.number(.title))
                            .accessibilityIdentifier("exam-total")
                        Text(dirty ? "有未保存的修改" : "仅合计下方勾选的试卷").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(XiaoXianTheme.accent, in: RoundedRectangle(cornerRadius: 16))
                    SectionHeading(title: "考试信息")
                    CompactGroup {
                        FormTextRow(title: "考试名称", placeholder: "例如：高一期中考试", text: $name)
                        CompactDivider()
                        HStack(spacing: 0) {
                            FormTextRow(title: "班级排名", placeholder: "可不填", text: $classRank, numeric: true)
                            Rectangle().fill(XiaoXianTheme.border).frame(width: 1, height: 44)
                            FormTextRow(title: "年级排名", placeholder: "可不填", text: $gradeRank, numeric: true)
                        }
                    }
                    Text("排名手动填写。修改试卷和计分方式不会改动已填排名。")
                        .font(.caption).foregroundStyle(XiaoXianTheme.muted).lineSpacing(3)
                    HStack {
                        SectionHeading(title: "试卷与计分")
                        Spacer()
                        Button("添加试卷", systemImage: "plus") { adding = true }.font(.caption).frame(minHeight: 44)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(draftPaging.page(draftPapers).enumerated()), id: \.element.key) { _, paper in
                            VStack(alignment: .leading, spacing: 0) {
                                if let contentStore, let images {
                                    NavigationLink {
                                        PaperDetailView(model: PaperDetailModel(paper: paper, store: contentStore, images: images, credentials: KeychainCredentialStore(), downloader: downloader, refreshScore: refreshScore), exams: model)
                                    } label: {
                                        ExamPaperSummary(paper: paper)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("exam-paper-\(paper.key.answerUID)")
                                    .accessibilityHint("打开这张试卷的详情")
                                } else {
                                    ExamPaperSummary(paper: paper)
                                }
                                if let index = draft.firstIndex(where: { $0.paper == paper.key }) {
                                    Rectangle().fill(XiaoXianTheme.border).frame(height: 1)
                                    HStack(spacing: 10) {
                                        Button {
                                            let old = draft[index]
                                            draft[index] = ExamMembership(paper: old.paper, examID: old.examID, countsInTotal: !old.countsInTotal, scoreBasis: old.scoreBasis)
                                        } label: {
                                            Label("计入总分", systemImage: draft[index].countsInTotal ? "checkmark.square.fill" : "square")
                                                .font(.caption.weight(.medium)).frame(minHeight: 44)
                                        }.buttonStyle(.plain)
                                            .accessibilityIdentifier("exam-include-\(paper.key.answerUID)")
                                            .accessibilityValue(draft[index].countsInTotal ? "已计入" : "未计入")
                                        Spacer(minLength: 4)
                                        Menu {
                                            Button("原始分") { draft[index].scoreBasis = .raw }
                                            Button("学校赋分") { draft[index].scoreBasis = .degree }
                                        } label: {
                                            HStack(spacing: 5) {
                                                Text(draft[index].scoreBasis == .raw ? "原始分" : draft[index].scoreBasis == .degree ? "学校赋分" : "待确认")
                                                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                                            }.font(.caption).padding(.horizontal, 10).frame(minHeight: 36).background(.white, in: RoundedRectangle(cornerRadius: 8))
                                        }
                                        .accessibilityIdentifier("exam-basis-\(paper.key.answerUID)")
                                        .accessibilityValue(draft[index].scoreBasis == .raw ? "原始分" : draft[index].scoreBasis == .degree ? "学校赋分" : "待确认")
                                        Menu {
                                            Button("移出本场考试", role: .destructive) { draft.removeAll { $0.paper == paper.key } }
                                        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                                    }.padding(.horizontal, 14).padding(.vertical, 2).background(XiaoXianTheme.field.opacity(0.55))
                                }
                            }
                            .background(.white, in: RoundedRectangle(cornerRadius: 14))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(XiaoXianTheme.border, lineWidth: 1))
                        }
                        if draftPaging.remaining(total: draftPapers.count) > 0 {
                            AutoLoadMoreRow(remaining: draftPaging.remaining(total: draftPapers.count), unit: "张")
                        }
                    }
                    if let error = model.error { InlineMessage(text: error) }
                    Text("所有修改仅在点击保存后生效。").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                }.padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .autoPaging(enabled: draftPaging.remaining(total: draftPapers.count) > 0) { draftPaging.loadMore() }
            .background(XiaoXianTheme.background).foregroundStyle(XiaoXianTheme.ink)
            .navigationTitle(name.isEmpty ? "考试详情" : name).navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .onAppear {
                // 首次进入初始化；从试卷详情返回且没有未保存修改时，跟随最新的考试归类刷新。
                if !initialized { initialized = true; reset() }
                else if !dirty { reset() }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button { if dirty { leaving = true } else { dismiss() } } label: { Label("返回", systemImage: "chevron.left") } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.disabled(!dirty || !valid) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) } }
                ToolbarItem(placement: .bottomBar) {
                    Menu("更多") {
                        Button("标签与笔记") { reflecting = true }
                        Button("删除考试", role: .destructive) { deleting = true }
                    }
                }
            }
            .sheet(isPresented: $adding) {
                NavigationStack {
                    List {
                        Text("仅添加到当前草稿，返回详情后点击保存生效。").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                        ForEach(addPaging.page(addCandidates), id: \.key) { paper in
                            Button {
                                draft.append(ExamMembership(paper: paper.key, examID: group.id, countsInTotal: false))
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(paper.title).font(.subheadline)
                                    Text(model.memberships.first { $0.paper == paper.key }.flatMap { item in model.groups.first { $0.id == item.examID }?.name }.map { "来自“\($0)”，保存后移动到本场" } ?? "未归类").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                                }.padding(.vertical, 5)
                            }.buttonStyle(.plain)
                        }
                        if addPaging.remaining(total: addCandidates.count) > 0 {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("正在加载更多…").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                            }
                            .onAppear { addPaging.loadMore() }
                        }
                    }.navigationTitle("添加试卷").navigationBarTitleDisplayMode(.inline)
                        .onAppear { addPaging.reset() }
                        .toolbar { Button("完成") { adding = false } }
                }
            }
            .sheet(isPresented: $reflecting, onDismiss: { if let current = model.groups.first(where: { $0.id == group.id }) { original = current } }) { ExamReflectionView(model: model, group: model.groups.first { $0.id == group.id } ?? group) }
            .confirmationDialog("有未保存的修改", isPresented: $leaving, titleVisibility: .visible) {
                Button("保存并返回") { save(); if saved { dismiss() } }.disabled(!valid)
                Button("放弃修改并返回", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) { }
            }
            .confirmationDialog("删除考试不会删除试卷成绩", isPresented: $deleting) {
                Button("删除考试", role: .destructive) { model.delete(group); if model.error == nil { dismiss() } }
            }
    }
    private func reset() {
        let current = model.groups.first { $0.id == group.id } ?? group
        original = current; name = current.name
        classRank = current.classRank.map(String.init) ?? ""; gradeRank = current.gradeRank.map(String.init) ?? ""
        expected = model.memberships.filter { $0.examID == group.id }; draft = expected
    }
    private func save() {
        saved = false
        var updated = original ?? group
        updated.name = name; updated.classRank = Int(classRank); updated.gradeRank = Int(gradeRank)
        model.saveDraft(original: original ?? group, expected: expected, updated: updated, members: draft)
        if model.error == nil { saved = true; reset() }
    }
}

private func totalLabel(_ total: ExamTotal) -> String {
    switch total {
    case .noSelection: "尚未选择计入的试卷"
    case .missing(let count): "待补齐 \(count) 张成绩"
    case .available(let score, let count): "\(score.description) 分 · \(count) 张试卷"
    }
}

private func scoreLabel(_ paper: PaperSnapshot) -> String {
    let raw = paper.rawScore.map { "原始分 \($0)" } ?? "成绩待补齐"
    return raw + (paper.degreeScore.map { " · 赋分 \($0)" } ?? "")
}

/// 考试详情里每张试卷的展示区：关键数据一眼可见，整块可点入试卷详情。
private struct ExamPaperSummary: View {
    let paper: PaperSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(SubjectNames.name(paper.subjectID)).font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                Text(paper.rawScore.map { "\($0) 分" } ?? "待补齐").font(.subheadline.weight(.semibold))
                if let degree = paper.degreeScore {
                    Text("赋分 \(degree)").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                }
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
            }
            Text(paper.title).font(.caption).foregroundStyle(XiaoXianTheme.muted).lineLimit(2).multilineTextAlignment(.leading)
            HStack(spacing: 14) {
                metric("班排", paper.classRank.map { "\($0)" })
                metric("校排", paper.gradeRank.map { "\($0)" })
                if let full = paper.fullMarks { metric("满分", full.description) }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
    private func metric(_ label: String, _ value: String?) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(XiaoXianTheme.muted)
            Text(value ?? "—").font(.caption.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(value ?? "未提供")")
    }
}

private struct SelectablePaperRow: View {
    let paper: PaperSnapshot
    let selected: Bool
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 21)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(SubjectNames.name(paper.subjectID)).font(.subheadline.weight(.semibold))
                Text(paper.title).font(.caption).foregroundStyle(XiaoXianTheme.muted).fixedSize(horizontal: false, vertical: true)
                Text(scoreLabel(paper)).font(.caption).foregroundStyle(XiaoXianTheme.muted)
            }
            Spacer(minLength: 4)

        }
        .foregroundStyle(XiaoXianTheme.ink)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ExamReflectionView: View {
    @Environment(\.dismiss) private var dismiss
    let model: ExamModel
    let group: ExamGroup
    @State private var tag = ""
    @State private var note = ""
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SectionHeading(title: "这次考试的感受")
                    Text("由你记录，不根据分数自动判断。").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                    HStack(spacing: 4) {
                        ForEach(["超出预期", "符合预期", "未达预期"], id: \.self) { value in
                            FilterChip(title: value, selected: tag == value) { tag = tag == value ? "" : value }
                        }
                    }
                    SectionHeading(title: "考试笔记")
                    TextEditor(text: $note).font(.subheadline).frame(minHeight: 180).padding(10).scrollContentBackground(.hidden)
                        .background(.white, in: RoundedRectangle(cornerRadius: 14))
                    if let error = model.error { InlineMessage(text: error) }
                }.padding(20)
            }.background(XiaoXianTheme.background).navigationTitle("标签与笔记").navigationBarTitleDisplayMode(.inline)
                .onAppear { tag = group.reflection; note = group.note }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") { model.reflection(group, tag: tag, note: note); if model.error == nil { dismiss() } } }
                }
        }.interactiveDismissDisabled()
    }
}
