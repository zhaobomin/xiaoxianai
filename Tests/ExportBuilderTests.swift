import XCTest
@testable import XiaoXian

final class ExportBuilderTests: XCTestCase {
    func testFullExportBundleContainsExpectedFiles() throws {
        let key = PaperKey(childID: "c", answerUID: "p")
        let paper = PaperSnapshot(key: key, subjectID: 1, title: "语文期中试卷", rawScore: 103,
                                  degreeScore: nil, classRank: 7, gradeRank: 92, wrongCount: 1,
                                  uploadTime: Date(), fullMarks: 150)
        var question = PaperQuestion(number: "1", name: "第 1 题", score: 1, fullMark: 2,
                                     questionType: 1, knowledge: ["散文阅读"], rightAnswer: "A", studentAnswer: "B")
        question.stemPages = [1]
        let content = PaperContent(key: key, wrongQuestions: [WrongQuestion(number: "1", score: 1)],
                                   pages: [1], checkedAt: Date(), questions: [question])
        let exam = ExamGroup(id: "e1", childID: "c", name: "期中考试", classRank: 10, gradeRank: 50)
        let membership = ExamMembership(paper: key, examID: "e1", countsInTotal: true, scoreBasis: .raw)
        var state = WrongbookState(); state.note = "需要复习"
        let input = ExportInput(
            child: SchoolChild(id: "c", name: "测试孩子"),
            papers: [paper], contents: [key: content], exams: [exam], memberships: [membership],
            analyses: [:], wrongbook: ["p:1": state], syncState: nil,
            appVersion: "1.0 (test)", exportedAt: Date(),
            timeZone: TimeZone(identifier: "Asia/Shanghai")!)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("export-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let result = try ExportBuilder.build(input, workingDirectory: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.zipURL.path))
        XCTAssertGreaterThan(result.size, 0)
        XCTAssertEqual(result.summary.papers, 1)
        XCTAssertEqual(result.summary.questions, 1)
        XCTAssertEqual(result.summary.mediaRefs, 2) // 1 页图 + 1 题干图

        let zipData = try Data(contentsOf: result.zipURL)
        let archive = try StoredZIP.read(zipData)
        let entries = archive.files
        let names = Set(entries.keys)
        for expected in ["manifest.json", "README-AI.md", "00-index.md", "01-summary.md",
                         "data/papers.jsonl", "data/questions.jsonl", "data/exams.jsonl",
                         "data/tables/papers.csv", "media/refs.jsonl", "checksums.sha256"] {
            XCTAssertTrue(names.contains(where: { $0.hasSuffix(expected) }), "缺少 \(expected)")
        }
        XCTAssertTrue(names.contains(where: { $0.contains("/xlsx/") && $0.hasSuffix(".xlsx") }), "缺少 Excel")
        XCTAssertTrue(names.contains(where: { $0.hasSuffix("/02-exams/期中考试.md") }), "缺少考试 Markdown")

        let paperLine = try XCTUnwrap(entries.first { $0.key.hasSuffix("data/papers.jsonl") }?.value)
        let paperText = String(decoding: paperLine, as: UTF8.self)
        XCTAssertTrue(paperText.contains("\"subject\":\"语文\""))
        XCTAssertTrue(paperText.contains("\"classRank\":7"))

        let refs = try XCTUnwrap(entries.first { $0.key.hasSuffix("media/refs.jsonl") }?.value)
        let refsText = String(decoding: refs, as: UTF8.self)
        XCTAssertTrue(refsText.contains("paper:c:p:p1"))
        XCTAssertTrue(refsText.contains("question_stem"))

        let manifest = try XCTUnwrap(entries.first { $0.key.hasSuffix("manifest.json") }?.value)
        let manifestText = String(decoding: manifest, as: UTF8.self)
        XCTAssertTrue(manifestText.contains("\"mode\" : \"references\""))

        // Excel 本身也是一个 zip，检查工作簿结构。
        let cliName = try XCTUnwrap(names.first { $0.hasSuffix("tools/xiaoxian-media/xiaoxian-media") })
        let cliMode = try XCTUnwrap(archive.modes[cliName])
        XCTAssertNotEqual(cliMode & 0o111, 0, "CLI 解压后应可执行")

        let xlsxEntry = try XCTUnwrap(entries.first { $0.key.contains("/xlsx/") && $0.key.hasSuffix(".xlsx") }?.value)
        let xlsxEntries = try StoredZIP.read(xlsxEntry).files
        XCTAssertTrue(xlsxEntries.keys.contains("xl/workbook.xml"))
        XCTAssertTrue(xlsxEntries.keys.contains("xl/worksheets/sheet1.xml"))
        let workbook = String(decoding: try XCTUnwrap(xlsxEntries["xl/workbook.xml"]), as: UTF8.self)
        XCTAssertTrue(workbook.contains("总览"))
        XCTAssertTrue(workbook.contains("成绩明细"))
    }
}

/// 只读 store 方式的最小 zip 解析，用于测试核验导出包结构。
private enum StoredZIP {
    struct Archive {
        let files: [String: Data]
        let modes: [String: UInt32]
    }

    static func read(_ data: Data) throws -> Archive {
        guard let eocd = data.lastIndex(ofSignature: 0x0605_4b50) else { throw ZipError.invalid }
        let count = Int(data.uint16(eocd + 10))
        let directoryOffset = Int(data.uint32(eocd + 16))
        var files: [String: Data] = [:]
        var modes: [String: UInt32] = [:]
        var cursor = directoryOffset
        for _ in 0..<count {
            guard data.uint32(cursor) == 0x0201_4b50 else { throw ZipError.invalid }
            let nameLength = Int(data.uint16(cursor + 28))
            let extraLength = Int(data.uint16(cursor + 30))
            let commentLength = Int(data.uint16(cursor + 32))
            let localOffset = Int(data.uint32(cursor + 42))
            let name = String(decoding: data.subdata(in: (cursor + 46)..<(cursor + 46 + nameLength)), as: UTF8.self)
            modes[name] = data.uint32(cursor + 38) >> 16
            guard data.uint32(localOffset) == 0x0403_4b50 else { throw ZipError.invalid }
            let localNameLength = Int(data.uint16(localOffset + 26))
            let localExtraLength = Int(data.uint16(localOffset + 28))
            let size = Int(data.uint32(cursor + 20))
            let start = localOffset + 30 + localNameLength + localExtraLength
            files[name] = data.subdata(in: start..<(start + size))
            cursor += 46 + nameLength + extraLength + commentLength
        }
        return Archive(files: files, modes: modes)
    }

    enum ZipError: Error { case invalid }
}

private extension Data {
    func uint16(_ offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func uint32(_ offset: Int) -> UInt32 {
        UInt32(self[offset]) | (UInt32(self[offset + 1]) << 8) | (UInt32(self[offset + 2]) << 16) | (UInt32(self[offset + 3]) << 24)
    }

    func lastIndex(ofSignature signature: UInt32) -> Int? {
        guard count >= 4 else { return nil }
        var index = count - 4
        while index >= 0 {
            if uint32(index) == signature { return index }
            index -= 1
        }
        return nil
    }
}
