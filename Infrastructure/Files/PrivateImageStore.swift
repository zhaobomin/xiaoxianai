import Foundation
import ImageIO

struct PrivateImageStore: PaperImageStoring {
    let root: URL

    init(root: URL, createIfMissing: Bool = true) throws {
        self.root = root
        guard createIfMissing else { return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try (root as NSURL).setResourceValue(URLFileProtection.completeUntilFirstUserAuthentication, forKey: .fileProtectionKey)
    }

    func save(_ data: Data, childID: String, answerUID: String, page: Int) throws -> URL {
        guard !data.isEmpty, page > 0,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { throw ImageStoreError.invalid }
        let directory = directoryFor(childID: childID, answerUID: answerUID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appending(path: "page-\(page).bin")
        let temporary = directory.appending(path: UUID().uuidString + ".tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary, options: .atomic)
        try (temporary as NSURL).setResourceValue(URLFileProtection.completeUntilFirstUserAuthentication, forKey: .fileProtectionKey)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        return destination
    }

    func read(childID: String, answerUID: String, page: Int) throws -> Data? {
        guard page > 0 else { return nil }
        let url = directoryFor(childID: childID, answerUID: answerUID).appending(path: "page-\(page).bin")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    func pages(childID: String, answerUID: String) throws -> [Int] {
        let directory = directoryFor(childID: childID, answerUID: answerUID)
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: directory.path).compactMap { name in
            guard name.hasPrefix("page-"), name.hasSuffix(".bin") else { return nil }
            return Int(name.dropFirst(5).dropLast(4))
        }.sorted()
    }

    func clear(childID: String, answerUID: String) throws {
        let directory = directoryFor(childID: childID, answerUID: answerUID)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    /// Called only by the serialized downloader before starting another version of this paper.
    func removeUncommittedVersions(childID: String, answerUID: String, keeping storageID: String?, keepingQuestions questionStorageID: String?) throws {
        let childDirectory = root.appending(path: safe(childID))
        guard FileManager.default.fileExists(atPath: childDirectory.path) else { return }
        let versionPrefix = answerUID + "-v-"
        let questionPrefix = answerUID + "-questions-"
        for name in try FileManager.default.contentsOfDirectory(atPath: childDirectory.path) {
            let encoded = name.replacingOccurrences(of: "_", with: "/").replacingOccurrences(of: "-", with: "+")
            guard let data = Data(base64Encoded: encoded), let id = String(data: data, encoding: .utf8) else { continue }
            let keepID: String?
            let prefix: String
            if id.hasPrefix(versionPrefix) {
                prefix = versionPrefix; keepID = storageID
            } else if id.hasPrefix(questionPrefix) {
                prefix = questionPrefix; keepID = questionStorageID
            } else {
                continue
            }
            guard id != keepID else { continue }
            // Version suffixes are UUIDs; a similarly prefixed school ID is not a version.
            guard UUID(uuidString: String(id.dropFirst(prefix.count))) != nil else { continue }
            try FileManager.default.removeItem(at: childDirectory.appending(path: name))
        }
    }

    func remove(childID: String, answerUID: String, page: Int) throws {
        guard page > 0 else { return }
        let url = directoryFor(childID: childID, answerUID: answerUID).appending(path: "page-\(page).bin")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    func size() throws -> Int64 {
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey])
        var bytes: Int64 = 0
        while let url = enumerator?.nextObject() as? URL {
            bytes += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return bytes
    }

    private func directoryFor(childID: String, answerUID: String) -> URL {
        root.appending(path: safe(childID)).appending(path: safe(answerUID))
    }

    private func safe(_ value: String) -> String {
        Data(value.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
    }
}

