import Foundation

/// xlsx 单元格取值。导出的行模型只区分这四种，足够成绩表使用。
enum XLSXValue: Equatable {
    case text(String)
    case integer(Int)
    case decimal(Double)
    case blank
}

/// 一个工作表。
struct XLSXSheet {
    /// 工作表名。写入时会过滤 Excel 非法字符、去重，并截断到 31 个字符。
    let name: String
    var rows: [[XLSXValue]]
    /// 列宽（按字符计）。0 或未提供时该列不写宽度，使用 Excel 默认列宽。
    var columnWidths: [Double]
    /// 冻结首行。
    var freezeHeader: Bool
    /// 首行加自动筛选。
    var autoFilter: Bool
    /// 首行使用表头样式（深绿底白字）。
    var headerFill: Bool

    init(
        name: String,
        rows: [[XLSXValue]],
        columnWidths: [Double] = [],
        freezeHeader: Bool = true,
        autoFilter: Bool = true,
        headerFill: Bool = true
    ) {
        self.name = name
        self.rows = rows
        self.columnWidths = columnWidths
        self.freezeHeader = freezeHeader
        self.autoFilter = autoFilter
        self.headerFill = headerFill
    }
}

/// 一个工作簿（对应一个 xlsx 文件）。
struct XLSXWorkbook {
    var sheets: [XLSXSheet]
    /// 文档属性里的作者。
    var creator: String

    init(sheets: [XLSXSheet], creator: String = "小闲") {
        self.sheets = sheets
        self.creator = creator
    }
}

/// 最小 xlsx 写入器：Office Open XML + ZIP（ZIPWriter），不依赖第三方库，iOS 可用。
///
/// 支持：inlineStr 中文文本、整数、一位小数、表头样式（深绿底白字加粗）、冻结首行、
/// 自动筛选、列宽。不支持：图片、公式、图表、合并单元格、条件格式。
///
/// 输出内容完全由输入决定（不写时间戳和随机数），各 XML 部件字节稳定；
/// ZIP 容器的时间戳由 ZIPWriter 取当前时间，包字节可能因此变化。
enum XLSXWriter {
    /// cellXfs 下标，与 stylesXML 里 cellXfs 的顺序一一对应。
    private enum Style {
        static let normal = 0
        static let header = 1
        static let integer = 2
        static let decimal = 3
    }

    /// Excel 单元格文本上限（UTF-16 单元）。
    private static let maxTextLength = 32_767
    /// Excel 每个 sheet 的行上限。
    private static let maxRowCount = 1_048_576
    /// Excel 每个 sheet 的列上限。
    private static let maxColumnCount = 16_384
    /// Excel 工作表名上限（UTF-16 单元）。
    private static let maxSheetNameLength = 31

    static func data(for workbook: XLSXWorkbook) throws -> Data {
        let sheets = preparedSheets(workbook.sheets)
        for sheet in sheets {
            let rowCount = sheet.content.rows.count
            let columnCount = sheet.content.rows.map(\.count).max() ?? 0
            guard rowCount <= maxRowCount else { throw XLSXWriterError.tooManyRows }
            guard columnCount <= maxColumnCount else { throw XLSXWriterError.tooManyColumns }
        }

        var zip = ZIPWriter()
        zip.addFile("[Content_Types].xml", text: contentTypesXML(sheets: sheets))
        zip.addFile("_rels/.rels", text: rootRelationshipsXML)
        zip.addFile("docProps/core.xml", text: corePropertiesXML(creator: workbook.creator))
        zip.addFile("docProps/app.xml", text: appPropertiesXML)
        zip.addFile("xl/workbook.xml", text: workbookXML(sheets: sheets))
        zip.addFile("xl/_rels/workbook.xml.rels", text: workbookRelationshipsXML(sheetCount: sheets.count))
        zip.addFile("xl/styles.xml", text: stylesXML)
        for (index, sheet) in sheets.enumerated() {
            zip.addFile("xl/worksheets/sheet\(index + 1).xml", text: worksheetXML(sheet, isFirstSheet: index == 0))
        }
        return zip.data()
    }
}

/// xlsx 写入失败的原因。
enum XLSXWriterError: Error {
    /// 行数超过 Excel 上限（1,048,576）。
    case tooManyRows
    /// 列数超过 Excel 上限（16,384）。
    case tooManyColumns
}

// MARK: - 工作表预处理

private extension XLSXWriter {
    /// 已经过滤/去重后的工作表。
    struct PreparedSheet {
        let name: String
        let content: XLSXSheet
    }

    /// 至少产出一个 sheet，避免生成 Excel 打不开的空工作簿。
    static func preparedSheets(_ sheets: [XLSXSheet]) -> [PreparedSheet] {
        let source = sheets.isEmpty ? [XLSXSheet(name: "Sheet1", rows: [])] : sheets
        var usedNames: Set<String> = []
        usedNames.reserveCapacity(source.count)
        var prepared: [PreparedSheet] = []
        prepared.reserveCapacity(source.count)
        for (index, sheet) in source.enumerated() {
            let base = cleanSheetName(sheet.name, fallback: "Sheet\(index + 1)")
            prepared.append(PreparedSheet(name: uniqueSheetName(base, used: &usedNames), content: sheet))
        }
        return prepared
    }

    /// Excel 不允许 sheet 名包含 : \ / ? * [ ]，首尾也不能是空白或单引号。
    static func cleanSheetName(_ rawName: String, fallback: String) -> String {
        let invalidCharacters: Set<Character> = [":", "\\", "/", "?", "*", "[", "]"]
        var name = ""
        name.reserveCapacity(rawName.count)
        for character in rawName where !invalidCharacters.contains(character) {
            name.append(character)
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
        name = truncated(name, limit: maxSheetNameLength)
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? fallback : name
    }

    /// 工作表名去重（Excel 不区分大小写），重名时追加 " (2)"、" (3)"。
    static func uniqueSheetName(_ baseName: String, used: inout Set<String>) -> String {
        var name = baseName
        var counter = 2
        while used.contains(name.lowercased()) {
            let suffix = " (\(counter))"
            name = truncated(baseName, limit: maxSheetNameLength - suffix.utf16.count) + suffix
            counter += 1
        }
        used.insert(name.lowercased())
        return name
    }

    /// 按 UTF-16 单元截断，避免代理对被切断。
    static func truncated(_ value: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        guard value.utf16.count > limit else { return value }
        var result = ""
        var length = 0
        for character in value {
            let characterLength = character.utf16.count
            if length + characterLength > limit { break }
            result.append(character)
            length += characterLength
        }
        return result
    }
}

// MARK: - 包结构

private extension XLSXWriter {
    static let xmlDeclaration = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#

    /// 拼成一个完整 XML 文档（不含末尾换行）。
    static func document(_ lines: [String]) -> String {
        ([xmlDeclaration] + lines).joined(separator: "\n")
    }

    static func contentTypesXML(sheets: [PreparedSheet]) -> String {
        var lines: [String] = [
            #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">"#,
            #"<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>"#,
            #"<Default Extension="xml" ContentType="application/xml"/>"#,
            #"<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>"#,
            #"<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>"#,
            #"<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>"#,
            #"<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>"#
        ]
        for index in 1...sheets.count {
            lines.append(#"<Override PartName="/xl/worksheets/sheet\#(index).xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>"#)
        }
        lines.append("</Types>")
        return document(lines)
    }

    static let rootRelationshipsXML = document([
        #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#,
        #"<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>"#,
        #"<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>"#,
        #"<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>"#,
        "</Relationships>"
    ])

    /// 只写作者，不写创建/修改时间，保证输出确定性。
    static func corePropertiesXML(creator: String) -> String {
        let author = creator.isEmpty ? "小闲" : creator
        return document([
            #"<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">"#,
            "<dc:creator>\(escapedXML(author))</dc:creator>",
            "<cp:lastModifiedBy>\(escapedXML(author))</cp:lastModifiedBy>",
            "</cp:coreProperties>"
        ])
    }

    static let appPropertiesXML = document([
        #"<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">"#,
        "<Application>小闲</Application>",
        "<AppVersion>1.0</AppVersion>",
        "</Properties>"
    ])

    static func workbookXML(sheets: [PreparedSheet]) -> String {
        var lines: [String] = [
            #"<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">"#,
            #"<bookViews><workbookView activeTab="0"/></bookViews>"#,
            "<sheets>"
        ]
        for (index, sheet) in sheets.enumerated() {
            lines.append(#"<sheet name="\#(escapedXML(sheet.name))" sheetId="\#(index + 1)" r:id="rId\#(index + 1)"/>"#)
        }
        lines.append("</sheets>")
        lines.append(#"<calcPr calcId="191029"/>"#)
        lines.append("</workbook>")
        return document(lines)
    }

    static func workbookRelationshipsXML(sheetCount: Int) -> String {
        var lines: [String] = [
            #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#
        ]
        for index in 1...sheetCount {
            lines.append(#"<Relationship Id="rId\#(index)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet\#(index).xml"/>"#)
        }
        lines.append(#"<Relationship Id="rId\#(sheetCount + 1)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>"#)
        lines.append("</Relationships>")
        return document(lines)
    }

    static let stylesXML = document([
        #"<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">"#,
        #"<numFmts count="1"><numFmt numFmtId="164" formatCode="0.0"/></numFmts>"#,
        #"<fonts count="2">"#,
        #"<font><sz val="11"/><color rgb="FF1F2A28"/><name val="Calibri"/><family val="2"/></font>"#,
        #"<font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/><family val="2"/></font>"#,
        "</fonts>",
        #"<fills count="3">"#,
        #"<fill><patternFill patternType="none"/></fill>"#,
        #"<fill><patternFill patternType="gray125"/></fill>"#,
        #"<fill><patternFill patternType="solid"><fgColor rgb="FF203632"/><bgColor indexed="64"/></patternFill></fill>"#,
        "</fills>",
        #"<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>"#,
        #"<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>"#,
        #"<cellXfs count="4">"#,
        #"<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>"#,
        #"<xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf>"#,
        #"<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="0"/>"#,
        #"<xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>"#,
        "</cellXfs>",
        #"<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>"#,
        #"<dxfs count="0"/>"#,
        #"<tableStyles count="0" defaultTableStyle="TableStyleMedium2" defaultPivotStyle="PivotStyleLight16"/>"#,
        "</styleSheet>"
    ])
}

// MARK: - 工作表

private extension XLSXWriter {
    static func worksheetXML(_ prepared: PreparedSheet, isFirstSheet: Bool) -> String {
        let sheet = prepared.content
        let rows = sheet.rows
        let rowCount = rows.count
        let columnCount = rows.map(\.count).max() ?? 0
        let dimension = dimensionReference(rowCount: rowCount, columnCount: columnCount)
        let tabSelected = isFirstSheet ? #" tabSelected="1""# : ""

        var lines: [String] = [
            #"<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">"#,
            #"<dimension ref="\#(dimension)"/>"#
        ]

        // 冻结首行：pane 切出 bottomLeft 区域，topLeftCell 指向冻结线右下第一个单元格。
        if sheet.freezeHeader {
            lines.append(#"<sheetViews><sheetView\#(tabSelected) workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A2" sqref="A2"/></sheetView></sheetViews>"#)
        } else {
            lines.append(#"<sheetViews><sheetView\#(tabSelected) workbookViewId="0"/></sheetViews>"#)
        }

        lines.append(#"<sheetFormatPr defaultRowHeight="18"/>"#)
        lines.append(contentsOf: columnsXML(sheet))
        lines.append("<sheetData>")
        for (rowIndex, row) in rows.enumerated() {
            let rowNumber = rowIndex + 1
            let isHeader = rowIndex == 0 && sheet.headerFill
            var rowAttributes = #" r="\#(rowNumber)""#
            if isHeader { rowAttributes += #" ht="20" customHeight="1""# }
            var cells: [String] = []
            cells.reserveCapacity(row.count)
            for (columnIndex, value) in row.enumerated() {
                let reference = "\(columnName(columnIndex + 1))\(rowNumber)"
                cells.append(cellXML(value, reference: reference, isHeader: isHeader))
            }
            lines.append("<row\(rowAttributes)>\(cells.joined())</row>")
        }
        lines.append("</sheetData>")

        if sheet.autoFilter, rowCount > 0, columnCount > 0 {
            lines.append(#"<autoFilter ref="A1:\#(columnName(columnCount))\#(rowCount)"/>"#)
        }
        lines.append(#"<pageMargins left="0.7" right="0.7" top="0.75" bottom="0.75" header="0.3" footer="0.3"/>"#)
        lines.append("</worksheet>")
        return document(lines)
    }

    static func columnsXML(_ sheet: XLSXSheet) -> [String] {
        var columns: [String] = []
        for (index, width) in sheet.columnWidths.enumerated() where width > 0 {
            let clamped = min(max(width, 1), 255)
            let column = index + 1
            columns.append(#"<col min="\#(column)" max="\#(column)" width="\#(widthText(clamped))" customWidth="1"/>"#)
        }
        guard !columns.isEmpty else { return [] }
        return ["<cols>"] + columns + ["</cols>"]
    }

    static func cellXML(_ value: XLSXValue, reference: String, isHeader: Bool) -> String {
        switch value {
        case .text(let text):
            return textCellXML(text, reference: reference, style: isHeader ? Style.header : nil)
        case .integer(let number):
            return numberCellXML(String(number), reference: reference, style: isHeader ? Style.header : Style.integer)
        case .decimal(let number):
            guard let text = decimalText(number) else {
                return blankCellXML(reference: reference, style: isHeader ? Style.header : nil)
            }
            return numberCellXML(text, reference: reference, style: isHeader ? Style.header : Style.decimal)
        case .blank:
            // 空值写空单元格；表头行仍套用底色，避免表头中间断色。
            return blankCellXML(reference: reference, style: isHeader ? Style.header : nil)
        }
    }

    static func textCellXML(_ text: String, reference: String, style: Int?) -> String {
        let escaped = escapedXML(truncated(text, limit: maxTextLength))
        return #"<c r="\#(reference)"\#(styleAttribute(style)) t="inlineStr"><is><t xml:space="preserve">\#(escaped)</t></is></c>"#
    }

    static func numberCellXML(_ text: String, reference: String, style: Int?) -> String {
        return #"<c r="\#(reference)"\#(styleAttribute(style))><v>\#(text)</v></c>"#
    }

    static func blankCellXML(reference: String, style: Int?) -> String {
        return #"<c r="\#(reference)"\#(styleAttribute(style))/>"#
    }

    static func styleAttribute(_ style: Int?) -> String {
        guard let style else { return "" }
        return #" s="\#(style)""#
    }

    /// 小数用最短往返表示，不引入区域设置的小数点差异。
    static func decimalText(_ value: Double) -> String? {
        guard value.isFinite else { return nil }
        return String(value)
    }

    /// 列宽是 xsd:double，整数宽度去掉多余的 ".0" 更好读。
    static func widthText(_ value: Double) -> String {
        if value == value.rounded(), abs(value) <= 1e15 {
            return String(Int64(value.rounded()))
        }
        return String(value)
    }

    static func dimensionReference(rowCount: Int, columnCount: Int) -> String {
        guard rowCount > 0, columnCount > 0 else { return "A1" }
        return "A1:\(columnName(columnCount))\(rowCount)"
    }

    /// 1 -> A，26 -> Z，27 -> AA。
    static func columnName(_ index: Int) -> String {
        var value = index
        var name = ""
        while value > 0 {
            let remainder = (value - 1) % 26
            name = String(UnicodeScalar(65 + remainder)!) + name
            value = (value - 1) / 26
        }
        return name.isEmpty ? "A" : name
    }
}

// MARK: - XML 转义

private extension XLSXWriter {
    /// 转义 XML 特殊字符，并丢掉 XML 1.0 不允许的控制字符。
    static func escapedXML(_ value: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(value.utf16.count)
        for scalar in value.unicodeScalars {
            switch scalar {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            case "'": escaped += "&apos;"
            default:
                // tab / LF / CR 在 XML 里合法，其余 C0 控制字符属于非法字符。
                if scalar.value < 0x20 {
                    if scalar.value == 0x09 || scalar.value == 0x0A || scalar.value == 0x0D {
                        escaped.append(contentsOf: String(scalar))
                    }
                } else if scalar.value == 0xFFFE || scalar.value == 0xFFFF {
                    continue
                } else {
                    escaped.append(contentsOf: String(scalar))
                }
            }
        }
        return escaped
    }
}