import SwiftUI

/// 导出当前孩子的全部本机数据：文本 + Excel + 图片引用 + 取图 CLI，打包后走系统分享（AirDrop/文件）。
struct ExportView: View {
    let papers: PaperPreviewModel
    let exams: ExamModel
    let content: SQLitePaperContentRepository
    let child: SchoolChild

    @State private var includeAnalysis = true
    @State private var includeWrongbook = true
    @State private var generating = false
    @State private var result: ExportResult?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard
                includedSection
                optionsSection
                generateButton
                if let result { resultCard(result) }
                if let error { InlineMessage(text: error) }
                privacyNote
            }
            .padding(20)
        }
        .background(XiaoXianTheme.background)
        .foregroundStyle(XiaoXianTheme.ink)
        .navigationTitle("导出数据")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - 头部

    private var headerCard: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13).fill(XiaoXianTheme.accent)
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(XiaoXianTheme.ink)
            }
            .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 5) {
                Text("\(child.name)的数据").font(XiaoXianTheme.heading(.title3))
                Text("把成绩、考试、错题和分析整理成一个 zip，交给电脑上的 AI 或 Excel 查看。只导出当前孩子；切换孩子后重新进来可导出另一个。")
                    .font(.caption).foregroundStyle(XiaoXianTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(XiaoXianTheme.border, lineWidth: 1))
    }

    // MARK: - 包含内容

    private var includedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "包含内容")
            CompactGroup {
                includedRow("chart.bar.doc.horizontal", "成绩与逐题", "分数、班排/校排、得分与满分、知识点")
                CompactDivider()
                includedRow("books.vertical", "考试整理", "场次、计入总分、计分口径、手填排名、标签笔记")
                CompactDivider()
                includedRow("checklist", "错题与回看状态", "失分题、回看状态、笔记")
                CompactDivider()
                includedRow("tablecells", "Excel 成绩表", "总览、成绩明细、考试汇总、错题、知识点、趋势等 10 页")
                CompactDivider()
                includedRow("photo.badge.arrow.down", "图片引用", "图片不随包导出，在电脑上用包内 CLI 按需取图")
                CompactDivider()
                includedRow("sparkles", "给 AI 的说明", "manifest、Markdown 摘要、JSONL、CSV")
            }
        }
    }

    private func includedRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(XiaoXianTheme.ink)
                .frame(width: 30, height: 30)
                .background(XiaoXianTheme.accent.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    // MARK: - 选项

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "选项")
            CompactGroup {
                Toggle("包含学校分析", isOn: $includeAnalysis)
                    .font(.subheadline)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                CompactDivider()
                Toggle("包含错题回看状态与笔记", isOn: $includeWrongbook)
                    .font(.subheadline)
                    .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
    }

    // MARK: - 生成

    private var generateButton: some View {
        Button {
            generate()
        } label: {
            HStack(spacing: 8) {
                if generating {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: result == nil ? "shippingbox" : "arrow.triangle.2.circlepath")
                }
                Text(generating ? "正在生成…" : (result == nil ? "生成导出包" : "重新生成"))
            }
        }
        .buttonStyle(XiaoXianPrimaryStyle())
        .disabled(generating || papers.papers.isEmpty)
    }

    // MARK: - 结果

    private func resultCard(_ result: ExportResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11).fill(XiaoXianTheme.ink)
                    Image(systemName: "doc.zipper")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(result.fileName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(result.size), countStyle: .file) + " · 已生成")
                        .font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                statBadge("\(result.summary.papers)", "张试卷")
                statBadge("\(result.summary.questions)", "道题")
                statBadge("\(result.summary.wrongEntries)", "条错题")
                statBadge("\(result.summary.mediaRefs)", "图片引用")
            }

            ShareLink(item: result.zipURL, preview: SharePreview(result.fileName)) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.up")
                    Text("分享 / 存储到文件")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(XiaoXianTheme.ink, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Text("用 AirDrop 或「存储到文件」放到电脑；解压后用 Excel 看成绩表，把 Markdown/CSV 交给 AI 分析。")
                .font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(XiaoXianTheme.border, lineWidth: 1))
    }

    private func statBadge(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(XiaoXianTheme.number(.subheadline)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(XiaoXianTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(XiaoXianTheme.field, in: RoundedRectangle(cornerRadius: 10))
    }

    private var privacyNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.caption).foregroundStyle(XiaoXianTheme.muted)
            Text("数据只在本机生成 zip，不经过任何服务器。分享到不信任的 App 或云端 AI 前请先确认隐私；图片可能含孩子手写姓名，默认不导出。")
                .font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
    }

    // MARK: - 生成逻辑

    private func generate() {
        guard !generating else { return }
        generating = true
        error = nil
        let child = child
        let allPapers = papers.papers
        let includeAnalysis = includeAnalysis
        let includeWrongbook = includeWrongbook
        let store = content
        Task { @MainActor in
            defer { generating = false }
            do {
                var contents: [PaperKey: PaperContent] = [:]
                for paper in allPapers {
                    if let value = try? store.content(for: paper.key) { contents[paper.key] = value }
                }
                var states: [String: WrongbookState] = [:]
                if includeWrongbook {
                    for (key, value) in contents {
                        for question in value.questions ?? [] {
                            if let state = try? store.wrongbookState(paper: key, number: question.number) {
                                states[wrongbookKey(key: key, number: question.number)] = state
                            }
                        }
                    }
                }
                var analyses: [PaperKey: PaperAnalysis] = [:]
                if includeAnalysis {
                    for paper in allPapers {
                        if let value = try? store.analysis(for: paper.key) { analyses[paper.key] = value }
                    }
                }
                let syncState = try? papers.paperStore.syncState(childID: child.id)
                var options = ExportOptions()
                options.includeAnalysis = includeAnalysis
                options.includeWrongbook = includeWrongbook
                let input = ExportInput(child: child, papers: allPapers, contents: contents,
                                        exams: exams.groups, memberships: exams.memberships,
                                        analyses: analyses, wrongbook: states, syncState: syncState,
                                        appVersion: Self.appVersion, exportedAt: Date(),
                                        timeZone: .current, options: options)
                if let old = result { try? FileManager.default.removeItem(at: old.zipURL) }
                result = try ExportBuilder.build(input)
            } catch {
                self.error = error.localizedDescription
                result = nil
            }
        }
    }

    private static var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(short) (\(build))"
    }
}
