import Foundation

/// A local mapping keeps the legacy SQLite/WAL and image paths intact.
struct AccountDataLocations {
    let base: URL
    private struct RecoveryMapping: Codable {
        let scope: String
        let folder: String
    }
    private var recoveryFile: URL { base.appending(path: "recovered-account.json") }
    private func recovery() throws -> RecoveryMapping? {
        guard FileManager.default.fileExists(atPath: recoveryFile.path) else { return nil }
        let mapping = try JSONDecoder().decode(RecoveryMapping.self, from: Data(contentsOf: recoveryFile))
        guard mapping.folder.hasPrefix("recovered-"), UUID(uuidString: String(mapping.folder.dropFirst(10))) != nil else { throw DatabaseError.query }
        return mapping
    }
    private var ownerFile: URL { base.appending(path: "legacy-account-owner.json") }

    func folder(scope: String?) throws -> URL {
        guard let scope else { return base }
        if let recovered = try recovery(), recovered.scope == scope {
            let folder = base.appending(path: recovered.folder)
            guard FileManager.default.fileExists(atPath: folder.appending(path: "papers.sqlite").path) else { throw DatabaseError.open }
            return folder
        }
        if let owner = try owner(), owner == scope { return base }
        return base.appending(path: "accounts").appending(path: safe(scope))
    }

    func claimLegacy(scope: String, verifiedChildIDs: Set<String>, confirmedByOwner: Bool = false) throws -> Bool {
        guard confirmedByOwner else { return false }
        let existingOwner = try owner()
        if let existingOwner, existingOwner != scope { return false }
        let recovered = try recovery()
        if let recovered, recovered.scope != scope { return false }
        let databaseURL = base.appending(path: "papers.sqlite")
        guard FileManager.default.fileExists(atPath: databaseURL.path), !verifiedChildIDs.isEmpty else { return false }
        let repository = try SQLitePaperRepository(database: Database(url: databaseURL))
        let legacyIDs = Set(try repository.cachedChildren().map(\.id))
        guard !legacyIDs.isEmpty, legacyIDs == verifiedChildIDs else { return false }
        if existingOwner == scope || recovered?.scope == scope { return true }
        let scopedURL = base.appending(path: "accounts").appending(path: safe(scope)).appending(path: "papers.sqlite")
        if FileManager.default.fileExists(atPath: scopedURL.path) {
            let destination = base.appending(path: "recovered-" + UUID().uuidString)
            try RecoveredAccountBuilder().build(current: scopedURL.deletingLastPathComponent(), legacy: base,
                destination: destination, childIDs: verifiedChildIDs)
            do {
                let mapping = RecoveryMapping(scope: scope, folder: destination.lastPathComponent)
                try JSONEncoder().encode(mapping).write(to: recoveryFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {
                try? FileManager.default.removeItem(at: destination)
                throw error
            }
            return true
        }
        try JSONEncoder().encode(scope).write(to: ownerFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
    }

    private func owner() throws -> String? {
        guard FileManager.default.fileExists(atPath: ownerFile.path) else { return nil }
        return try JSONDecoder().decode(String.self, from: Data(contentsOf: ownerFile))
    }

    private func safe(_ value: String) -> String {
        // Scope is a username digest in production. Encoding also prevents path traversal in callers.
        value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } && !value.isEmpty
            ? value : Data(value.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
    }
}

