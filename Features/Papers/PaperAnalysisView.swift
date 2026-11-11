import SwiftUI
import Charts

struct PaperAnalysisView: View {
    let model: PaperDetailModel
    @State private var grade = false
    @State private var allKnowledge = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.analysisBusy { ProgressView("正在核对学校分析…").font(.caption) }
            if let message = model.analysisMessage { Text(message).font(.caption).foregroundStyle(XiaoXianTheme.muted) }
            if let analysis = model.analysis {
                if let distribution = analysis.distribution {
                    let population = grade ? distribution.grade : distribution.classroom
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            SectionHeading(title: "成绩分布")
                            Spacer()
                            Picker("分布范围", selection: $grade) { Text("班级").tag(false); Text("年级").tag(true) }.pickerStyle(.segmented).frame(width: 140)
                        }
                        if let population, !population.bins.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Chart(Array(population.bins.enumerated()), id: \.offset) { _, bin in
                                    BarMark(x: .value("分数区间", bin.interval), y: .value("人数", max(0, bin.count)))
                                        .foregroundStyle(bin.interval == distribution.studentInterval ? XiaoXianTheme.ink : XiaoXianTheme.accent)
                                        .cornerRadius(4)
                                        .annotation(position: .top) { Text("\(bin.count)").font(.caption2).foregroundStyle(XiaoXianTheme.muted) }
                                }.frame(height: 155).chartYAxis(.hidden)
                                if let interval = distribution.studentInterval { Label("本人所在区间 \(interval)", systemImage: "circle.fill").font(.caption).foregroundStyle(XiaoXianTheme.ink) }
                                HStack { Text("最高 \(population.highest?.description ?? "—")"); Spacer(); Text("最低 \(population.lowest?.description ?? "—")") }.font(.caption).foregroundStyle(XiaoXianTheme.muted)
                                Text("分布统计人数 \(population.bins.reduce(0) { $0 + $1.count }) · 不从区间推算排名").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                            }.modifier(SoftCard())
                        } else { empty("学校暂未提供该范围的分布") }
                        checked(analysis.distributionCheckedAt)
                    }
                }
                if let levels = analysis.difficulty?.levels, !levels.isEmpty {
                    SectionHeading(title: "不同难度的得分")
                    CompactGroup {
                        ForEach(["easy", "middle", "hard"], id: \.self) { key in
                            if let level = levels[key] {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text(["easy":"基础题", "middle":"中等题", "hard":"较难题"][key] ?? key)
                                        Spacer()
                                        Text("失 \(level.lost?.description ?? "—") / \(level.full?.description ?? "—") 分").foregroundStyle(XiaoXianTheme.muted)
                                    }.font(.subheadline)
                                    if let rate = level.rate { ProgressView(value: min(1,max(0,rate))).tint(XiaoXianTheme.ink); Text("得分率 \(Int((rate * 100).rounded()))%").font(.caption).foregroundStyle(XiaoXianTheme.muted) }
                                }.padding(14)
                                if key != "hard" { CompactDivider() }
                            }
                        }
                    }
                    checked(analysis.difficultyCheckedAt)
                }
                if let items = analysis.knowledge?.knowledges, !items.isEmpty {
                    HStack { SectionHeading(title: "知识点对照"); Spacer(); Button(allKnowledge ? "收起" : "全部 \(items.count) 项") { allKnowledge.toggle() }.font(.caption) }
                    let sorted = items.sorted { ($0.student ?? 2) < ($1.student ?? 2) }
                    CompactGroup {
                        ForEach(Array((allKnowledge ? sorted : Array(sorted.prefix(3))).enumerated()), id: \.offset) { index, item in
                            if index > 0 { CompactDivider() }
                            VStack(alignment: .leading, spacing: 8) {
                                Text(item.name).font(.subheadline)
                                HStack { Text("个人 \(percent(item.student))"); Spacer(); Text("班级 \(percent(item.classroom))").foregroundStyle(XiaoXianTheme.muted) }.font(.caption)
                                if let value = item.student { ProgressView(value: min(1,max(0,value))).tint(XiaoXianTheme.ink) }
                            }.padding(14)
                        }
                    }
                    Text("知识点可能交叉覆盖，不累计为总失分。").font(.caption2).foregroundStyle(XiaoXianTheme.muted)
                    checked(analysis.knowledgeCheckedAt)
                }
                if analysis.distribution == nil && analysis.difficulty?.levels?.isEmpty != false && analysis.knowledge?.knowledges?.isEmpty != false { empty("学校暂未提供可展示的分析") }
            } else if !model.analysisBusy {
                empty("尚未保存学校分析，联网后可重新核对。")
            }
            Button { Task { await model.refreshAnalysis() } } label: { Label("核对学校分析", systemImage: "arrow.clockwise").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.bordered).disabled(model.analysisBusy)
        }
    }
    private func percent(_ value: Double?) -> String { value.map { "\(Int(($0 * 100).rounded()))%" } ?? "未提供" }
    private func empty(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(XiaoXianTheme.muted).modifier(SoftCard()) }
    @ViewBuilder private func checked(_ date: Date?) -> some View { if let date { Text("核对于 \(date.formatted(date: .abbreviated, time: .shortened))").font(.caption2).foregroundStyle(XiaoXianTheme.muted) } }
}
