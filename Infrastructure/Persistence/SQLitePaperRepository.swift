import Foundation
import SQLite3

final class SQLitePaperRepository: PaperStoring, @unchecked Sendable {
    private let database: Database
    private let lock = NSRecursiveLock()

    init(database: Database) throws {
        self.database = database
        try database.execute("CREATE TABLE IF NOT EXISTS children (id TEXT PRIMARY KEY, name TEXT NOT NULL)")
        try database.execute("CREATE TABLE IF NOT EXISTS pending_papers(child_id TEXT NOT NULL, answer_uid TEXT NOT NULL, payload BLOB NOT NULL, PRIMARY KEY(child_id, answer_uid))")
        try database.execute("""
            CREATE TABLE IF NOT EXISTS papers (
                child_id TEXT NOT NULL,
                answer_uid TEXT NOT NULL,
                payload BLOB NOT NULL,
                PRIMARY KEY(child_id, answer_uid)
            )
            """)
    }

    func syncState(childID: String) throws -> PaperSyncState {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "SELECT value FROM metadata WHERE key=?", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind("sync:" + childID, index: 1, to: statement)
        let step = sqlite3_step(statement)
        if step == SQLITE_DONE { return PaperSyncState() }
        guard step == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else { throw DatabaseError.query }
        return try JSONDecoder().decode(PaperSyncState.self, from: Data(String(cString: value).utf8))
    }

    func saveSyncState(_ state: PaperSyncState, childID: String) throws {
        lock.lock(); defer { lock.unlock() }
        var merged = state
        let current = try syncState(childID: childID)
        merged.notice = current.notice
        if (current.listPresenceCheckedAt ?? .distantPast) > (merged.listPresenceCheckedAt ?? .distantPast) {
            merged.missingFromList = current.missingFromList
            merged.listPresenceCheckedAt = current.listPresenceCheckedAt
        }
        for (key, check) in current.checks {
            if let incoming = merged.checks[key] {
                if (check.checkedAt ?? .distantPast) > (incoming.checkedAt ?? .distantPast) {
                    merged.checks[key] = check
                }
            } else { merged.checks[key] = check }
        }
        if let date = current.discoveredAt, date > (merged.discoveredAt ?? .distantPast) { merged.discoveredAt = date }
        if let date = current.historyDiscoveredAt, date > (merged.historyDiscoveredAt ?? .distantPast) { merged.historyDiscoveredAt = date }
        try writeSyncState(merged, childID: childID)
    }

    func acknowledgeUpdates(childID: String, noticeID: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        var state = try syncState(childID: childID)
        guard state.notice?.id == noticeID else { return }
        state.notice = nil
        try writeSyncState(state, childID: childID)
    }

    private func writeSyncState(_ state: PaperSyncState, childID: String) throws {
        let value = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "INSERT INTO metadata(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind("sync:" + childID, index: 1, to: statement)
        bind(value, index: 2, to: statement)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw DatabaseError.query }
    }

    func contentPaused(childID: String) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "SELECT value FROM metadata WHERE key=?", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind("content-paused:" + childID, index: 1, to: statement)
        let step = sqlite3_step(statement)
        if step == SQLITE_DONE { return false }
        guard step == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else { throw DatabaseError.query }
        return String(cString: value) == "1"
    }

    func setContentPaused(_ paused: Bool, childID: String) throws {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "INSERT INTO metadata(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind("content-paused:" + childID, index: 1, to: statement)
        bind(paused ? "1" : "0", index: 2, to: statement)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw DatabaseError.query }
    }

    func cachedChildren() throws -> [SchoolChild] {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "SELECT id,name FROM children ORDER BY id", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        var result: [SchoolChild] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            guard let id = sqlite3_column_text(statement, 0), let name = sqlite3_column_text(statement, 1) else { throw DatabaseError.query }
            result.append(SchoolChild(id: String(cString: id), name: String(cString: name)))
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw DatabaseError.query }
        var marker: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "SELECT value FROM metadata WHERE key='children_verified'", -1, &marker, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(marker) }
        let markerStatus = sqlite3_step(marker)
        guard markerStatus == SQLITE_ROW || markerStatus == SQLITE_DONE else { throw DatabaseError.query }
        let verified = markerStatus == SQLITE_ROW
        if result.isEmpty && !verified {
            var legacy: OpaquePointer?
            guard sqlite3_prepare_v2(database.connection, "SELECT DISTINCT child_id FROM papers ORDER BY child_id", -1, &legacy, nil) == SQLITE_OK else { throw DatabaseError.query }
            defer { sqlite3_finalize(legacy) }
            var legacyStatus = sqlite3_step(legacy)
            while legacyStatus == SQLITE_ROW {
                guard let id = sqlite3_column_text(legacy, 0) else { throw DatabaseError.query }
                result.append(SchoolChild(id: String(cString: id), name: "孩子"))
                legacyStatus = sqlite3_step(legacy)
            }
            guard legacyStatus == SQLITE_DONE else { throw DatabaseError.query }
        }
        return result
    }

    func saveChildren(_ children: [SchoolChild]) throws {
        lock.lock(); defer { lock.unlock() }
        try database.transaction {
            try database.execute("DELETE FROM children")
            for child in children {
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(database.connection, "INSERT INTO children(id,name) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
                defer { sqlite3_finalize(statement) }
                bind(child.id, index: 1, to: statement)
                bind(child.name, index: 2, to: statement)
                guard sqlite3_step(statement) == SQLITE_DONE else { throw DatabaseError.query }
            }
            try database.execute("INSERT INTO metadata(key,value) VALUES('children_verified','1') ON CONFLICT(key) DO UPDATE SET value='1'")
        }
    }

    func all(childID: String) throws -> [PaperSnapshot] {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT payload FROM papers WHERE child_id=?"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, sql, -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(childID, index: 1, to: statement)
        var result: [PaperSnapshot] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            guard let raw = sqlite3_column_blob(statement, 0) else { throw DatabaseError.query }
            let data = Data(bytes: raw, count: Int(sqlite3_column_bytes(statement, 0)))
            result.append(try JSONDecoder().decode(PaperSnapshot.self, from: data))
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw DatabaseError.query }
        return result
    }

    func merge(_ snapshots: [PaperSnapshot]) throws -> PaperMergeResult {
        lock.lock(); defer { lock.unlock() }
        var inserted: [PaperKey] = [], revised: [PaperKey] = [], unchanged: [PaperKey] = []
        try database.transaction {
            for paper in snapshots {
                let old = try find(paper.key)
                if old == paper { unchanged.append(paper.key); continue }
                try upsert(paper)
                if let old {
                    if old.hasSameResult(as: paper) { unchanged.append(paper.key) }
                    else { revised.append(paper.key) }
                } else { inserted.append(paper.key) }
            }
        }
        return PaperMergeResult(inserted: inserted, revised: revised, unchanged: unchanged)
    }

    func pending(childID: String) throws -> [SchoolPaper] {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "SELECT payload FROM pending_papers WHERE child_id=?", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(childID, index: 1, to: statement)
        var result: [SchoolPaper] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            guard let raw = sqlite3_column_blob(statement, 0) else { throw DatabaseError.query }
            result.append(try JSONDecoder().decode(SchoolPaper.self, from: Data(bytes: raw, count: Int(sqlite3_column_bytes(statement, 0)))))
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw DatabaseError.query }
        return result.sorted { $0.uploadTime > $1.uploadTime }
    }

    func stage(_ papers: [SchoolPaper], childID: String) throws {
        lock.lock(); defer { lock.unlock() }
        try database.transaction {
            for paper in papers {
                let data = try JSONEncoder().encode(paper)
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(database.connection, "INSERT INTO pending_papers(child_id,answer_uid,payload) VALUES(?,?,?) ON CONFLICT(child_id,answer_uid) DO UPDATE SET payload=excluded.payload", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
                defer { sqlite3_finalize(statement) }
                bind(childID, index: 1, to: statement)
                bind(paper.answerUID, index: 2, to: statement)
                let status = data.withUnsafeBytes { bytes in
                    sqlite3_bind_blob(statement, 3, bytes.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                    return sqlite3_step(statement)
                }
                guard status == SQLITE_DONE else { throw DatabaseError.query }
            }
        }
    }

    func complete(_ paper: SchoolPaper, childID: String, snapshot: PaperSnapshot) throws -> PaperMergeResult {
        guard snapshot.key == PaperKey(childID: childID, answerUID: paper.answerUID) else { throw DatabaseError.query }
        lock.lock(); defer { lock.unlock() }
        var result: PaperMergeResult?
        try database.transaction {
            let previous = try find(snapshot.key)
            if previous == snapshot { result = PaperMergeResult(inserted: [], revised: [], unchanged: [snapshot.key]) }
            else {
                try upsert(snapshot)
                result = previous == nil
                    ? PaperMergeResult(inserted: [snapshot.key], revised: [], unchanged: [])
                    : PaperMergeResult(inserted: [],
                                       revised: previous!.hasSameResult(as: snapshot) ? [] : [snapshot.key],
                                       unchanged: previous!.hasSameResult(as: snapshot) ? [snapshot.key] : [])
            }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database.connection, "DELETE FROM pending_papers WHERE child_id=? AND answer_uid=?", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
            defer { sqlite3_finalize(statement) }
            bind(childID, index: 1, to: statement)
            bind(paper.answerUID, index: 2, to: statement)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw DatabaseError.query }
            let change = result!
            if !change.inserted.isEmpty || !change.revised.isEmpty {
                var state = try syncState(childID: childID)
                // Each changed commit gets a new identity so acknowledging an older banner
                // cannot hide results committed while that banner was on screen.
                state.notice = PaperUpdateNotice(inserted: (state.notice?.inserted ?? 0) + change.inserted.count,
                                                 revised: (state.notice?.revised ?? 0) + change.revised.count)
                try writeSyncState(state, childID: childID)
            }
        }
        return result!
    }

    private func find(_ key: PaperKey) throws -> PaperSnapshot? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "SELECT payload FROM papers WHERE child_id=? AND answer_uid=?", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(key.childID, index: 1, to: statement)
        bind(key.answerUID, index: 2, to: statement)
        let status = sqlite3_step(statement)
        if status == SQLITE_ROW {
            guard let raw = sqlite3_column_blob(statement, 0) else { throw DatabaseError.query }
            return try JSONDecoder().decode(PaperSnapshot.self, from: Data(bytes: raw, count: Int(sqlite3_column_bytes(statement, 0))))
        }
        guard status == SQLITE_DONE else { throw DatabaseError.query }
        return nil
    }

    private func upsert(_ paper: PaperSnapshot) throws {
        let data = try JSONEncoder().encode(paper)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "INSERT INTO papers(child_id,answer_uid,payload) VALUES(?,?,?) ON CONFLICT(child_id,answer_uid) DO UPDATE SET payload=excluded.payload", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(paper.key.childID, index: 1, to: statement)
        bind(paper.key.answerUID, index: 2, to: statement)
        let status = data.withUnsafeBytes { bytes in
            sqlite3_bind_blob(statement, 3, bytes.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            return sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw DatabaseError.query }
    }

    private func bind(_ value: String, index: Int32, to statement: OpaquePointer?) {
        _ = sqlite3_bind_text(statement, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }
}
