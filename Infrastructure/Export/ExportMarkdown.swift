import Foundation

/// Markdown 输出：README-AI.md、索引、总览、按考试/按科目的分页，方便直接喂给大模型。
enum ExportMarkdown {
    static func write(_ data: ExportData, to bundleURL: URL) throws {
        let fileManager = FileManager.default
        try write(readmeAI(data), to: bundleURL.appendingPathComponent("README-AI.md"))
        try write(index(data), to: bundleURL.appendingPathComponent("00-index.md"))
        try write(summary(data), to: bundleURL.appendingPathComponent("01-summary.md"))

        var usedNames: Set<String> = []
        for exam in sortedExams(data) {
            var name = ExportBuilder.safeName(exam.name)
            if usedNames.contains(name) { name += "-" + String(exam.id.prefix(6)) }
            usedNames.insert(name)
            try write(examPage(data, exam: exam), to: bundleURL.appendingPathComponent("02-exams/\(name).md"))
        }

        let subjects = Set(data.papers.map(\.subjectID)).sorted()
        for subjectID in subjects {
            let name = ExportBuilder.safeName(ExportBuilder.subjectName(subjectID))
            try write(subjectPage(data, subjectID: subjectID), to: bundleURL.appendingPathComponent("03-subjects/\(name).md"))
        }
        _ = fileManager // 保持风格一致
    }

    private static func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    // MARK: - README-AI.md

    static func readmeAI(_ data: ExportData) -> String {
        let input = data.input
        let counts = data.summary
        return """
        # 小闲成绩导出包（给 AI 的说明）

        - 孩子：\(input.child.name)
        - 导出时间：\(ExportBuilder.isoString(input.exportedAt, timeZone: input.timeZone))
        - 数据时间范围：\(ExportWorkbook.dateRange(data))
        - 导出范围：该孩子全部成绩、考试整理、错题、逐题内容与学校分析
        - 规模：\(counts.papers) 张试卷、\(counts.questions) 道题、\(counts.wrongEntries) 条错题、\(counts.exams) 场考试

        ## 文件怎么用

        - `01-summary.md`：先读这个，快速了解成绩与错题概况。
        - `02-exams/*.md`：每场考试一页（科目、分数、班排/校排、计入规则、标签笔记）。
        - `03-subjects/*.md`：每科时间线（历次分数、位次、失分知识点）。
        - `data/tables/*.csv`：给 pandas/Excel/代码解释器分析。
        - `data/*.jsonl`：完整原始记录（papers/questions/exams/exam_papers/wrongbook/analyses）。
        - `data/warnings.jsonl`：**导出期自检提示**（题号异常、重复版本、学校已删除的卷）。分析前先看一眼。
        - `xlsx/*.xlsx`：人类阅读版表格（总览、成绩明细、考试汇总、错题、知识点、趋势、学校分析、说明）。
        - `media/refs.jsonl`：图片引用；本包不含图片，需要时用 `tools/xiaoxian-media/` 在电脑上取图。
        - `manifest.json`：版本、范围、计数，便于程序校验。

        ## 字段与口径

        - 原始分 `rawScore`、赋分 `degreeScore` 均为学校发布；部分科目只有其中一种。
        - 班级排名 `classRank`、年级排名 `gradeRank`；学校未提供人数，不能换算百分位或"超过多少人"。
        - 手动总分 = 家长勾选「计入总分」的试卷按口径相加，**不是学校官方总分**；缺失成绩时不显示不完整合计。
        - 失分 `lost` = 满分 - 得分为正的部分；`待核对` 表示满分或得分缺失。
        - 错题来自「失分题 + 已保存的回看状态」，不是学校官方错题本。
        - 趋势只能纵向看同一科目的变化；不同试卷难度与分制不同，不要横向比较绝对分。
        - 本机只保留最新快照；学校改分会在下次同步后覆盖，没有历史版本链。
        - `papers.jsonl` 的 `availableFromSchool=false` 表示学校列表里已没有这张卷，其图片取不到（`refs.jsonl` 里对应引用带 `"unavailable": true`），统计时不要算作「取图失败」。
        - `versionGroup` 相同表示同一次考试的多个发布版本（如被重新上传的旧版）。**分析时按 `versionGroup` 去重**，`supersededBy` 指出当前应采用的版本。
        - `number` 是题号原值；数组型题号（如 `["5.4.1","5.4.2"]`）同时给出 `rawNumber` 与拆解后的 `numberParts`，统计请用 `numberParts`。

        ## 建议提问方式

        - 最近几次考试各科趋势与位次变化，哪科在退步？
        - 本次考试失分集中在哪些知识点/题型？
        - 错题本里的高频知识点 Top 10，按优先复习顺序排列。
        - 同一场考试中哪科是短板？给出可执行的改进建议。
        - 结合错题笔记与回看状态，给出下周复习计划。

        ## 图片（可选）

        本包不包含图片。需要原卷/题目图片时，在电脑上执行：

        ```bash
        ./tools/xiaoxian-media/xiaoxian-media login --username 手机号
        ./tools/xiaoxian-media/xiaoxian-media list --bundle . --json
        ./tools/xiaoxian-media/xiaoxian-media fetch --bundle . --paper <paperKey> --pages all --json
        ```

        图片可能包含孩子手写姓名，请只在本机分析，不要上传到云端或转发。

        ## 隐私

        数据含未成年人个人信息。分享给云端 AI 或他人前，请先确认必要性并脱敏。
        """
    }

    // MARK: - 00-index.md

    static func index(_ data: ExportData) -> String {
        let input = data.input
        var lines: [String] = []
        lines.append("# 导出包索引")
        lines.append("")
        lines.append("- 孩子：\(input.child.name)")
        lines.append("- 导出时间：\(ExportBuilder.isoString(input.exportedAt, timeZone: input.timeZone))")
        lines.append("- 范围：\(ExportWorkbook.dateRange(data)) · \(data.papers.count) 张试卷 · \(data.input.exams.count) 场考试")
        lines.append("")
        lines.append("## 包含文件")
        lines.append("")
        lines.append("| 路径 | 内容 |")
        lines.append("| --- | --- |")
        lines.append("| `manifest.json` | 版本、范围、计数 |")
        lines.append("| `README-AI.md` | 给 AI 的说明与口径 |")
        lines.append("| `01-summary.md` | 总览：最新成绩、错题概况 |")
        lines.append("| `02-exams/` | 每场考试一页 |")
        lines.append("| `03-subjects/` | 每科时间线 |")
        lines.append("| `data/*.jsonl` | 完整原始记录 |")
        lines.append("| `data/tables/*.csv` | 表格数据 |")
        lines.append("| `xlsx/` | 人类阅读版 Excel |")
        lines.append("| `media/refs.jsonl` | 图片引用（图片按需取） |")
        lines.append("| `tools/xiaoxian-media/` | 取图 CLI |")
        lines.append("| `checksums.sha256` | 完整性校验 |")
        lines.append("")
        lines.append("## 计数")
        lines.append("")
        lines.append("| 项目 | 数量 |")
        lines.append("| --- | --- |")
        lines.append("| 试卷 | \(data.papers.count) |")
        lines.append("| 题目 | \(data.questionRecords.count) |")
        lines.append("| 错题条目 | \(data.wrongbookRecords.count) |")
        lines.append("| 考试 | \(input.exams.count) |")
        lines.append("| 图片引用 | \(data.mediaRefs.count) |")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - 01-summary.md

    static func summary(_ data: ExportData) -> String {
        let input = data.input
        var lines: [String] = []
        lines.append("# 成绩总览")
        lines.append("")
        lines.append("- 孩子：\(input.child.name)")
        lines.append("- 时间范围：\(ExportWorkbook.dateRange(data))")
        lines.append("- 试卷：\(data.papers.count) 张 · 考试：\(input.exams.count) 场 · 错题：\(data.wrongbookRecords.count) 条")
        lines.append("")
        if let exam = ExportWorkbook.latestExam(data) {
            lines.append("## 最近一场考试：\(exam.name)")
            lines.append("")
            lines.append("| 科目 | 试卷 | 原始分 | 赋分 | 满分 | 班级排名 | 年级排名 | 计入总分 | 计分口径 |")
            lines.append("| --- | --- | --- | --- | --- | --- | --- | --- | --- |")
            for item in data.examPaperRecords.filter({ $0.examId == exam.id }).sorted(by: { $0.subject < $1.subject }) {
                let record = data.paperRecords.first { $0.paperKey == item.paperKey }
                lines.append("| \(item.subject) | \(escape(item.paperTitle)) | \(display(record?.rawScore)) | \(display(record?.degreeScore)) | \(display(record?.fullMarks)) | \(rank(record?.classRank)) | \(rank(record?.gradeRank)) | \(item.included ? "是" : "否") | \(ExportWorkbook.basisName(item.scoreBasis)) |")
            }
            if let total = data.examRecords.first(where: { $0.examId == exam.id }) {
                lines.append("")
                lines.append("- 手动总分：\(total.totalScore.map { "\($0) 分" } ?? "尚未设置计入总分")（\(total.includedCount) 张计入）")
                lines.append("- 手填排名：班级 \(total.classRank.map(String.init) ?? "—") · 年级 \(total.gradeRank.map(String.init) ?? "—")")
                if !total.reflection.isEmpty { lines.append("- 标签：\(total.reflection)") }
                if !total.note.isEmpty { lines.append("- 笔记：\(total.note)") }
            }
            lines.append("")
        }
        lines.append("## 各科最近一次成绩")
        lines.append("")
        lines.append("| 科目 | 日期 | 原始分 | 赋分 | 班级排名 | 年级排名 | 试卷 |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- |")
        let latestBySubject = Dictionary(grouping: data.paperRecords, by: \.subjectId)
            .values.compactMap { $0.sorted { $0.uploadTime > $1.uploadTime }.first }
            .sorted { $0.subjectId < $1.subjectId }
        for record in latestBySubject {
            lines.append("| \(record.subject) | \(String(record.uploadTime.prefix(10))) | \(display(record.rawScore)) | \(display(record.degreeScore)) | \(rank(record.classRank)) | \(rank(record.gradeRank)) | \(escape(record.title)) |")
        }
        lines.append("")
        lines.append("## 错题最多的知识点")
        lines.append("")
        lines.append("| 知识点 | 题数 | 累计失分 | 涉及试卷 |")
        lines.append("| --- | --- | --- | --- |")
        for row in data.knowledgeRows.prefix(10) {
            lines.append("| \(escape(row.knowledge)) | \(row.questionCount) | \(row.totalLost) | \(row.paperCount) |")
        }
        lines.append("")
        lines.append("## 考试列表")
        lines.append("")
        lines.append("| 考试 | 试卷数 | 手动总分 | 班级排名 | 年级排名 |")
        lines.append("| --- | --- | --- | --- | --- |")
        for record in data.examRecords {
            lines.append("| \(escape(record.name)) | \(record.paperCount) | \(record.totalScore.map { "\($0)" } ?? "—") | \(record.classRank.map(String.init) ?? "—") | \(record.gradeRank.map(String.init) ?? "—") |")
        }
        lines.append("")
        lines.append("> 排名分母学校未提供；手动总分由家长勾选汇总，不是学校官方总分。")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - 02-exams

    static func examPage(_ data: ExportData, exam: ExamGroup) -> String {
        var lines: [String] = []
        lines.append("# \(exam.name)")
        lines.append("")
        lines.append("- 试卷数：\(data.examPaperRecords.filter { $0.examId == exam.id }.count)")
        if let record = data.examRecords.first(where: { $0.examId == exam.id }) {
            lines.append("- 手动总分：\(record.totalScore.map { "\($0) 分" } ?? "尚未设置计入总分")（\(record.includedCount) 张计入）")
            lines.append("- 手填排名：班级 \(record.classRank.map(String.init) ?? "—") · 年级 \(record.gradeRank.map(String.init) ?? "—")")
            if !record.reflection.isEmpty { lines.append("- 标签：\(record.reflection)") }
            if !record.note.isEmpty { lines.append("- 笔记：\(record.note)") }
        }
        lines.append("")
        lines.append("| 科目 | 试卷 | 原始分 | 赋分 | 满分 | 班级排名 | 年级排名 | 计入总分 | 计分口径 |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- | --- | --- |")
        for item in data.examPaperRecords.filter({ $0.examId == exam.id }).sorted(by: { $0.subject < $1.subject }) {
            let record = data.paperRecords.first { $0.paperKey == item.paperKey }
            lines.append("| \(item.subject) | \(escape(item.paperTitle)) | \(display(record?.rawScore)) | \(display(record?.degreeScore)) | \(display(record?.fullMarks)) | \(rank(record?.classRank)) | \(rank(record?.gradeRank)) | \(item.included ? "是" : "否") | \(ExportWorkbook.basisName(item.scoreBasis)) |")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - 03-subjects

    static func subjectPage(_ data: ExportData, subjectID: Int) -> String {
        let subject = ExportBuilder.subjectName(subjectID)
        var lines: [String] = []
        lines.append("# \(subject)")
        lines.append("")
        lines.append("| 日期 | 考试 | 原始分 | 赋分 | 满分 | 班级排名 | 年级排名 | 试卷 |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- | --- |")
        let records = data.paperRecords.filter { $0.subjectId == subjectID }.sorted { $0.uploadTime < $1.uploadTime }
        for record in records {
            lines.append("| \(String(record.uploadTime.prefix(10))) | \(escape(record.examNames.joined(separator: " / "))) | \(display(record.rawScore)) | \(display(record.degreeScore)) | \(display(record.fullMarks)) | \(rank(record.classRank)) | \(rank(record.gradeRank)) | \(escape(record.title)) |")
        }
        lines.append("")
        lines.append("> 不同试卷难度与分制可能不同，不要只按分数绝对值判断进退；可结合班排/校排看相对位置。")
        let knowledge = data.knowledgeRows.filter { row in
            data.questionRecords.contains { $0.subject == subject && $0.knowledge.contains(row.knowledge) && ($0.lost ?? 0) > 0 }
        }
        if !knowledge.isEmpty {
            lines.append("")
            lines.append("## 失分知识点")
            lines.append("")
            lines.append("| 知识点 | 涉及题数 | 累计失分 |")
            lines.append("| --- | --- | --- |")
            for row in knowledge.prefix(15) {
                lines.append("| \(escape(row.knowledge)) | \(row.questionCount) | \(row.totalLost) |")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - 辅助

    private static func sortedExams(_ data: ExportData) -> [ExamGroup] {
        data.input.exams.sorted { lhs, rhs in
            let left = newestDate(data, examID: lhs.id)
            let right = newestDate(data, examID: rhs.id)
            return left > right
        }
    }

    private static func newestDate(_ data: ExportData, examID: String) -> Date {
        let keys = Set(data.input.memberships.filter { $0.examID == examID }.map(\.paper))
        return data.papers.filter { keys.contains($0.key) }.compactMap(\.uploadTime).max() ?? .distantPast
    }

    private static func display(_ value: Decimal?) -> String { value.map { "\($0)" } ?? "—" }
    private static func rank(_ value: Int?) -> String { value.map(String.init) ?? "—" }
    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "／").replacingOccurrences(of: "\n", with: " ")
    }
}
