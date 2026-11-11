import Foundation
import SQLite3

final class SQLiteExamRepository: ExamStoring, @unchecked Sendable {
    private let database: Database
    private let lock = NSRecursiveLock()

    init(database: Database) throws {
        self.database = database
        try database.execute("CREATE TABLE IF NOT EXISTS exams (id TEXT PRIMARY KEY, child_id TEXT NOT NULL, name TEXT NOT NULL, class_rank INTEGER, grade_rank INTEGER)")
        try database.execute("CREATE TABLE IF NOT EXISTS exam_papers (child_id TEXT NOT NULL, answer_uid TEXT NOT NULL, exam_id TEXT NOT NULL, included INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(child_id,answer_uid))")
        let examColumns = try query("PRAGMA table_info(exams)", []) { text($0, 1) }
        if !examColumns.contains("reflection") { try database.execute("ALTER TABLE exams ADD COLUMN reflection TEXT NOT NULL DEFAULT ''") }
        if !examColumns.contains("note") { try database.execute("ALTER TABLE exams ADD COLUMN note TEXT NOT NULL DEFAULT ''") }
        let columns = try query("PRAGMA table_info(exam_papers)", []) { text($0, 1) }
        if !columns.contains("score_basis") {
            try database.transaction {
                try database.execute("ALTER TABLE exam_papers ADD COLUMN score_basis TEXT NOT NULL DEFAULT 'raw'")
                try database.execute("UPDATE exam_papers SET score_basis='unconfirmed'")
            }
        }
    }

    /// Import local manual work atomically. Existing destination assignments win conflicts.
    /// Stable exam IDs make retries idempotent; mismatched IDs are rejected before writes.
    func importManualWork(groups: [ExamGroup], memberships: [ExamMembership]) throws {
        lock.lock(); defer { lock.unlock() }
        let incoming = Dictionary(grouping: groups, by: \.id)
        guard incoming.values.allSatisfy({ $0.count == 1 }),
              memberships.allSatisfy({ item in incoming[item.examID]?.first?.childID == item.paper.childID })
        else { throw ExamStoreError.invalidInput }
        try database.transaction {
            for group in groups {
                let existing = try self.groups(childID: group.childID).first { $0.id == group.id }
                if let existing {
                    guard existing == group else { throw ExamStoreError.invalidInput }
                } else {
                    // A globally reused ID belonging to another child must fail the insert.
                    try execute("INSERT INTO exams(id,child_id,name) VALUES(?,?,?)", [group.id, group.childID, try clean(group.name)])
                    try setRanks(examID: group.id, childID: group.childID, classRank: group.classRank, gradeRank: group.gradeRank)
                    try setReflection(examID: group.id, childID: group.childID, reflection: group.reflection, note: group.note)
                }
            }
            for item in memberships {
                if try self.memberships(childID: item.paper.childID).contains(where: { $0.paper == item.paper }) { continue }
                try execute("INSERT INTO exam_papers(child_id,answer_uid,exam_id,included,score_basis) VALUES(?,?,?,?,?)",
                            [item.paper.childID, item.paper.answerUID, item.examID, item.countsInTotal ? "1" : "0", item.scoreBasis.rawValue])
            }
        }
    }

    func saveDraft(original: ExamGroup, expected: [ExamMembership], updated: ExamGroup, members: [ExamMembership]) throws {
        lock.lock(); defer { lock.unlock() }
        try database.transaction {
            guard try groups(childID: original.childID).first(where: { $0.id == original.id }) == original,
                  Set(try memberships(childID: original.childID).filter { $0.examID == original.id }.map { "\($0.paper.answerUID)|\($0.countsInTotal)|\($0.scoreBasis.rawValue)" }) == Set(expected.map { "\($0.paper.answerUID)|\($0.countsInTotal)|\($0.scoreBasis.rawValue)" }),
                  updated.id == original.id, updated.childID == original.childID,
                  members.allSatisfy({ $0.paper.childID == original.childID && $0.examID == original.id }) else { throw ExamStoreError.unknownGroup }
            try update(examID: original.id, childID: original.childID, name: updated.name, classRank: updated.classRank, gradeRank: updated.gradeRank)
            try execute("DELETE FROM exam_papers WHERE exam_id=? AND child_id=?", [original.id, original.childID])
            try assign(members.map(\.paper), to: original.id)
            for member in members {
                try setIncluded(member.paper, included: member.countsInTotal)
                try setScoreBasis(member.paper, basis: member.scoreBasis)
            }
        }
    }

    func groups(childID: String) throws -> [ExamGroup] {
        lock.lock(); defer { lock.unlock() }
        return try query("SELECT id,child_id,name,class_rank,grade_rank,reflection,note FROM exams WHERE child_id=? ORDER BY rowid DESC", [childID]) { statement in
            ExamGroup(id: text(statement, 0), childID: text(statement, 1), name: text(statement, 2),
                      classRank: optionalInt(statement, 3), gradeRank: optionalInt(statement, 4), reflection: text(statement, 5), note: text(statement, 6))
        }
    }

    func memberships(childID: String) throws -> [ExamMembership] {
        lock.lock(); defer { lock.unlock() }
        return try query("SELECT child_id,answer_uid,exam_id,included,score_basis FROM exam_papers WHERE child_id=?", [childID]) { statement in
            ExamMembership(paper: PaperKey(childID: text(statement, 0), answerUID: text(statement, 1)),
                           examID: text(statement, 2), countsInTotal: sqlite3_column_int(statement, 3) != 0,
                           scoreBasis: ScoreBasis(rawValue: text(statement, 4)) ?? .unconfirmed)
        }
    }

    func create(childID: String, name: String) throws -> ExamGroup {
        try create(childID: childID, name: name, papers: [])
    }

    func create(childID: String, name: String, papers: [PaperKey]) throws -> ExamGroup {
        let name = try clean(name)
        guard papers.allSatisfy({ $0.childID == childID }) else { throw ExamStoreError.invalidInput }
        let group = ExamGroup(id: UUID().uuidString, childID: childID, name: name)
        lock.lock(); defer { lock.unlock() }
        try database.transaction {
            try execute("INSERT INTO exams(id,child_id,name) VALUES(?,?,?)", [group.id, childID, name])
            try assign(papers, to: group.id)
        }
        return group
    }

    func rename(examID: String, childID: String, name: String) throws {
        let name = try clean(name)
        lock.lock(); defer { lock.unlock() }
        try execute("UPDATE exams SET name=? WHERE id=? AND child_id=?", [name, examID, childID])
    }

    func setRanks(examID: String, childID: String, classRank: Int?, gradeRank: Int?) throws {
        guard classRank.map({ $0 > 0 }) ?? true, gradeRank.map({ $0 > 0 }) ?? true else { throw ExamStoreError.invalidInput }
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "UPDATE exams SET class_rank=?,grade_rank=? WHERE id=? AND child_id=?", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        if let classRank { _ = sqlite3_bind_int64(statement, 1, Int64(classRank)) }
        if let gradeRank { _ = sqlite3_bind_int64(statement, 2, Int64(gradeRank)) }
        bind(examID, 3, statement); bind(childID, 4, statement)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw DatabaseError.query }
    }

    func setReflection(examID: String, childID: String, reflection: String, note: String) throws {
        lock.lock(); defer { lock.unlock() }
        try execute("UPDATE exams SET reflection=?,note=? WHERE id=? AND child_id=?", [reflection, note, examID, childID])
    }

    func update(examID: String, childID: String, name: String, classRank: Int?, gradeRank: Int?) throws {
        let name = try clean(name)
        guard classRank.map({ $0 > 0 }) ?? true, gradeRank.map({ $0 > 0 }) ?? true else { throw ExamStoreError.invalidInput }
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, "UPDATE exams SET name=?,class_rank=?,grade_rank=? WHERE id=? AND child_id=?", -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        bind(name, 1, statement)
        if let classRank { _ = sqlite3_bind_int64(statement, 2, Int64(classRank)) }
        if let gradeRank { _ = sqlite3_bind_int64(statement, 3, Int64(gradeRank)) }
        bind(examID, 4, statement); bind(childID, 5, statement)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw DatabaseError.query }
    }

    func move(_ papers: [PaperKey], to examID: String?) throws {
        guard let childID = papers.first?.childID else { return }
        guard papers.allSatisfy({ $0.childID == childID }) else { throw ExamStoreError.invalidInput }
        lock.lock(); defer { lock.unlock() }
        try database.transaction {
            if let examID {
                guard try !query("SELECT id FROM exams WHERE id=? AND child_id=?", [examID, childID], { text($0, 0) }).isEmpty else { throw ExamStoreError.unknownGroup }
            }
            try assign(papers, to: examID)
        }
    }

    private func assign(_ papers: [PaperKey], to examID: String?) throws {
        for paper in papers {
            if let examID {
                try execute("INSERT INTO exam_papers(child_id,answer_uid,exam_id,included) VALUES(?,?,?,0) ON CONFLICT(child_id,answer_uid) DO UPDATE SET exam_id=excluded.exam_id,included=CASE WHEN exam_id=excluded.exam_id THEN included ELSE 0 END", [paper.childID, paper.answerUID, examID])
            } else {
                try execute("DELETE FROM exam_papers WHERE child_id=? AND answer_uid=?", [paper.childID, paper.answerUID])
            }
        }
    }

    func setScoreBasis(_ paper: PaperKey, basis: ScoreBasis) throws {
        lock.lock(); defer { lock.unlock() }
        try execute("UPDATE exam_papers SET score_basis=? WHERE child_id=? AND answer_uid=?", [basis.rawValue, paper.childID, paper.answerUID])
    }

    func setIncluded(_ paper: PaperKey, included: Bool) throws {
        lock.lock(); defer { lock.unlock() }
        try execute("UPDATE exam_papers SET included=? WHERE child_id=? AND answer_uid=?", [included ? "1" : "0", paper.childID, paper.answerUID])
    }

    func delete(examID: String, childID: String) throws {
        lock.lock(); defer { lock.unlock() }
        try database.transaction {
            try execute("DELETE FROM exam_papers WHERE exam_id=? AND child_id=?", [examID, childID])
            try execute("DELETE FROM exams WHERE id=? AND child_id=?", [examID, childID])
        }
    }

    private func clean(_ name: String) throws -> String {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw ExamStoreError.invalidInput }
        return value
    }

    private func execute(_ sql: String, _ args: [String]) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, sql, -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        for (index, value) in args.enumerated() { bind(value, Int32(index + 1), statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw DatabaseError.query }
    }

    private func query<T>(_ sql: String, _ args: [String], _ transform: (OpaquePointer?) -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database.connection, sql, -1, &statement, nil) == SQLITE_OK else { throw DatabaseError.query }
        defer { sqlite3_finalize(statement) }
        for (index, value) in args.enumerated() { bind(value, Int32(index + 1), statement) }
        var result: [T] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            result.append(transform(statement))
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw DatabaseError.query }
        return result
    }

    private func bind(_ value: String, _ index: Int32, _ statement: OpaquePointer?) {
        _ = sqlite3_bind_text(statement, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }
}

private func text(_ statement: OpaquePointer?, _ index: Int32) -> String {
    guard let value = sqlite3_column_text(statement, index) else { return "" }
    return String(cString: value)
}

private func optionalInt(_ statement: OpaquePointer?, _ index: Int32) -> Int? {
    sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, index))
}

enum ExamStoreError: LocalizedError {
    case invalidInput, unknownGroup
    var errorDescription: String? {
        switch self {
        case .invalidInput: "请填写考试名称，并确认名次为正整数。"
        case .unknownGroup: "考试场次已不存在，请刷新后重试。"
        }
    }
}
