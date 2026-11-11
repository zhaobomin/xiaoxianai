import SwiftUI

struct SettingsView: View {
    @State var login: LoginModel
    @State var papers: PaperPreviewModel
    let storage: StorageModel
    let exams: ExamModel
    let content: SQLitePaperContentRepository
    var restore: (() async -> Void)? = nil
    @State private var confirmLogout = false
    @State private var confirmRestore = false
    @State private var reauthenticating = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Button { reauthenticating = true } label: {
                        HStack(spacing: 14) {
                            Text(String((papers.selectedChild?.name ?? "闲").suffix(1))).font(XiaoXianTheme.heading(.title2))
                                .frame(width: 54, height: 54).background(XiaoXianTheme.accent, in: RoundedRectangle(cornerRadius: 17))
                            VStack(alignment: .leading, spacing: 6) {
                                Text(papers.selectedChild.map { "\($0.name)的家长" } ?? "小闲家长").font(XiaoXianTheme.heading(.title3))
                                Label(papers.authenticationExpired ? "登录已过期 · 点击重新连接" : "学校账号已连接", systemImage: papers.authenticationExpired ? "exclamationmark.circle" : "checkmark.shield")
                                    .font(.caption).foregroundStyle(XiaoXianTheme.muted)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(XiaoXianTheme.muted)
                        }.padding(.vertical, 14).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    CompactGroup {
                        NavigationLink { StudentManagementView(papers: papers) } label: {
                            settingsItem("学生管理", symbol: "person.2", value: "已绑定 \(papers.children.count) 位")
                        }.buttonStyle(.plain)
                    }
                    sectionTitle("数据与更新")
                    CompactGroup {
                        Button { Task { await papers.refresh(full: true) } } label: {
                            settingsItem("核对学校成绩", symbol: "arrow.clockwise", value: papers.syncing ? "核对中…" : "完整核对", busy: papers.syncing)
                        }.buttonStyle(.plain).disabled(papers.syncing)
                        if let childID = papers.selectedChild?.id {
                            CompactDivider()
                            NavigationLink { StorageView(model: storage, childID: childID) } label: {
                                settingsItem("本机存储", symbol: "internaldrive", value: "原卷与后台补齐")
                            }.buttonStyle(.plain)
                        }
                    }
                    sectionTitle("数据导出")
                    CompactGroup {
                        if let child = papers.selectedChild {
                            NavigationLink {
                                ExportView(papers: papers, exams: exams, content: content, child: child)
                            } label: {
                                settingsItem("导出成绩数据", symbol: "square.and.arrow.up", value: "给 AI 分析")
                            }.buttonStyle(.plain)
                        } else {
                            settingsItem("导出成绩数据", symbol: "square.and.arrow.up", value: "先选择孩子")
                        }
                    }
                    Text("导出当前孩子在本机的成绩、考试、错题与分析数据；图片不随包导出，由电脑端 CLI 按需获取。")
                        .font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    sectionTitle("设置与帮助")
                    CompactGroup {
                        NavigationLink {
                            InformationPage(title: "数据与隐私", symbol: "lock.shield", paragraphs: ["成绩、考试整理和下载的原卷保存在这台设备，App 直接连接学校 API 获取数据。", "登录凭据安全保存在系统钥匙串，不保存学校账号密码。", "更新同一张试卷时替换学校数据，保留考试归属、计分选择和手填排名。", "退出账号保留本机数据；换机与卸载后的恢复暂不支持。"])
                        } label: { settingsItem("数据与隐私", symbol: "lock.shield") }.buttonStyle(.plain).accessibilityIdentifier("settings-data-source")
                        if login.session?.accountScope != nil {
                            CompactDivider()
                            Button { confirmRestore = true } label: { settingsItem("恢复旧版数据", symbol: "clock.arrow.circlepath") }.buttonStyle(.plain)
                        }
                        CompactDivider()
                        NavigationLink {
                            InformationPage(title: "关于小闲", symbol: "leaf", paragraphs: ["把成绩整理清楚，陪孩子从容成长。", "学校提供成绩、排名、原卷与单科分析。你可以手动整理考试，选择计入总分的试卷，并填写整场排名。", "版本 " + version])
                        } label: { settingsItem("关于小闲", symbol: "info.circle", value: version) }.buttonStyle(.plain)
                    }
                    if let message = login.message { Text(message).font(.caption).foregroundStyle(XiaoXianTheme.muted) }
                    CompactGroup {
                        Button(role: .destructive) { confirmLogout = true } label: {
                            Text("退出学校账号").font(.subheadline)
                                .frame(maxWidth: .infinity, minHeight: 50).contentShape(Rectangle())
                        }
                    }.padding(.top, 12)
                    Text("数据在本机，陪伴在日常。")
                        .font(.caption2).foregroundStyle(XiaoXianTheme.muted).frame(maxWidth: .infinity).padding(.top, 6)
                }.padding(20)
            }
            .navigationTitle("我的").navigationBarTitleDisplayMode(.inline)
            .foregroundStyle(XiaoXianTheme.ink)
            .sheet(isPresented: $reauthenticating) { LoginView(model: login, reauthenticating: true) }

            .background(XiaoXianTheme.background)
            .confirmationDialog("请确认旧版成绩和考试整理属于你。恢复会核对学校孩子关联，将保留两边数据，归类冲突保留当前选择。", isPresented: $confirmRestore) {
                Button("确认属于我并恢复") { Task { if let restore { await restore() } else { _ = await login.restoreLegacyData() } } }
            }
            .confirmationDialog("退出后将停止获取学校新数据。本机成绩、原卷和考试整理保留，重新登录对应账号后可继续使用。", isPresented: $confirmLogout) {
                Button("退出学校账号", role: .destructive) { login.logout() }
            }
        }
    }
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    private func settingsItem(_ title: String, symbol: String, value: String = "", busy: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 17)).frame(width: 30, height: 30)
                .background(XiaoXianTheme.field, in: RoundedRectangle(cornerRadius: 8))
            Text(title).font(.subheadline)
            Spacer(minLength: 8)
            if busy { ProgressView().controlSize(.small) }
            Text(value).font(.caption).foregroundStyle(XiaoXianTheme.muted)
            if !busy { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(XiaoXianTheme.muted.opacity(0.65)) }
        }.padding(.horizontal, 14).padding(.vertical, 11).frame(minHeight: 52).contentShape(Rectangle())
    }
    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(XiaoXianTheme.muted)
            .padding(.leading, 3).padding(.top, 4).accessibilityAddTraits(.isHeader)
    }
}

struct InformationPage: View {
    let title: String
    let symbol: String
    let paragraphs: [String]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: symbol).font(.system(size: 30)).frame(width: 64, height: 64).background(XiaoXianTheme.accent, in: RoundedRectangle(cornerRadius: 18))
                Text(title).font(XiaoXianTheme.heading())
                ForEach(paragraphs, id: \.self) { Text($0).font(.subheadline).foregroundStyle(XiaoXianTheme.muted).lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading) }
            }.padding(20)
        }.background(XiaoXianTheme.background).foregroundStyle(XiaoXianTheme.ink).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}
