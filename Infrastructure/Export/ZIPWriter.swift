import Foundation

/// 最小 ZIP 写入器：只使用 store（不压缩）方式，足够打包导出包和 xlsx。
/// - 支持目录条目、UTF-8 文件名、CRC32；
/// - 不依赖第三方库，适合 iOS。
struct ZIPWriter {
    struct Entry {
        let path: String
        let data: Data
        let isDirectory: Bool
        let isExecutable: Bool
    }

    private var entries: [Entry] = []

    mutating func addFile(_ path: String, data: Data, executable: Bool = false) {
        entries.append(Entry(path: normalized(path), data: data, isDirectory: false, isExecutable: executable))
    }

    mutating func addFile(_ path: String, text: String, executable: Bool = false) {
        addFile(path, data: Data(text.utf8), executable: executable)
    }

    mutating func addDirectory(_ path: String) {
        entries.append(Entry(path: normalized(path) + "/", data: Data(), isDirectory: true, isExecutable: false))
    }

    /// 生成 ZIP 数据。条目按路径排序，保证同样内容得到同样的包。
    func data() -> Data {
        let sorted = entries.sorted { $0.path < $1.path }
        var output = Data()
        var central = Data()
        var offset: UInt32 = 0
        let (time, date) = zipDateTime(Date())

        for entry in sorted {
            let nameData = Data(entry.path.utf8)
            let crc = CRC32.checksum(entry.data)
            let size = UInt32(entry.data.count)
            let flags: UInt16 = 0x0800 // UTF-8 文件名
            let method: UInt16 = 0
            // external attributes 高 16 位写 Unix mode，解压后可保留脚本可执行位。
            let unixMode: UInt32 = entry.isDirectory ? 0o040755 : (entry.isExecutable ? 0o100755 : 0o100644)
            let externalAttributes: UInt32 = (unixMode << 16) | (entry.isDirectory ? 0x10 : 0)

            // local file header
            var local = Data()
            local.appendUInt32(0x0403_4b50)
            local.appendUInt16(20)          // version needed
            local.appendUInt16(flags)
            local.appendUInt16(method)
            local.appendUInt16(time)
            local.appendUInt16(date)
            local.appendUInt32(crc)
            local.appendUInt32(size)        // compressed size
            local.appendUInt32(size)        // uncompressed size
            local.appendUInt16(UInt16(nameData.count))
            local.appendUInt16(0)           // extra length
            local.append(nameData)
            if !entry.isDirectory { local.append(entry.data) }

            central.appendUInt32(0x0201_4b50)
            central.appendUInt16(0x0314)    // version made by: Unix, 2.0
            central.appendUInt16(20)        // version needed
            central.appendUInt16(flags)
            central.appendUInt16(method)
            central.appendUInt16(time)
            central.appendUInt16(date)
            central.appendUInt32(crc)
            central.appendUInt32(size)
            central.appendUInt32(size)
            central.appendUInt16(UInt16(nameData.count))
            central.appendUInt16(0)         // extra
            central.appendUInt16(0)         // comment
            central.appendUInt16(0)         // disk number
            central.appendUInt16(0)         // internal attributes
            central.appendUInt32(externalAttributes)
            central.appendUInt32(offset)
            central.append(nameData)

            output.append(local)
            offset += UInt32(local.count)
        }

        let centralOffset = offset
        output.append(central)
        var end = Data()
        end.appendUInt32(0x0605_4b50)
        end.appendUInt16(0)
        end.appendUInt16(0)
        let count = UInt16(sorted.count)
        end.appendUInt16(count)
        end.appendUInt16(count)
        end.appendUInt32(UInt32(central.count))
        end.appendUInt32(centralOffset)
        end.appendUInt16(0)
        output.append(end)
        return output
    }

    private func normalized(_ path: String) -> String {
        var value = path
        while value.hasPrefix("/") { value.removeFirst() }
        while value.hasPrefix("./") { value.removeFirst(2) }
        return value
    }

    private func zipDateTime(_ date: Date) -> (UInt16, UInt16) {
        let calendar = Calendar(identifier: .gregorian)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(2107, parts.year ?? 2026))
        let month = max(1, min(12, parts.month ?? 1))
        let day = max(1, min(31, parts.day ?? 1))
        let hour = max(0, min(23, parts.hour ?? 0))
        let minute = max(0, min(59, parts.minute ?? 0))
        let second = max(0, min(59, parts.second ?? 0))
        let time = UInt16((hour << 11) | (minute << 5) | (second / 2))
        let date = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (time, date)
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) == 1 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
