import SwiftUI

struct PaperListView: View {
    @State var model: PaperPreviewModel
    let contentStore: any PaperContentStoring
    let images: PrivateImageStore
    var exams: ExamModel? = nil
    @State private var ungroupedOnly = false
    @State private var organizing = false
    @State private var selected: Set<PaperKey> = []
    @State private var creating = false
    @State private var search = ""
    @State private var subjectID: Int?
    private let subjects = [1: "语文", 2: "数学", 3: "英语", 4: "物理", 5: "化学", 6: "生物", 7: "政治", 8: "历史", 9: "地理"]

    private var filtered: [PaperSnapshot] {
        model.papers.filter { paper in (!ungroupedOnly || exams?.memberships.contains(where: { $0.paper == paper.key }) == false) && (subjectID == nil || paper.subjectID == subjectID) && (search.isEmpty || paper.title.localizedCaseInsensitiveContains(search)) }
            .sorted { ($0.uploadTime ?? .distantPast) > ($1.uploadTime ?? .distantPast) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("搜索标题", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.search)
                        .accessibilityIdentifier("papers-search")
                    Text("保留学校原标题，方便辨认。")
                        .accessibilityIdentifier("papers-introduction")
                        .font(.subheadline).foregroundStyle(XiaoXianTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Image(systemName: model.syncing ? "arrow.triangle.2.circlepath" : "checkmark.circle.fill")
                        Text(model.status).font(.subheadline).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("papers-sync-status")
                        Spacer()
                    }.padding(16).background(XiaoXianTheme.accent.opacity(0.65), in: RoundedRectangle(cornerRadius: 18))
                    HStack {
                        Menu {
                            Button("全部科目") { subjectID = nil }
                            ForEach(Set(model.papers.map(\.subjectID)).sorted(), id: \.self) { id in
                                Button(subjects[id] ?? "科目 \(id)") { subjectID = id }
                            }
                        } label: {
                            Label(subjectID.flatMap { subjects[$0] } ?? "全部科目", systemImage: "line.3.horizontal.decrease")
                                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        }
                        Spacer()
                        Text("\(filtered.count) 张试卷").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                    }
                    if exams != nil {
                        Toggle("只看未整理", isOn: $ungroupedOnly).font(.subheadline)
                    }
                    if !filtered.isEmpty {
                        CompactGroup {
                            ForEach(Array(filtered.enumerated()), id: \.element.key) { index, paper in
                                if index > 0 { CompactDivider() }
                                if organizing {
                                    Button {
                                        if !selected.insert(paper.key).inserted { selected.remove(paper.key) }
                                    } label: {
                                        HStack(spacing: 0) {
                                            Image(systemName: selected.contains(paper.key) ? "checkmark.circle.fill" : "circle").padding(.leading, 16)
                                            PaperRow(paper: paper)
                                        }
                                    }.buttonStyle(.plain).accessibilityValue(selected.contains(paper.key) ? "已选择" : "未选择")
                                } else {
                                    NavigationLink {
                                        PaperDetailView(model: PaperDetailModel(paper: paper, store: contentStore,
                                            images: images, credentials: KeychainCredentialStore(), downloader: model.downloader, refreshScore: model.refreshPaper), exams: exams)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 0) {
                                            PaperRow(paper: paper, needsVerification: model.missingPaperIDs.contains(paper.key.answerUID))
                                            if let exams {
                                                Text(exams.memberships.first { $0.paper == paper.key }.flatMap { item in exams.groups.first { $0.id == item.examID }?.name } ?? "未整理")
                                                    .font(.caption2).foregroundStyle(XiaoXianTheme.muted).padding(.horizontal, 16).padding(.bottom, 10)
                                            }
                                        }
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if filtered.isEmpty {
                        ContentUnavailableView(search.isEmpty && subjectID == nil ? "还没有成绩" : "没有找到试卷", systemImage: "doc.text.magnifyingglass")
                    }
                }.padding(.horizontal, 16).padding(.vertical, 12)
            }
            .refreshable { await model.refresh() }
            .background(XiaoXianTheme.background)
            .navigationTitle("成绩")
            .toolbar {
                if exams != nil { Button(organizing ? "取消" : "整理") { organizing.toggle(); selected = [] } }
                Button("更新", systemImage: "arrow.clockwise") { Task { await model.refresh() } }.disabled(model.syncing)
            }
            .safeAreaInset(edge: .bottom) {
                if organizing, let exams {
                    HStack {
                        Text("已选 \(selected.count) 张")
                        Spacer()
                        Menu("加入考试") {
                            Button("新建考试") { creating = true }
                            ForEach(exams.groups) { group in
                                Button(group.name) { exams.move(selected, to: group.id); if exams.error == nil { organizing = false; selected = [] } }
                            }
                        }.disabled(selected.isEmpty)
                    }.padding(16).background(.regularMaterial)
                    if let error = exams.error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
            }
            .sheet(isPresented: $creating) {
                if let exams { CreateExamView(model: exams, initialSelection: selected) }
            }
            .onChange(of: exams?.memberships) { _, _ in selected = []; organizing = false }
        }
    }
}
