import Foundation
import CryptoKit

struct ExportOptions: Sendable {
    var includeAnalysis = true
    var includeWrongbook = true
}

struct ExportInput: Sendable {
    let child: SchoolChild
    let papers: [PaperSnapshot]
    let contents: [PaperKey: PaperContent]
    let exams: [ExamGroup]
    let memberships: [ExamMembership]
    let analyses: [PaperKey: PaperAnalysis]
    let wrongbook: [String: WrongbookState]
    let syncState: PaperSyncState?
    let appVersion: String
    let exportedAt: Date
    let timeZone: TimeZone
    var options = ExportOptions()
}

struct ExportSummary: Sendable {
    let papers: Int
    let questions: Int
    let wrongEntries: Int
    let exams: Int
    let mediaRefs: Int
    let bytes: Int
}

struct ExportResult: Sendable {
    let zipURL: URL
    let fileName: String
    let size: Int
    let summary: ExportSummary
}

enum ExportError: LocalizedError {
    case noData

    var errorDescription: String? {
        switch self {
        case .noData: "当前孩子还没有可导出的成绩数据"
        }
    }
}

/// 全量导出：当前孩子的成绩/考试/错题/逐题/学校分析 + Markdown + CSV + JSONL + Excel + 图片引用，打包为 zip。
enum ExportBuilder {
    static let schemaVersion = "1.0"

    static func build(_ input: ExportInput, workingDirectory: URL? = nil) throws -> ExportResult {
        guard !input.papers.isEmpty else { throw ExportError.noData }
        let timeZone = input.timeZone
        let stamp = dateStamp(input.exportedAt, timeZone: timeZone)
        let alias = safeName(input.child.name.isEmpty ? "孩子" : input.child.name)
        let baseName = "xiaoxian-export-\(alias)-\(stamp)"

        let root = workingDirectory ?? FileManager.default.temporaryDirectory
        let stagingRoot = root.appendingPathComponent("xiaoxian-export-staging-\(UUID().uuidString)", isDirectory: true)
        let bundleURL = stagingRoot.appendingPathComponent(baseName, isDirectory: true)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stagingRoot) }

        let data = ExportData(input: input)
        let directories = ["data", "data/tables", "media", "xlsx", "02-exams", "03-subjects"]
        for directory in directories {
            try fileManager.createDirectory(at: bundleURL.appendingPathComponent(directory, isDirectory: true), withIntermediateDirectories: true)
        }

        try writeDataFiles(data, to: bundleURL)
        try ExportMarkdown.write(data, to: bundleURL)
        try writeMediaRefs(data, to: bundleURL)
        let toolsIncluded = copyTools(to: bundleURL)
        try writeManifest(data, toolsIncluded: toolsIncluded, to: bundleURL)
        try writePhotoREADME(data, to: bundleURL)
        try writeChecksums(at: bundleURL)

        let zipName = "\(baseName).zip"
        let zipURL = root.appendingPathComponent(zipName)
        try? fileManager.removeItem(at: zipURL)
        try zipBundle(at: bundleURL, rootName: baseName, to: zipURL)

        let attributes = try fileManager.attributesOfItem(atPath: zipURL.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let summary = data.summary
        return ExportResult(zipURL: zipURL, fileName: zipName, size: size,
                            summary: ExportSummary(papers: summary.papers, questions: summary.questions,
                                                   wrongEntries: summary.wrongEntries, exams: summary.exams,
                                                   mediaRefs: summary.mediaRefs, bytes: size))
    }

    // MARK: - 数据文件

    private static func writeDataFiles(_ data: ExportData, to bundleURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601

        try writeJSONL(data.childRecords, to: bundleURL.appendingPathComponent("data/children.jsonl"), encoder: encoder)
        try writeJSONL(data.paperRecords, to: bundleURL.appendingPathComponent("data/papers.jsonl"), encoder: encoder)
        try writeJSONL(data.contentRecords, to: bundleURL.appendingPathComponent("data/paper_contents.jsonl"), encoder: encoder)
        try writeJSONL(data.questionRecords, to: bundleURL.appendingPathComponent("data/questions.jsonl"), encoder: encoder)
        try writeJSONL(data.examRecords, to: bundleURL.appendingPathComponent("data/exams.jsonl"), encoder: encoder)
        try writeJSONL(data.examPaperRecords, to: bundleURL.appendingPathComponent("data/exam_papers.jsonl"), encoder: encoder)
        try writeJSONL(data.wrongbookRecords, to: bundleURL.appendingPathComponent("data/wrongbook.jsonl"), encoder: encoder)
        try writeJSONL(data.analysisRecords, to: bundleURL.appendingPathComponent("data/analyses.jsonl"), encoder: encoder)
        try writeJSONL(data.warnings, to: bundleURL.appendingPathComponent("data/warnings.jsonl"), encoder: encoder)
        if let syncState = data.input.syncState, let bytes = try? encoder.encode(syncState) {
            try bytes.write(to: bundleURL.appendingPathComponent("data/sync_state.json"), options: .atomic)
        }

        try ExportWorkbook.writeTables(data, to: bundleURL)
        try ExportWorkbook.writeWorkbook(data, to: bundleURL)
    }

    private static func writeJSONL<T: Encodable>(_ items: [T], to url: URL, encoder: JSONEncoder) throws {
        var output = ""
        for item in items {
            let data = try encoder.encode(item)
            output += String(decoding: data, as: UTF8.self) + "\n"
        }
        try Data(output.utf8).write(to: url, options: .atomic)
    }

    // MARK: - 媒体引用

    private static func writeMediaRefs(_ data: ExportData, to bundleURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var lines: [String] = []
        for ref in data.mediaRefs {
            let payload = try encoder.encode(ref)
            lines.append(String(decoding: payload, as: UTF8.self))
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8)
            .write(to: bundleURL.appendingPathComponent("media/refs.jsonl"), options: .atomic)
    }

    private static func writePhotoREADME(_ data: ExportData, to bundleURL: URL) throws {
        let text = """
        # 图片按需获取

        本导出包不包含原卷或题目图片，只提供引用（`refs.jsonl`）。图片体积大，且可能包含孩子手写姓名，默认不进包。

        在电脑上使用包内 CLI 取图：

        ```bash
        ./tools/xiaoxian-media/xiaoxian-media login --username 手机号
        ./tools/xiaoxian-media/xiaoxian-media list --bundle . --json
        ./tools/xiaoxian-media/xiaoxian-media fetch --bundle . --paper <paperKey> --pages all --json
        ```

        说明：
        - 登录由家长本人完成，验证码需要人工输入；凭据只保存在电脑本机（`~/.xiaoxian/session.json`）。
        - 学校图片地址是短期签名，CLI 每次现取现用，不会把签名写进导出包或日志。
        - 取到的图片保存在 `images/<childId>/<answerUID>/` 下，路径与“完整图片包”一致。
        - 图片含未成年人手写信息，请只在本机分析，不要外传。

        默认引用数：\(data.mediaRefs.count) 条（其中 \(data.mediaRefs.filter { $0.unavailable == true }.count) 条因学校已删除该卷而无法获取）。
        """
        try Data(text.utf8).write(to: bundleURL.appendingPathComponent("media/README.md"), options: .atomic)
    }

    // MARK: - manifest / checksums / zip

    private static func writeManifest(_ data: ExportData, toolsIncluded: Bool, to bundleURL: URL) throws {
        let manifest = ExportManifest(
            schemaVersion: schemaVersion,
            appVersion: data.input.appVersion,
            exportedAt: isoString(data.input.exportedAt, timeZone: data.input.timeZone),
            timezone: data.input.timeZone.identifier,
            scope: .init(children: [data.input.child.id], childName: data.input.child.name,
                         images: "references", toolsIncluded: toolsIncluded),
            counts: .init(children: 1, papers: data.papers.count, questions: data.questions.count,
                          wrongEntries: data.wrongbookRecords.count, exams: data.input.exams.count,
                          mediaRefs: data.mediaRefs.count, warnings: data.warnings.count),
            options: .init(includeAnalysis: data.input.options.includeAnalysis,
                           includeWrongbook: data.input.options.includeWrongbook,
                           includeImages: false),
            media: .init(mode: "references", expectedCount: data.mediaRefs.count,
                         unavailableCount: data.mediaRefs.filter { $0.unavailable == true }.count),
            xlsx: "xlsx/小闲成绩-\(safeName(data.input.child.name.isEmpty ? "孩子" : data.input.child.name))-\(dateStamp(data.input.exportedAt, timeZone: data.input.timeZone).prefix(8)).xlsx"
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(manifest)
        try bytes.write(to: bundleURL.appendingPathComponent("manifest.json"), options: .atomic)
    }

    private static func copyTools(to bundleURL: URL) -> Bool {
        let fileManager = FileManager.default
        let destination = bundleURL.appendingPathComponent("tools", isDirectory: true)
        let candidates = [
            Bundle.main.url(forResource: "tools", withExtension: nil),
            Bundle.main.resourceURL?.appendingPathComponent("tools")
        ]
        for candidate in candidates.compactMap({ $0 }) {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: candidate.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            guard (try? fileManager.copyItem(at: candidate, to: destination)) != nil else { continue }
            try? fileManager.setAttributes([.posixPermissions: 0o755],
                                           ofItemAtPath: destination.appendingPathComponent("xiaoxian-media/xiaoxian-media").path)
            return true
        }
        return false
    }

    private static func writeChecksums(at bundleURL: URL) throws {
        let fileManager = FileManager.default
        var lines: [String] = []
        guard let enumerator = fileManager.enumerator(at: bundleURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return }
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let relative = fileURL.path.replacingOccurrences(of: bundleURL.path + "/", with: "")
            guard relative != "checksums.sha256" else { continue }
            let data = try Data(contentsOf: fileURL)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            lines.append("\(digest)  \(relative)")
        }
        try Data((lines.sorted().joined(separator: "\n") + "\n").utf8)
            .write(to: bundleURL.appendingPathComponent("checksums.sha256"), options: .atomic)
    }

    private static func zipBundle(at bundleURL: URL, rootName: String, to zipURL: URL) throws {
        let fileManager = FileManager.default
        var archive = ZIPWriter()
        guard let enumerator = fileManager.enumerator(at: bundleURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return }
        var files: [URL] = []
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
            if values?.isRegularFile == true { files.append(fileURL) }
        }
        for fileURL in files.sorted(by: { $0.path < $1.path }) {
            let relative = fileURL.path.replacingOccurrences(of: bundleURL.path + "/", with: "")
            let isTool = relative.hasPrefix("tools/")
            let executable = isTool && (relative.hasSuffix("/xiaoxian-media") || relative.hasSuffix(".sh") || relative.hasSuffix(".command"))
            archive.addFile("\(rootName)/\(relative)", data: try Data(contentsOf: fileURL), executable: executable)
        }
        try archive.data().write(to: zipURL, options: .atomic)
    }

    // MARK: - 工具

    static func isoString(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func dateStamp(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return formatter.string(from: date)
    }

    static func dayString(_ date: Date?, timeZone: TimeZone) -> String {
        guard let date else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func safeName(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:\n\r\t")
        let cleaned = value.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "孩子" : String(cleaned.prefix(24))
    }

    static func subjectName(_ id: Int) -> String {
        [1: "语文", 2: "数学", 3: "英语", 4: "物理", 5: "化学", 6: "生物", 7: "政治", 8: "历史", 9: "地理"][id] ?? "科目 \(id)"
    }
}

// MARK: - manifest

struct ExportManifest: Encodable {
    struct Scope: Encodable {
        let children: [String]
        let childName: String
        let images: String
        let toolsIncluded: Bool
    }
    struct Counts: Encodable {
        let children: Int
        let papers: Int
        let questions: Int
        let wrongEntries: Int
        let exams: Int
        let mediaRefs: Int
        /// 数据自检提示条数（见 data/warnings.jsonl）。
        let warnings: Int
    }
    struct Options: Encodable {
        let includeAnalysis: Bool
        let includeWrongbook: Bool
        let includeImages: Bool
    }
    struct Media: Encodable {
        let mode: String
        let expectedCount: Int
        /// 其中学校已删除、无法获取的引用数；实际可取 = expectedCount - unavailableCount。
        let unavailableCount: Int
    }
    let schemaVersion: String
    let appVersion: String
    let exportedAt: String
    let timezone: String
    let scope: Scope
    let counts: Counts
    let options: Options
    let media: Media
    let xlsx: String
}

// MARK: - 图片引用

struct MediaRef: Encodable {
    let refId: String
    let kind: String
    let paperKey: String
    let childId: String
    let answerUID: String
    let page: Int?
    let questionNumber: String?
    let expected: String
    let source: Source
    /// 学校列表里已没有这张卷时为 true：CLI 会跳过，不发请求。
    var unavailable: Bool? = nil

    struct Source: Encodable {
        let api: String
        let params: [String: String]
    }
}
