import Foundation
import SQLite3

/// Builds a new recovery directory; neither source directory is changed.
/// The caller commits its account mapping only after this operation succeeds.
struct RecoveredAccountBuilder {
    func build(current: URL, legacy: URL, destination: URL, childIDs: Set<String>) throws {
        guard !FileManager.default.fileExists(atPath: destination.path), !childIDs.isEmpty else { throw DatabaseError.query }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: destination) } }
        let targetURL = destination.appending(path: "papers.sqlite")
        let target = try Database(url: targetURL)
        let currentURL = current.appending(path: "papers.sqlite")
        if FileManager.default.fileExists(atPath: currentURL.path) {
            try copyDatabase(from: currentURL, to: target)
        }
        let papers = try SQLitePaperRepository(database: target)
        let exams = try SQLiteExamRepository(database: target)
        let content = try SQLitePaperContentRepository(database: target)
        try validateChildren(in: target, allowed: childIDs)
        let images = try PrivateImageStore(root: destination.appending(path: "paper-images"))
        // Migrate a temporary snapshot, never the original legacy schema.
        let legacySnapshot = destination.appending(path: "legacy-snapshot.sqlite")
        defer {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: legacySnapshot.path + suffix)
            }
        }
        let old = try Database(url: legacySnapshot)
        try copyDatabase(from: legacy.appending(path: "papers.sqlite"), to: old)
        let oldPapers = try SQLitePaperRepository(database: old)
        let oldExams = try SQLiteExamRepository(database: old)
        let oldContent = try SQLitePaperContentRepository(database: old)
        guard Set(try oldPapers.cachedChildren().map(\.id)) == childIDs else { throw DatabaseError.query }
        try validateChildren(in: old, allowed: childIDs)
        let oldImages = try PrivateImageStore(root: legacy.appending(path: "paper-images"), createIfMissing: false)
        let currentImages = try PrivateImageStore(root: current.appending(path: "paper-images"), createIfMissing: false)
        for childID in childIDs.sorted() {
            let existing = try papers.all(childID: childID)
            let known = Set(existing.map(\.key))
            let historical = try oldPapers.all(childID: childID)
            _ = try papers.merge(historical.filter { !known.contains($0.key) })
            try exams.importManualWork(groups: oldExams.groups(childID: childID), memberships: oldExams.memberships(childID: childID))
            for paper in try papers.all(childID: childID) {
                let currentContent = try content.content(for: paper.key)
                // A current explicit clear is an intentional local choice, not missing data.
                if currentContent == nil, try !content.automaticDownloadAllowed(for: paper.key) { continue }
                let stored = try currentContent ?? oldContent.content(for: paper.key)
                guard var stored else { continue }
                let sourceImages = currentContent == nil ? oldImages : currentImages
                let sourceID = stored.imageStorageID ?? paper.key.answerUID
                // Fresh namespace prevents collisions and never replaces either source's files.
                let storageID = paper.key.answerUID + "-v-" + UUID().uuidString
                let available = try sourceImages.pages(childID: childID, answerUID: sourceID)
                guard Set(stored.pages).isSubset(of: Set(available)) else { throw ImageStoreError.invalid }
                for page in available {
                    guard let bytes = try sourceImages.read(childID: childID, answerUID: sourceID, page: page) else { throw ImageStoreError.invalid }
                    _ = try images.save(bytes, childID: childID, answerUID: storageID, page: page)
                }
                if let questionID = stored.questionStorageID {
                    let newID = paper.key.answerUID + "-questions-" + UUID().uuidString
                    let expectedPages = (stored.questions ?? []).flatMap { ($0.stemPages ?? []) + ($0.answerPages ?? []) + ($0.solutionPages ?? []) }
                    for page in Set(expectedPages) {
                        guard let bytes = try sourceImages.read(childID: childID, answerUID: questionID, page: page) else { throw ImageStoreError.invalid }
                        _ = try images.save(bytes, childID: childID, answerUID: newID, page: page)
                    }
                    stored.questionStorageID = newID
                }
                stored.imageStorageID = storageID
                try content.save(stored)
                if currentContent == nil {
                    try content.setAutomaticDownload(oldContent.automaticDownloadAllowed(for: paper.key), for: paper.key)
                }
            }
        }
        try papers.saveChildren(oldPapers.cachedChildren())
        complete = true
    }

    private func validateChildren(in database: Database, allowed: Set<String>) throws {
        for (table, column) in [("children", "id"), ("papers", "child_id"), ("pending_papers", "child_id"),
                                ("exams", "child_id"), ("exam_papers", "child_id"),
                                ("paper_content", "child_id"), ("content_preferences", "child_id")] {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database.connection, "SELECT DISTINCT \(column) FROM \(table)", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
            defer { sqlite3_finalize(statement) }
            var status = sqlite3_step(statement)
            while status == SQLITE_ROW {
                guard let raw = sqlite3_column_text(statement, 0), allowed.contains(String(cString: raw)) else { throw DatabaseError.query }
                status = sqlite3_step(statement)
            }
            guard status == SQLITE_DONE else { throw DatabaseError.query }
        }
    }

    private func copyDatabase(from url: URL, to target: Database) throws {
        var source: OpaquePointer?
        guard sqlite3_open_v2(url.path, &source, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(source)
            throw DatabaseError.open
        }
        defer { sqlite3_close(source) }
        guard let backup = sqlite3_backup_init(target.connection, "main", source, "main") else { throw DatabaseError.query }
        let result = sqlite3_backup_step(backup, -1)
        let finish = sqlite3_backup_finish(backup)
        guard result == SQLITE_DONE, finish == SQLITE_OK else { throw DatabaseError.query }
    }
}
