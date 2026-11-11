import Foundation

/// Excel / CSV 输出。Excel 给人看，CSV 给 AI/pandas 用，两者与 JSONL 同源。
enum ExportWorkbook {
    // MARK: - CSV

    static func writeTables(_ data: ExportData, to bundleURL: URL) throws {
        let tables: [(String, [[String]])] = [
            ("papers.csv", papersTable(data)),
            ("questions.csv", questionsTable(data)),
            ("exams.csv", examsTable(data)),
            ("exam_papers.csv", examPapersTable(data)),
            ("wrongbook.csv", wrongbookTable(data)),
            ("knowledge.csv", knowledgeTable(data)),
            ("trend.csv", trendTable(data)),
            ("analysis.csv", analysisTable(data))
        ]
        for (name, rows) in tables {
            let url = bundleURL.appendingPathComponent("data/tables/\(name)")
            try Data(csv(rows).utf8).write(to: url, options: .atomic)
        }
    }

    static func csv(_ rows: [[String]]) -> String {
        "\u{FEFF}" + rows.map { row in row.map(csvEscape).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    static func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    private static func papersTable(_ data: ExportData) -> [[String]] {
        var rows = [["paper_key", "child_id", "date", "exam_names", "subject", "title", "raw_score", "degree_score", "full_marks", "class_rank", "grade_rank", "class_mean", "grade_mean", "wrong_count", "included_in_exams"]]
        for record in data.paperRecords {
            rows.append([record.paperKey, record.childId, String(record.uploadTime.prefix(10)),
                         record.examNames.joined(separator: " / "), record.subject, record.title,
                         decimalString(record.rawScore), decimalString(record.degreeScore), decimalString(record.fullMarks),
                         intString(record.classRank), intString(record.gradeRank),
                         decimalString(record.classMean), decimalString(record.gradeMean), intString(record.wrongCount),
                         record.includedExamNames.joined(separator: " / ")])
        }
        return rows
    }

    private static func questionsTable(_ data: ExportData) -> [[String]] {
        var rows = [["question_id", "paper_key", "subject", "paper_title", "exam_names", "number", "name", "score", "full_mark", "lost", "status", "question_type", "knowledge", "optional", "has_stem_image", "has_answer_image", "has_solution_image", "student_answer", "right_answer", "marking_note"]]
        for record in data.questionRecords {
            rows.append([record.questionId, record.paperKey, record.subject, record.paperTitle,
                         record.examNames.joined(separator: " / "), record.number, record.name,
                         decimalString(record.score), decimalString(record.fullMark), decimalString(record.lost),
                         record.status, intString(record.questionType), record.knowledge.joined(separator: "|"),
                         boolString(record.optional), boolString(record.hasStemImage), boolString(record.hasAnswerImage),
                         boolString(record.hasSolutionImage), record.studentAnswer ?? "", record.rightAnswer ?? "",
                         record.markingNote ?? ""])
        }
        return rows
    }

    private static func examsTable(_ data: ExportData) -> [[String]] {
        var rows = [["exam_id", "name", "paper_count", "included_count", "total_score", "class_rank", "grade_rank", "reflection", "note"]]
        for record in data.examRecords {
            rows.append([record.examId, record.name, String(record.paperCount), String(record.includedCount),
                         decimalString(record.totalScore), intString(record.classRank), intString(record.gradeRank),
                         record.reflection, record.note])
        }
        return rows
    }

    private static func examPapersTable(_ data: ExportData) -> [[String]] {
        var rows = [["exam_id", "exam_name", "paper_key", "subject", "paper_title", "included", "score_basis", "score_used"]]
        for record in data.examPaperRecords {
            rows.append([record.examId, record.examName, record.paperKey, record.subject, record.paperTitle,
                         String(record.included), record.scoreBasis, decimalString(record.scoreUsed)])
        }
        return rows
    }

    private static func wrongbookTable(_ data: ExportData) -> [[String]] {
        var rows = [["entry_id", "question_id", "paper_key", "subject", "paper_title", "date", "number", "name", "score", "full_mark", "lost", "status", "knowledge", "hidden", "reviewed", "reviewed_at", "note"]]
        for record in data.wrongbookRecords {
            rows.append([record.entryId, record.questionId, record.paperKey, record.subject, record.paperTitle,
                         record.date, record.number, record.name, decimalString(record.score),
                         decimalString(record.fullMark), decimalString(record.lost), record.status,
                         record.knowledge.joined(separator: "|"), String(record.hidden), String(record.reviewed),
                         record.reviewedAt ?? "", record.note])
        }
        return rows
    }

    private static func knowledgeTable(_ data: ExportData) -> [[String]] {
        var rows = [["knowledge", "question_count", "paper_count", "total_lost", "school_student_rate", "school_class_rate"]]
        for record in data.knowledgeRows {
            rows.append([record.knowledge, String(record.questionCount), String(record.paperCount),
                         record.totalLost.description, percentString(record.schoolStudentRate), percentString(record.schoolClassRate)])
        }
        return rows
    }

    private static func trendTable(_ data: ExportData) -> [[String]] {
        var rows = [["date", "subject", "raw_score", "degree_score", "class_rank", "grade_rank", "exam"]]
        for record in data.paperRecords.sorted(by: { $0.uploadTime < $1.uploadTime }) {
            rows.append([String(record.uploadTime.prefix(10)), record.subject, decimalString(record.rawScore),
                         decimalString(record.degreeScore), intString(record.classRank), intString(record.gradeRank),
                         record.examNames.joined(separator: " / ")])
        }
        return rows
    }

    private static func analysisTable(_ data: ExportData) -> [[String]] {
        var rows = [["subject", "paper_title", "type", "item", "value", "value2", "value3"]]
        for record in data.analysisRecords {
            let analysis = record.paperAnalysis
            if let distribution = analysis.distribution {
                if let bins = distribution.classroom?.bins {
                    for bin in bins { rows.append([record.subject, record.paperTitle, "班级分布", bin.interval, "\(bin.count) 人", "", ""]) }
                }
                if let bins = distribution.grade?.bins {
                    for bin in bins { rows.append([record.subject, record.paperTitle, "年级分布", bin.interval, "\(bin.count) 人", "", ""]) }
                }
                if let interval = distribution.studentInterval {
                    rows.append([record.subject, record.paperTitle, "本人区间", interval, "", "", ""])
                }
            }
            for (key, level) in (analysis.difficulty?.levels ?? [:]) {
                rows.append([record.subject, record.paperTitle, "难度", key,
                             "满分 \(level.full?.description ?? "—")", "失分 \(level.lost?.description ?? "—")",
                             percentString(level.rate)])
            }
            for item in analysis.knowledge?.knowledges ?? [] {
                rows.append([record.subject, record.paperTitle, "知识点", item.name,
                             percentString(item.student), percentString(item.classroom), ""])
            }
        }
        return rows
    }

    // MARK: - Excel

    static func writeWorkbook(_ data: ExportData, to bundleURL: URL) throws {
        let alias = ExportBuilder.safeName(data.input.child.name.isEmpty ? "孩子" : data.input.child.name)
        let stamp = ExportBuilder.dateStamp(data.input.exportedAt, timeZone: data.input.timeZone)
        let fileName = "小闲成绩-\(alias)-\(stamp.prefix(8)).xlsx"
        let url = bundleURL.appendingPathComponent("xlsx/\(fileName)")
        let workbook = XLSXWorkbook(sheets: sheets(data), creator: "小闲")
        let bytes = try XLSXWriter.data(for: workbook)
        try bytes.write(to: url, options: .atomic)
    }

    static func sheets(_ data: ExportData) -> [XLSXSheet] {
        [overviewSheet(data), latestExamSheet(data), papersSheet(data), examsSheet(data),
         examPapersSheet(data), wrongbookSheet(data), knowledgeSheet(data), trendSheet(data),
         analysisSheet(data), readmeSheet(data)]
    }

    private static func overviewSheet(_ data: ExportData) -> XLSXSheet {
        let input = data.input
        var rows: [[XLSXValue]] = [
            [.text("项目"), .text("内容")],
            [.text("孩子"), .text(input.child.name)],
            [.text("导出时间"), .text(displayDate(input.exportedAt, timeZone: input.timeZone))],
            [.text("导出范围"), .text("该孩子全部成绩、考试、错题与学校分析")],
            [.text("数据时间范围"), .text(dateRange(data))],
            [.text("试卷数"), .integer(data.papers.count)],
            [.text("逐题内容"), .text("\(data.questionRecords.count) 题")],
            [.text("考试场次"), .integer(input.exams.count)],
            [.text("错题条目"), .integer(data.wrongbookRecords.count)],
            [.text("图片引用"), .text("\(data.mediaRefs.count) 条（图片未随包导出，用工具按需获取）")],
            [.text("App 版本"), .text(input.appVersion)],
            [.text("导出格式版本"), .text("1.0")],
            [.text("说明"), .text("本表为人类阅读版本；AI 分析请使用 CSV/JSONL/Markdown。首行为冻结表头，可按列筛选。")]
        ]
        rows.append([])
        rows.append([.text("口径与限制"), .text("原始分与赋分为学校给出；班排/校排为学校提供，人数未知时不能换算百分位；手动总分由家长勾选汇总，不是学校官方总分；错题只保留最新修订。")])
        return XLSXSheet(name: "总览", rows: rows, columnWidths: [18, 90])
    }

    private static func latestExamSheet(_ data: ExportData) -> XLSXSheet {
        var rows: [[XLSXValue]] = [["科目", "试卷", "原始分", "赋分", "满分", "班级排名", "年级排名", "计入总分", "计分口径"].map { .text($0) }]
        guard let exam = latestExam(data) else { return XLSXSheet(name: "最新考试", rows: rows) }
        let papers = data.examPaperRecords.filter { $0.examId == exam.id }
        if papers.isEmpty {
            rows.append([.text(exam.name), .text("本场还没有试卷")])
        } else {
            for item in papers.sorted(by: { $0.subject < $1.subject }) {
                let record = data.paperRecords.first { $0.paperKey == item.paperKey }
                rows.append([
                    .text(item.subject), .text(item.paperTitle),
                    decimalCell(record?.rawScore), decimalCell(record?.degreeScore), decimalCell(record?.fullMarks),
                    intCell(record?.classRank), intCell(record?.gradeRank),
                    .text(item.included ? "是" : "否"),
                    .text(basisName(item.scoreBasis))
                ])
            }
        }
        return XLSXSheet(name: "最新考试", rows: rows, columnWidths: [10, 60, 8, 8, 8, 9, 9, 9, 10])
    }

    private static func papersSheet(_ data: ExportData) -> XLSXSheet {
        var rows: [[XLSXValue]] = [["日期", "考试", "科目", "试卷标题", "原始分", "赋分", "满分", "班级排名", "年级排名", "班级均分", "年级均分", "错题数", "计入总分", "计分口径"].map { .text($0) }]
        for record in data.paperRecords {
            let basis = data.examPaperRecords.first { $0.paperKey == record.paperKey }?.scoreBasis
            rows.append([
                .text(String(record.uploadTime.prefix(10))), .text(record.examNames.joined(separator: " / ")),
                .text(record.subject), .text(record.title), decimalCell(record.rawScore), decimalCell(record.degreeScore),
                decimalCell(record.fullMarks), intCell(record.classRank), intCell(record.gradeRank),
                decimalCell(record.classMean), decimalCell(record.gradeMean), intCell(record.wrongCount),
                .text(record.includedExamNames.isEmpty ? "否" : "是"), .text(basis.map(basisName) ?? "—")
            ])
        }
        return XLSXSheet(name: "成绩明细", rows: rows, columnWidths: [11, 18, 8, 52, 8, 8, 8, 9, 9, 9, 9, 8, 9, 10])
    }

    private static func examsSheet(_ data: ExportData) -> XLSXSheet {
        var rows: [[XLSXValue]] = [["考试", "试卷数", "计入总分卷数", "手动总分", "班级排名", "年级排名", "标签", "笔记"].map { .text($0) }]
        for record in data.examRecords {
            rows.append([.text(record.name), .integer(record.paperCount), .integer(record.includedCount),
                         decimalCell(record.totalScore), intCell(record.classRank), intCell(record.gradeRank),
                         .text(record.reflection), .text(record.note)])
        }
        return XLSXSheet(name: "考试汇总", rows: rows, columnWidths: [24, 8, 11, 9, 9, 9, 16, 60])
    }

    private static func examPapersSheet(_ data: ExportData) -> XLSXSheet {
        var rows: [[XLSXValue]] = [["考试", "科目", "试卷标题", "是否计入总分", "计分口径", "采用的分数"].map { .text($0) }]
        for record in data.examPaperRecords {
            rows.append([.text(record.examName), .text(record.subject), .text(record.paperTitle),
                         .text(record.included ? "是" : "否"), .text(basisName(record.scoreBasis)),
                         decimalCell(record.scoreUsed)])
        }
        return XLSXSheet(name: "考试科目", rows: rows, columnWidths: [24, 8, 52, 11, 10, 10])
    }

    private static func wrongbookSheet(_ data: ExportData) -> XLSXSheet {
        var rows: [[XLSXValue]] = [["日期", "科目", "题号", "得分", "满分", "失分", "知识点", "回看状态", "笔记", "试卷"].map { .text($0) }]
        for record in data.wrongbookRecords {
            rows.append([.text(record.date), .text(record.subject), .text(record.name),
                         decimalCell(record.score), decimalCell(record.fullMark), decimalCell(record.lost),
                         .text(record.knowledge.joined(separator: " · ")),
                         .text(record.hidden ? "已隐藏" : record.reviewed ? "已回看" : "待回看"),
                         .text(record.note), .text(record.paperTitle)])
        }
        return XLSXSheet(name: "错题本", rows: rows, columnWidths: [11, 8, 9, 7, 7, 7, 30, 10, 40, 50])
    }

    private static func knowledgeSheet(_ data: ExportData) -> XLSXSheet {
        var rows: [[XLSXValue]] = [["知识点", "出现次数", "涉及试卷数", "累计失分", "学校个人得分率", "学校班级得分率"].map { .text($0) }]
        for record in data.knowledgeRows {
            rows.append([.text(record.knowledge), .integer(record.questionCount), .integer(record.paperCount),
                         .decimal(NSDecimalNumber(decimal: record.totalLost).doubleValue),
                         .text(percentString(record.schoolStudentRate)), .text(percentString(record.schoolClassRate))])
        }
        return XLSXSheet(name: "知识点", rows: rows, columnWidths: [35, 8, 11, 9, 14, 14])
    }

    private static func trendSheet(_ data: ExportData) -> XLSXSheet {
        var rows: [[XLSXValue]] = [["日期", "科目", "原始分", "赋分", "班级排名", "年级排名", "考试"].map { .text($0) }]
        for record in data.paperRecords.sorted(by: { $0.uploadTime < $1.uploadTime }) {
            rows.append([.text(String(record.uploadTime.prefix(10))), .text(record.subject),
                         decimalCell(record.rawScore), decimalCell(record.degreeScore),
                         intCell(record.classRank), intCell(record.gradeRank),
                         .text(record.examNames.joined(separator: " / "))])
        }
        return XLSXSheet(name: "趋势", rows: rows, columnWidths: [11, 8, 8, 8, 9, 9, 24])
    }

    private static func analysisSheet(_ data: ExportData) -> XLSXSheet {
        var rows: [[XLSXValue]] = [["科目", "试卷", "类型", "项目", "数值", "数值2", "数值3"].map { .text($0) }]
        for record in data.analysisRecords {
            let analysis = record.paperAnalysis
            if let bins = analysis.distribution?.classroom?.bins {
                for bin in bins { rows.append([.text(record.subject), .text(record.paperTitle), .text("班级分布"), .text(bin.interval), .text("\(bin.count) 人")]) }
            }
            if let bins = analysis.distribution?.grade?.bins {
                for bin in bins { rows.append([.text(record.subject), .text(record.paperTitle), .text("年级分布"), .text(bin.interval), .text("\(bin.count) 人")]) }
            }
            if let level = analysis.difficulty?.levels?["easy"] {
                rows.append([.text(record.subject), .text(record.paperTitle), .text("基础题"), .text("得分率"),
                             .text(percentString(level.rate)), .text("满分 \(level.full?.description ?? "—")")])
            }
            if let level = analysis.difficulty?.levels?["middle"] {
                rows.append([.text(record.subject), .text(record.paperTitle), .text("中等题"), .text("得分率"),
                             .text(percentString(level.rate)), .text("满分 \(level.full?.description ?? "—")")])
            }
            if let level = analysis.difficulty?.levels?["hard"] {
                rows.append([.text(record.subject), .text(record.paperTitle), .text("较难题"), .text("得分率"),
                             .text(percentString(level.rate)), .text("满分 \(level.full?.description ?? "—")")])
            }
            for item in (analysis.knowledge?.knowledges ?? []).sorted(by: { ($0.student ?? 2) < ($1.student ?? 2) }) {
                rows.append([.text(record.subject), .text(record.paperTitle), .text("知识点"), .text(item.name),
                             .text("个人 " + percentString(item.student)), .text("班级 " + percentString(item.classroom))])
            }
        }
        return XLSXSheet(name: "学校分析", rows: rows, columnWidths: [8, 50, 10, 30, 14, 14])
    }

    private static func readmeSheet(_ data: ExportData) -> XLSXSheet {
        let rows: [[XLSXValue]] = [
            [.text("项目"), .text("说明")],
            [.text("孩子"), .text(data.input.child.name)],
            [.text("导出时间"), .text(displayDate(data.input.exportedAt, timeZone: data.input.timeZone))],
            [.text("字段"), .text("原始分/赋分为学校发布；班级排名/年级排名的分母学校未提供，不能换算百分位；手动总分是家长勾选汇总，不是学校官方总分。")],
            [.text("错题"), .text("错题按“失分题 + 已保存的回看状态”生成；失分 = 满分 - 得分；回看状态与笔记来自本机。")],
            [.text("趋势"), .text("同一科目的历次记录按时间排列；不同试卷难度不同，不直接比较分数高低。")],
            [.text("图片"), .text("原卷与题目图片未随包导出，使用 tools/xiaoxian-media 取图；图片可能含孩子手写姓名，请只在本机使用。")],
            [.text("修订"), .text("本机只保留最新成绩快照；学校后续改分会在下次同步时更新，历史版本不在导出范围内。")],
            [.text("AI 使用"), .text("优先使用 data/*.jsonl 与 data/tables/*.csv；Markdown 适合直接给大模型阅读。")],
            [.text("隐私"), .text("数据含未成年人信息，分享给云端 AI 或他人前请先脱敏并确认。")]
        ]
        return XLSXSheet(name: "说明", rows: rows, columnWidths: [12, 100])
    }

    // MARK: - 辅助

    static func latestExam(_ data: ExportData) -> ExamGroup? {
        data.input.exams.max { lhs, rhs in
            latestPaperDate(data, examID: lhs.id) < latestPaperDate(data, examID: rhs.id)
        }
    }

    private static func latestPaperDate(_ data: ExportData, examID: String) -> Date {
        let keys = Set(data.input.memberships.filter { $0.examID == examID }.map(\.paper))
        return data.papers.filter { keys.contains($0.key) }.compactMap(\.uploadTime).max() ?? .distantPast
    }

    static func dateRange(_ data: ExportData) -> String {
        let dates = data.papers.compactMap(\.uploadTime).sorted()
        guard let first = dates.first, let last = dates.last else { return "—" }
        return "\(ExportBuilder.dayString(first, timeZone: data.input.timeZone)) ~ \(ExportBuilder.dayString(last, timeZone: data.input.timeZone))"
    }

    static func decimalString(_ value: Decimal?) -> String { value.map { "\($0)" } ?? "" }
    static func intString(_ value: Int?) -> String { value.map(String.init) ?? "" }
    static func boolString(_ value: Bool?) -> String { value.map { $0 ? "true" : "false" } ?? "" }
    static func percentString(_ value: Double?) -> String { value.map { String(format: "%.1f%%", $0 * 100) } ?? "" }

    static func decimalCell(_ value: Decimal?) -> XLSXValue {
        guard let value else { return .blank }
        return .decimal(NSDecimalNumber(decimal: value).doubleValue)
    }
    static func intCell(_ value: Int?) -> XLSXValue { value.map { .integer($0) } ?? .blank }

    static func basisName(_ basis: String) -> String {
        switch basis {
        case "raw": "原始分"
        case "degree": "学校赋分"
        default: "待确认"
        }
    }

    private static func displayDate(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
