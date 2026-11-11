import Foundation
import SQLite3

final class SQLitePaperContentRepository: PaperContentStoring, @unchecked Sendable {
    private let database: Database
    private let lock = NSRecursiveLock()

    init(database: Database) throws {
        self.database = database
        try database.execute("CREATE TABLE IF NOT EXISTS content_preferences(child_id TEXT NOT NULL,answer_uid TEXT NOT NULL,automatic INTEGER NOT NULL,PRIMARY KEY(child_id,answer_uid))")
        try database.execute("CREATE TABLE IF NOT EXISTS paper_content(child_id TEXT NOT NULL,answer_uid TEXT NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(child_id,answer_uid))")
    }

    func content(for key: PaperKey) throws -> PaperContent? {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "SELECT payload FROM paper_content WHERE child_id=? AND answer_uid=?", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(key.childID, 1, statement); bind(key.answerUID, 2, statement)
        let status = sqlite3_step(statement)
        if status == SQLITE_DONE { return nil }
        guard status == SQLITE_ROW else { throw DatabaseError.query }
        guard let blob = sqlite3_column_blob(statement, 0) else { throw DatabaseError.query }
        return try JSONDecoder().decode(PaperContent.self, from: Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 0))))
    }

    func save(_ content: PaperContent) throws {
        lock.lock(); defer { lock.unlock() }
        let data = try JSONEncoder().encode(content)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "INSERT INTO paper_content(child_id,answer_uid,payload) VALUES(?,?,?) ON CONFLICT(child_id,answer_uid) DO UPDATE SET payload=excluded.payload", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(content.key.childID, 1, statement); bind(content.key.answerUID, 2, statement)
        let status = data.withUnsafeBytes { bytes in
            sqlite3_bind_blob(statement, 3, bytes.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            return sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw DatabaseError.query }
    }

    func remove(for key: PaperKey) throws {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "DELETE FROM paper_content WHERE child_id=? AND answer_uid=?", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(key.childID, 1, statement); bind(key.answerUID, 2, statement)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw DatabaseError.query }
    }

    func automaticDownloadAllowed(for key: PaperKey) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "SELECT automatic FROM content_preferences WHERE child_id=? AND answer_uid=?", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(key.childID, 1, statement); bind(key.answerUID, 2, statement)
        let status = sqlite3_step(statement)
        if status == SQLITE_DONE { return true }
        guard status == SQLITE_ROW else { throw DatabaseError.query }
        return sqlite3_column_int(statement, 0) != 0
    }

    func setAutomaticDownload(_ allowed: Bool, for key: PaperKey) throws {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "INSERT INTO content_preferences(child_id,answer_uid,automatic) VALUES(?,?,?) ON CONFLICT(child_id,answer_uid) DO UPDATE SET automatic=excluded.automatic", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(key.childID, 1, statement); bind(key.answerUID, 2, statement)
        sqlite3_bind_int(statement, 3, allowed ? 1 : 0)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw DatabaseError.query }
    }

    private func bind(_ value: String, _ index: Int32, _ statement: OpaquePointer?) {
        _ = sqlite3_bind_text(statement, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }
}

extension SQLitePaperContentRepository: PaperAnalysisStoring {
    func analysis(for key: PaperKey) throws -> PaperAnalysis? {
        lock.lock(); defer { lock.unlock() }
        try database.execute("CREATE TABLE IF NOT EXISTS paper_analysis(child_id TEXT NOT NULL,answer_uid TEXT NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(child_id,answer_uid))")
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "SELECT payload FROM paper_analysis WHERE child_id=? AND answer_uid=?", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(key.childID, 1, statement); bind(key.answerUID, 2, statement)
        let status = sqlite3_step(statement)
        if status == SQLITE_DONE { return nil }
        guard status == SQLITE_ROW, let blob = sqlite3_column_blob(statement, 0) else { throw DatabaseError.query }
        return try JSONDecoder().decode(PaperAnalysis.self, from: Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 0))))
    }
    func saveAnalysis(_ value: PaperAnalysis) throws {
        lock.lock(); defer { lock.unlock() }
        try database.execute("CREATE TABLE IF NOT EXISTS paper_analysis(child_id TEXT NOT NULL,answer_uid TEXT NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(child_id,answer_uid))")
        let data = try JSONEncoder().encode(value)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "INSERT INTO paper_analysis(child_id,answer_uid,payload) VALUES(?,?,?) ON CONFLICT(child_id,answer_uid) DO UPDATE SET payload=excluded.payload", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(value.key.childID, 1, statement); bind(value.key.answerUID, 2, statement)
        let status = data.withUnsafeBytes { bytes in
            sqlite3_bind_blob(statement, 3, bytes.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            return sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw DatabaseError.query }
    }
}

extension SQLitePaperContentRepository: WrongbookStoring {
    func wrongbookState(paper: PaperKey, number: String) throws -> WrongbookState? {
        try wrongbookData(paper: paper, number: number, write: nil).map { try JSONDecoder().decode(WrongbookState.self, from: $0) }
    }
    func saveWrongbookState(_ state: WrongbookState, paper: PaperKey, number: String) throws {
        _ = try wrongbookData(paper: paper, number: number, write: JSONEncoder().encode(state))
    }
}

private extension SQLitePaperContentRepository {
    func wrongbookData(paper: PaperKey, number: String, write: Data?) throws -> Data? {
        lock.lock(); defer { lock.unlock() }
        try database.execute("CREATE TABLE IF NOT EXISTS wrongbook_state(child_id TEXT NOT NULL,answer_uid TEXT NOT NULL,number TEXT NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(child_id,answer_uid,number))")
        var stmt: OpaquePointer?
        let sql = write == nil ? "SELECT payload FROM wrongbook_state WHERE child_id=? AND answer_uid=? AND number=?" : "INSERT INTO wrongbook_state VALUES(?,?,?,?) ON CONFLICT(child_id,answer_uid,number) DO UPDATE SET payload=excluded.payload"
        guard sqlite3_prepare_v2(database.connection, sql, -1, &stmt, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(stmt) }
        bind(paper.childID, 1, stmt); bind(paper.answerUID, 2, stmt); bind(number, 3, stmt)
        if let write {
            let status = write.withUnsafeBytes { bytes in
                sqlite3_bind_blob(stmt, 4, bytes.baseAddress, Int32(write.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                return sqlite3_step(stmt)
            }
            guard status == SQLITE_DONE else { throw DatabaseError.query }; return nil
        }
        let status = sqlite3_step(stmt)
        if status == SQLITE_DONE { return nil }
        guard status == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else { throw DatabaseError.query }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
    }
}
