import Foundation

/// 上游 `solution_urls` / `question_paths` / `answer_paths` 里的单个资源。
/// 实测同一字段既可能是字符串，也可能是对象；对象里的地址键在网页端与抓包中见过
/// `url`、`src`、`path` 三种，解析时都认。
struct QuestionResource: Decodable, Equatable {
    let url: String?
    let format: String?

    init(url: String?, format: String?) {
        self.url = url
        self.format = format
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            self.init(url: string, format: nil)
            return
        }
        let object = try container.decode([String: QuestionValue].self)
        self.init(url: object["url"]?.text ?? object["src"]?.text ?? object["path"]?.text,
                  format: object["format"]?.text ?? object["ext"]?.text)
    }

    /// 解析图只展示位图。用黑名单而不是白名单：上游 format 的取值没有完整实测，
/// 白名单（只认 png/jpg）遇到 webp/gif/中文描述时会把整题解析图静默丢掉。
    /// 只排除明确不是位图的文档/网页格式；没有 format 时交给下载阶段按能否解码过滤。
    var isRasterImage: Bool {
        guard let format, !format.isEmpty else { return true }
        let value = format.lowercased()
        let documentMarkers = ["html", "doc", "pdf", "text", "json", "xml", "zip"]
        return !documentMarkers.contains { value.contains($0) }
    }
}

enum QuestionResourceMatcher {
    /// `question_number` 实测可能是 "1.6"、`["5.4.1","5.4.2"]`（JSON 数组字符串）或逗号分隔列表。
    static func numbers(_ rawValues: String...) -> Set<String> {
        var result = Set<String>()
        for raw in rawValues {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            result.insert(value)
            if value.hasPrefix("["), let data = value.data(using: .utf8),
               let list = try? JSONDecoder().decode([String].self, from: data) {
                result.formUnion(list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            }
            if value.contains(","), !value.hasPrefix("[") {
                result.formUnion(value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            }
        }
        return result
    }

    /// 网页端按 `solution_urls[题号]` 取解析图；App 之前把所有 key 的图片摊平，
    /// 合并题（如 `["5.4.1","5.4.2"]`）会把其他小题的解析图也塞进同一题。
    /// 这里只取属于本题的 key；仅在响应确实只有单个 key 时才整包使用。
    static func solutions(_ solutions: [String: [QuestionResource]]?, for numbers: Set<String>) -> [QuestionResource] {
        guard let solutions, !solutions.isEmpty else { return [] }
        let exact = solutions.keys.filter(numbers.contains).sorted()
        if !exact.isEmpty { return exact.flatMap { solutions[$0] ?? [] } }
        // 只有一个 key 时也不能无条件采用：题号 "1.10" 不能挂上唯一 key "1.1" 的解析图。
        if solutions.count == 1, let only = solutions.first, isRelated(only.key, to: numbers) {
            return only.value
        }
        let children = solutions.keys.filter { key in
            numbers.contains { !$0.isEmpty && key.hasPrefix($0 + ".") }
        }.sorted()
        if !children.isEmpty { return children.flatMap { solutions[$0] ?? [] } }
        return []
    }

    /// 题号之间是否属于同一题（同一题号，或父子题号关系）。
    private static func isRelated(_ key: String, to numbers: Set<String>) -> Bool {
        numbers.contains { number in
            guard !number.isEmpty else { return false }
            return key == number || key.hasPrefix(number + ".") || number.hasPrefix(key + ".")
        }
    }
}

/// 学校字段的类型不固定（字符串 / 数字 / 布尔 / 数组 / 对象），解析一律容忍缺失。
indirect enum QuestionValue: Decodable {
    case string(String)
    case number(Decimal)
    case bool(Bool)
    case array([QuestionValue])
    case object([String: QuestionValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Decimal.self) { self = .number(value) }
        else if let value = try? container.decode([QuestionValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: QuestionValue].self)) }
    }

    var markingSummary: String? {
        guard case .object(let fields) = self else { return text }
        var lines: [String] = []
        if let score = fields["score"]?.text, let full = fields["full_marks"]?.text { lines.append("批阅得分 \(score) / \(full)") }
        if case .array(let markers) = fields["marker"] {
            for (index, marker) in markers.enumerated() {
                if case .object(let values) = marker, let score = values["score"]?.text { lines.append("第 \(index + 1) 次批阅：\(score) 分") }
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    var text: String? {
        switch self {
        case .string(let value): return value
        case .number(let value): return value.description
        case .bool(let value): return value ? "是" : "否"
        case .array(let values): return values.compactMap(\.text).joined(separator: " · ")
        case .object: return nil // 未核实的批阅结构不能当 JSON 直接展示。
        case .null: return nil
        }
    }
}