import Foundation
import CryptoKit

struct ExportChildRecord: Encodable {
    let childId: String
    let name: String
}

/// 导出期的数据自检提示：不影响导出，但提示分析层注意。
struct ExportWarning: Encodable {
    let kind: String
    let paperKey: String
    let detail: String
}

struct ExportPaperRecord: Encodable {
    let paperKey: String
    let childId: String
    let answerUID: String
    let subjectId: Int
    let subject: String
    let title: String
    let uploadTime: String
    let rawScore: Decimal?
    let degreeScore: Decimal?
    let fullMarks: Decimal?
    let classRank: Int?
    let gradeRank: Int?
    let classMean: Decimal?
    let gradeMean: Decimal?
    let wrongCount: Int?
    let examNames: [String]
    let includedExamNames: [String]
    /// 学校列表里是否还能查到这张卷；false 表示已被学校删除（引用会标 unavailable）。
    let availableFromSchool: Bool
    let missingSince: String?
    /// 同一次考试的多个发布版本共用一个组号；用于分析层去重。
    let versionGroup: String
    /// 本卷已被哪一版取代（仅对已被删除的旧版有意义）。
    let supersededBy: String?
}

struct ExportContentRecord: Encodable {
    let paperKey: String
    let checkedAt: String
    let pages: [Int]
    let questionCount: Int
    let wrongQuestionNumbers: [String]
    let hasStoredImages: Bool
}

struct ExportQuestionRecord: Encodable {
    let questionId: String
    let paperKey: String
    let childId: String
    let subject: String
    let paperTitle: String
    let examNames: [String]
    let number: String
    /// 题号为数组形式（如 ["5.4.1","5.4.2"]）时保留原始值，否则为 nil。
    let rawNumber: String?
    /// 题号拆解结果，供统计使用；普通题号就是单元素数组。
    let numberParts: [String]
    let name: String
    let score: Decimal?
    let fullMark: Decimal?
    let lost: Decimal?
    let status: String
    let questionType: Int?
    let knowledge: [String]
    let optional: Bool?
    let hasStemImage: Bool
    let hasAnswerImage: Bool
    let hasSolutionImage: Bool
    let studentAnswer: String?
    let rightAnswer: String?
    let markingNote: String?
    let reviewed: Bool?
    let hidden: Bool?
    let note: String?
}

struct ExportExamRecord: Encodable {
    let examId: String
    let name: String
    let paperCount: Int
    let includedCount: Int
    let totalScore: Decimal?
    let classRank: Int?
    let gradeRank: Int?
    let reflection: String
    let note: String
}

struct ExportExamPaperRecord: Encodable {
    let examId: String
    let examName: String
    let paperKey: String
    let subject: String
    let paperTitle: String
    let included: Bool
    let scoreBasis: String
    let scoreUsed: Decimal?
}

struct ExportWrongbookRecord: Encodable {
    let entryId: String
    let questionId: String
    let paperKey: String
    let childId: String
    let subject: String
    let paperTitle: String
    let date: String
    let number: String
    let name: String
    let score: Decimal?
    let fullMark: Decimal?
    let lost: Decimal?
    let status: String
    let knowledge: [String]
    let hidden: Bool
    let reviewed: Bool
    let reviewedAt: String?
    let note: String
}

struct ExportAnalysisRecord: Encodable {
    let paperKey: String
    let subject: String
    let paperTitle: String
    let paperAnalysis: PaperAnalysis
}

struct ExportKnowledgeRow: Encodable {
    let knowledge: String
    let questionCount: Int
    let paperCount: Int
    let totalLost: Decimal
    let schoolStudentRate: Double?
    let schoolClassRate: Double?
}

/// 从 ExportInput 组装出导出用的行数据；Excel/CSV/Markdown/JSONL 共用同一份。
struct ExportData {
    let input: ExportInput
    let papers: [PaperSnapshot]
    let questions: [PaperQuestion]
    let contents: [PaperKey: PaperContent]

    let childRecords: [ExportChildRecord]
    let paperRecords: [ExportPaperRecord]
    let contentRecords: [ExportContentRecord]
    let questionRecords: [ExportQuestionRecord]
    let examRecords: [ExportExamRecord]
    let examPaperRecords: [ExportExamPaperRecord]
    let wrongbookRecords: [ExportWrongbookRecord]
    let analysisRecords: [ExportAnalysisRecord]
    let knowledgeRows: [ExportKnowledgeRow]
    let mediaRefs: [MediaRef]
    let warnings: [ExportWarning]

    var summary: (papers: Int, questions: Int, wrongEntries: Int, exams: Int, mediaRefs: Int) {
        (papers.count, questions.count, wrongbookRecords.count, input.exams.count, mediaRefs.count)
    }

    init(input: ExportInput) {
        self.input = input
        let timeZone = input.timeZone
        let missingFromList = input.syncState?.missingFromList ?? [:]
        var exportWarnings: [ExportWarning] = []
        let papers = input.papers.sorted { ($0.uploadTime ?? .distantPast) > ($1.uploadTime ?? .distantPast) }
        self.papers = papers
        self.contents = input.contents

        let examNames = Dictionary(uniqueKeysWithValues: input.exams.map { ($0.id, $0.name) })
        func memberships(for key: PaperKey) -> [ExamMembership] { input.memberships.filter { $0.paper == key } }

        // 版本组：用于识别"同一次考试的多个发布版本"（如历史期中新旧两版）。
        func versionGroup(of paper: PaperSnapshot) -> String {
            let count = input.contents[paper.key]?.questions?.count ?? 0
            let full = paper.fullMarks.map { "\($0)" } ?? "-"
            let score = paper.rawScore.map { "\($0)" } ?? "-"
            return "s\(paper.subjectID)-f\(full)-r\(score)-n\(count)"
        }
        let groups = Dictionary(grouping: papers, by: versionGroup(of:))
        // 同一版本组里，能正常取到的卷优先作为"当前版本"。
        let canonicalByGroup: [String: PaperKey] = groups.compactMapValues { members in
            members.first { missingFromList[$0.key.answerUID] == nil }?.key
        }

        childRecords = [ExportChildRecord(childId: input.child.id, name: input.child.name)]
        paperRecords = papers.map { paper in
            let key = paper.key
            let items = memberships(for: key)
            return ExportPaperRecord(
                paperKey: paperKeyString(key), childId: key.childID, answerUID: key.answerUID,
                subjectId: paper.subjectID, subject: ExportBuilder.subjectName(paper.subjectID), title: paper.title,
                uploadTime: ExportBuilder.isoString(paper.uploadTime ?? input.exportedAt, timeZone: timeZone),
                rawScore: paper.rawScore, degreeScore: paper.degreeScore, fullMarks: paper.fullMarks,
                classRank: paper.classRank, gradeRank: paper.gradeRank,
                classMean: paper.classMean, gradeMean: paper.gradeMean, wrongCount: paper.wrongCount,
                examNames: items.compactMap { examNames[$0.examID] },
                includedExamNames: items.filter(\.countsInTotal).compactMap { examNames[$0.examID] },
                availableFromSchool: missingFromList[key.answerUID] == nil,
                missingSince: missingFromList[key.answerUID].map {
                    ExportBuilder.isoString($0, timeZone: timeZone)
                },
                versionGroup: versionGroup(of: paper),
                supersededBy: {
                    guard missingFromList[key.answerUID] != nil,
                          let canonical = canonicalByGroup[versionGroup(of: paper)],
                          canonical != key else { return nil }
                    return paperKeyString(canonical)
                }())
        }

        var allQuestions: [PaperQuestion] = []
        var contentRecords: [ExportContentRecord] = []
        var questionRecords: [ExportQuestionRecord] = []
        var wrongbookRecords: [ExportWrongbookRecord] = []
        var mediaRefs: [MediaRef] = []

        for paper in papers {
            guard let content = input.contents[paper.key] else { continue }
            let key = paper.key
            let items = memberships(for: key)
            let names = items.compactMap { examNames[$0.examID] }
            let questions = content.questions ?? []
            // 学校列表里已没有这张卷：引用照旧生成但标 unavailable，CLI 不会发请求。
            let unavailable = missingFromList[key.answerUID] != nil
            if unavailable {
                exportWarnings.append(ExportWarning(
                    kind: "paperMissingFromSchool", paperKey: paperKeyString(key),
                    detail: "学校列表已无此卷（\(missingFromList[key.answerUID].map { ExportBuilder.isoString($0, timeZone: timeZone) } ?? "")），其 \(questions.count) 道题的图片引用标记为 unavailable。"))
            }
            allQuestions.append(contentsOf: questions)
            contentRecords.append(ExportContentRecord(
                paperKey: paperKeyString(key), checkedAt: ExportBuilder.isoString(content.checkedAt, timeZone: timeZone),
                pages: content.pages, questionCount: questions.count,
                wrongQuestionNumbers: content.wrongQuestions.map(\.number),
                hasStoredImages: content.imageStorageID != nil || content.questionStorageID != nil))

            for question in questions {
                let state = input.wrongbook[wrongbookKey(key: key, number: question.number)]
                let entry = WrongbookEntry(paper: paper, question: question, state: state ?? WrongbookState())
                questionRecords.append(ExportQuestionRecord(
                    questionId: questionKeyString(key, number: question.number),
                    paperKey: paperKeyString(key), childId: key.childID,
                    subject: ExportBuilder.subjectName(paper.subjectID), paperTitle: paper.title,
                    examNames: names, number: question.number,
                    rawNumber: question.number.hasPrefix("[") ? question.number : nil,
                    numberParts: numberParts(question.number),
                    name: question.name,
                    score: question.score, fullMark: question.fullMark, lost: question.lost,
                    status: question.status, questionType: question.questionType,
                    knowledge: question.knowledge, optional: question.optional,
                    hasStemImage: !(question.stemPages ?? []).isEmpty || !(question.stemImages ?? []).isEmpty,
                    hasAnswerImage: !(question.answerPages ?? []).isEmpty || !(question.answerImages ?? []).isEmpty,
                    hasSolutionImage: !(question.solutionPages ?? []).isEmpty || !(question.solutionImages ?? []).isEmpty,
                    studentAnswer: question.studentAnswer, rightAnswer: question.rightAnswer,
                    markingNote: question.markingNote,
                    reviewed: state?.reviewedFingerprint == entry.fingerprint,
                    hidden: state?.hidden ?? false,
                    note: state?.note ?? ""))
                if input.options.includeWrongbook, (question.lost ?? 0) > 0 || state != nil {
                    wrongbookRecords.append(ExportWrongbookRecord(
                        entryId: key.answerUID + ":" + question.number,
                        questionId: questionKeyString(key, number: question.number),
                        paperKey: paperKeyString(key), childId: key.childID,
                        subject: ExportBuilder.subjectName(paper.subjectID), paperTitle: paper.title,
                        date: ExportBuilder.dayString(paper.uploadTime, timeZone: timeZone),
                        number: question.number, name: question.name,
                        score: question.score, fullMark: question.fullMark, lost: question.lost,
                        status: question.status, knowledge: question.knowledge,
                        hidden: state?.hidden ?? false,
                        reviewed: state?.reviewedFingerprint == entry.fingerprint,
                        reviewedAt: state?.reviewedAt.map { ExportBuilder.isoString($0, timeZone: timeZone) },
                        note: state?.note ?? ""))
                }
            }

            for page in content.pages {
                mediaRefs.append(MediaRef(
                    refId: "paper:\(key.childID):\(key.answerUID):p\(page)", kind: "paper_page",
                    paperKey: paperKeyString(key), childId: key.childID, answerUID: key.answerUID,
                    page: page, questionNumber: nil, expected: "image/jpeg",
                    source: MediaRef.Source(api: "/parentmobile/checkfull", params: ["answer_uid": key.answerUID]),
                    unavailable: unavailable ? true : nil))
            }
            for question in questions where !(question.stemPages ?? []).isEmpty || !(question.stemImages ?? []).isEmpty {
                mediaRefs.append(MediaRef(
                    refId: "question:\(key.childID):\(key.answerUID):\(question.number):stem", kind: "question_stem",
                    paperKey: paperKeyString(key), childId: key.childID, answerUID: key.answerUID,
                    page: nil, questionNumber: question.number, expected: "image/jpeg",
                    source: MediaRef.Source(api: "/parentmobile/wrongdetails",
                                            params: ["answer_uid": key.answerUID, "question_number": question.number]),
                    unavailable: unavailable ? true : nil))
            }
            for question in questions where !(question.answerPages ?? []).isEmpty || !(question.answerImages ?? []).isEmpty {
                mediaRefs.append(MediaRef(
                    refId: "question:\(key.childID):\(key.answerUID):\(question.number):answer", kind: "question_answer",
                    paperKey: paperKeyString(key), childId: key.childID, answerUID: key.answerUID,
                    page: nil, questionNumber: question.number, expected: "image/jpeg",
                    source: MediaRef.Source(api: "/parentmobile/wrongdetails",
                                            params: ["answer_uid": key.answerUID, "question_number": question.number]),
                    unavailable: unavailable ? true : nil))
            }
            for question in questions where !(question.solutionPages ?? []).isEmpty || !(question.solutionImages ?? []).isEmpty {
                mediaRefs.append(MediaRef(
                    refId: "question:\(key.childID):\(key.answerUID):\(question.number):solution", kind: "question_solution",
                    paperKey: paperKeyString(key), childId: key.childID, answerUID: key.answerUID,
                    page: nil, questionNumber: question.number, expected: "image/jpeg",
                    source: MediaRef.Source(api: "/parentmobile/wrongdetails",
                                            params: ["answer_uid": key.answerUID, "question_number": question.number]),
                    unavailable: unavailable ? true : nil))
            }
        }

        // 题号自检：数组型题号、以及"叶题号超出题量"（说明上游题号与试卷不符）。
        for paper in papers {
            guard let content = input.contents[paper.key] else { continue }
            let questions = content.questions ?? []
            let key = paper.key
            for question in questions where question.number.hasPrefix("[") {
                exportWarnings.append(ExportWarning(
                    kind: "arrayQuestionNumber", paperKey: paperKeyString(key),
                    detail: "题号为数组形式：\(question.number)；已拆解为 \(numberParts(question.number).joined(separator: "/"))。"))
            }
            let leafMax = questions.compactMap { numberParts($0.number).last.flatMap { Int($0) } }.max() ?? 0
            if questions.count > 0, leafMax > questions.count {
                exportWarnings.append(ExportWarning(
                    kind: "questionNumberGap", paperKey: paperKeyString(key),
                    detail: "题量 \(questions.count) 道，但最大题号是 \(leafMax)：题号与试卷可能不一致，按题号定位结果需谨慎。"))
            }
        }
        for (group, members) in groups where members.count > 1 {
            exportWarnings.append(ExportWarning(
                kind: "duplicateVersion", paperKey: members.map { paperKeyString($0.key) }.sorted().joined(separator: " | "),
                detail: "同一版本组 \(group) 有 \(members.count) 个发布版本，分析时请按 versionGroup 去重。"))
        }

        self.questions = allQuestions
        self.warnings = exportWarnings
        self.contentRecords = contentRecords
        self.questionRecords = questionRecords
        self.wrongbookRecords = wrongbookRecords
        self.mediaRefs = mediaRefs

        examRecords = input.exams.map { group in
            let items = input.memberships.filter { $0.examID == group.id }
            let total: ExamTotal = CalculateExamTotal()(papers, memberships: items)
            var totalScore: Decimal?
            if case .available(let score, _) = total { totalScore = score }
            return ExportExamRecord(
                examId: group.id, name: group.name,
                paperCount: items.count, includedCount: items.filter(\.countsInTotal).count,
                totalScore: totalScore, classRank: group.classRank, gradeRank: group.gradeRank,
                reflection: group.reflection, note: group.note)
        }

        var examPaperRecords: [ExportExamPaperRecord] = []
        for group in input.exams {
            for item in input.memberships where item.examID == group.id {
                guard let paper = papers.first(where: { $0.key == item.paper }) else { continue }
                let score: Decimal? = switch item.scoreBasis {
                case .raw: paper.rawScore
                case .degree: paper.degreeScore
                case .unconfirmed: nil
                }
                examPaperRecords.append(ExportExamPaperRecord(
                    examId: group.id, examName: group.name, paperKey: paperKeyString(paper.key),
                    subject: ExportBuilder.subjectName(paper.subjectID), paperTitle: paper.title,
                    included: item.countsInTotal, scoreBasis: item.scoreBasis.rawValue, scoreUsed: score))
            }
        }
        self.examPaperRecords = examPaperRecords

        analysisRecords = papers.compactMap { paper in
            guard input.options.includeAnalysis, let analysis = input.analyses[paper.key] else { return nil }
            return ExportAnalysisRecord(paperKey: paperKeyString(paper.key),
                                        subject: ExportBuilder.subjectName(paper.subjectID),
                                        paperTitle: paper.title, paperAnalysis: analysis)
        }

        // 知识点聚合：以逐题知识点为口径，学校分析只补充得分率。
        struct Accumulator {
            var count = 0
            var papers = Set<String>()
            var lost: Decimal = 0
        }
        var accumulators: [String: Accumulator] = [:]
        for record in questionRecords {
            for name in record.knowledge where !name.isEmpty {
                var acc = accumulators[name] ?? Accumulator()
                acc.count += 1
                acc.papers.insert(record.paperKey)
                acc.lost += record.lost ?? 0
                accumulators[name] = acc
            }
        }
        var schoolRates: [String: (student: Double?, classroom: Double?)] = [:]
        for analysis in input.analyses.values {
            for item in analysis.knowledge?.knowledges ?? [] {
                schoolRates[item.name] = (item.student, item.classroom)
            }
        }
        knowledgeRows = accumulators.map { name, acc in
            ExportKnowledgeRow(knowledge: name, questionCount: acc.count, paperCount: acc.papers.count,
                               totalLost: acc.lost,
                               schoolStudentRate: schoolRates[name]?.student,
                               schoolClassRate: schoolRates[name]?.classroom)
        }.sorted { $0.totalLost > $1.totalLost }
    }
}

func paperKeyString(_ key: PaperKey) -> String { "\(key.childID):\(key.answerUID)" }
/// 把题号拆成可统计的片段：普通题号返回单元素数组；
/// 数组型题号（如 `["5.4.1","5.4.2"]`）返回拆开后的多项；逗号分隔也拆开。
func numberParts(_ raw: String) -> [String] {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("["), let data = trimmed.data(using: .utf8),
       let list = try? JSONDecoder().decode([String].self, from: data) {
        let parts = list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? [trimmed] : parts
    }
    if trimmed.contains(",") {
        let parts = trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? [trimmed] : parts
    }
    return [trimmed]
}

func questionKeyString(_ key: PaperKey, number: String) -> String { "\(paperKeyString(key))#\(number)" }
func wrongbookKey(key: PaperKey, number: String) -> String { "\(key.answerUID):\(number)" }
