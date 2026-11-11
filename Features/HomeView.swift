import SwiftUI

struct HomeView: View {
    @State var papers: PaperPreviewModel
    @State var exams: ExamModel
    let contentStore: any PaperContentStoring
    let images: PrivateImageStore
    var login: LoginModel? = nil
    @State private var reauthenticating = false

    private var recent: [PaperSnapshot] {
        papers.papers.sorted { ($0.uploadTime ?? .distantPast) > ($1.uploadTime ?? .distantPast) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("小闲").font(XiaoXianTheme.heading(.title))
                        Spacer()
                        if let child = papers.selectedChild, papers.children.count == 1 {
                            Text(child.name + "的成绩")
                                .font(.subheadline).foregroundStyle(XiaoXianTheme.muted)
                        }
                    }
                    if papers.children.count > 1 {
                        Menu {
                            ForEach(papers.children, id: \.id) { child in
                                Button(child.name) { Task { await papers.choose(child) } }
                            }
                        } label: {
                            Label(papers.selectedChild?.name ?? "选择孩子", systemImage: "chevron.down")
                                .font(.subheadline.bold())
                        }
                    }
                    if papers.authenticationExpired, login != nil {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("学校登录已过期，本机成绩仍可查看。").font(.subheadline)
                            Button("重新登录，继续更新") { reauthenticating = true }.frame(minHeight: 44)
                        }.modifier(SoftCard())
                    }
                    CompactSummary {
                      VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 5) {
                            Text("\(papers.papers.count)").font(XiaoXianTheme.number(.title))
                            Text("张本机试卷").font(.subheadline.weight(.semibold))
                        }
                        HStack(spacing: 8) {
                            if papers.syncing { ProgressView().controlSize(.small).tint(XiaoXianTheme.ink).accessibilityHidden(true) }
                            Text(papers.status).font(.caption).fixedSize(horizontal: false, vertical: true)
                        }
                      }
                    } action: {
                      CompactActionButton(title: papers.syncing ? "更新中" : "更新",
                          symbol: "arrow.clockwise", busy: papers.syncing) {
                              Task { await papers.refresh() }
                          }.disabled(papers.selectedChild == nil)
                    }


                    if let notice = papers.updateNotice {
                        HStack(alignment: .center) {
                            Label("成绩更新：新增 \(notice.inserted) 张 · 修订 \(notice.revised) 张", systemImage: "bell.badge")
                                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            CompactActionButton(title: "知道了", symbol: "checkmark") { papers.acknowledgeUpdates() }
                        }.modifier(SoftCard())
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("最近成绩").font(XiaoXianTheme.heading())
                            Spacer()
                            Text("学校原标题").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                        }
                        if recent.isEmpty {
                            ContentUnavailableView("还没有本机成绩", systemImage: "doc.text.magnifyingglass",
                                                   description: Text("联网后会自动检查；已保存的成绩可离线查看。"))
                        } else {
                            CompactGroup {
                                ForEach(Array(recent.prefix(3).enumerated()), id: \.element.key) { index, paper in
                                    if index > 0 { CompactDivider() }
                                    NavigationLink {
                                        PaperDetailView(model: PaperDetailModel(paper: paper, store: contentStore,
                                            images: images, credentials: KeychainCredentialStore(), downloader: papers.downloader, refreshScore: papers.refreshPaper), exams: exams)
                                    } label: { PaperRow(paper: paper, needsVerification: papers.missingPaperIDs.contains(paper.key.answerUID)) }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier("home-paper-\(index)")
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("我整理的考试").font(XiaoXianTheme.heading())
                        if exams.groups.isEmpty {
                            Text("把不同科目的卷子手动放到同一场考试，选择计入总分的卷。")
                                .font(.subheadline).foregroundStyle(XiaoXianTheme.muted)
                        } else {
                            CompactGroup {
                                ForEach(Array(exams.groups.prefix(2).enumerated()), id: \.element.id) { index, group in
                                    if index > 0 { CompactDivider() }
                                    NavigationLink {
                                        ExamDetailView(model: exams, groupID: group.id, contentStore: contentStore,
                                                       images: images, downloader: papers.downloader, refreshScore: papers.refreshPaper)
                                    } label: {
                                        HStack {
                                            Text(group.name).font(.headline)
                                            Spacer()
                                            Text("\(exams.papers(in: group).count) 张卷")
                                                .foregroundStyle(XiaoXianTheme.muted)
                                            Image(systemName: "chevron.right").font(.caption)
                                        }.padding(.horizontal, 16).padding(.vertical, 14)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 16).padding(.vertical, 12)
            }
            .background(XiaoXianTheme.background)
            .foregroundStyle(XiaoXianTheme.ink)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $reauthenticating) { if let login { LoginView(model: login, reauthenticating: true) } }
            .onAppear { if let childID = papers.selectedChild?.id { exams.load(childID: childID) } }
            .task(id: papers.selectedChild?.id) {
                if let childID = papers.selectedChild?.id { exams.load(childID: childID) }
            }
        }
    }
}

struct PaperRow: View {
    let paper: PaperSnapshot
    var needsVerification = false
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(SubjectNames.name(paper.subjectID)).font(.subheadline.weight(.semibold))
                Text(paper.title).font(.caption).foregroundStyle(XiaoXianTheme.muted).fixedSize(horizontal: false, vertical: true)
                Text("班级 \(paper.classRank.map { "\($0) 名" } ?? "—") · 年级 \(paper.gradeRank.map { "\($0) 名" } ?? "—")").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                if needsVerification { Text("学校列表暂未找到 · 本机记录保留").font(.caption2).foregroundStyle(XiaoXianTheme.muted) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                Text(paper.rawScore?.description ?? "待补齐").font(XiaoXianTheme.number(.title2))
                Text("原始分").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                if let degree = paper.degreeScore { Text("赋分 \(degree)").font(.caption2).foregroundStyle(XiaoXianTheme.muted) }
            }
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(XiaoXianTheme.muted.opacity(0.6))
        }.padding(.horizontal, 14).padding(.vertical, 13).frame(minHeight: 78)
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
