import Foundation
import SQLite3

public enum DatabaseError: Error, LocalizedError {
    case open(String)
    case prepare(String, sql: String)
    case step(String)
    case integrity(String)
    case notFound

    public var errorDescription: String? {
        switch self {
        case .open(let m): return "Datenbank konnte nicht geöffnet werden: \(m)"
        case .prepare(let m, let sql): return "SQL-Fehler: \(m) (\(sql.prefix(80)))"
        case .step(let m): return "Datenbankfehler: \(m)"
        case .integrity(let m): return "Integritätsprüfung fehlgeschlagen: \(m)"
        case .notFound: return "Eintrag nicht gefunden"
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum SQLValue: Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)
}

/// Dünne, typsichere Schicht über der System-SQLite-Bibliothek von macOS (keine externen Abhängigkeiten).
public final class SQLiteDatabase {
    private var handle: OpaquePointer?
    public let path: String
    private let lock = NSRecursiveLock()

    /// - Parameter readOnly: Nur lesend öffnen (z. B. zur Prüfung eines Backups, ohne die Datei zu verändern).
    public init(path: String, readOnly: Bool = false) throws {
        self.path = path
        let flags = readOnly ? (SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX)
                             : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX)
        if sqlite3_open_v2(path, &handle, flags, nil) != SQLITE_OK {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unbekannt"
            sqlite3_close(handle)
            throw DatabaseError.open(message)
        }
        if readOnly { return }
        try execute("PRAGMA foreign_keys = ON")
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA synchronous = FULL")
        try execute("PRAGMA secure_delete = ON")
    }

    deinit { sqlite3_close_v2(handle) }

    public func close() {
        lock.lock(); defer { lock.unlock() }
        sqlite3_close_v2(handle)
        handle = nil
    }

    private var errorMessage: String { handle.map { String(cString: sqlite3_errmsg($0)) } ?? "geschlossen" }

    public func execute(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &err) != SQLITE_OK {
            let message = err.map { String(cString: $0) } ?? errorMessage
            sqlite3_free(err)
            throw DatabaseError.prepare(message, sql: sql)
        }
    }

    @discardableResult
    public func run(_ sql: String, _ params: [SQLValue] = []) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else { throw DatabaseError.step(errorMessage) }
        return Int(sqlite3_changes(handle))
    }

    public func query(_ sql: String, _ params: [SQLValue] = []) throws -> [[String: SQLValue]] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        var rows: [[String: SQLValue]] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw DatabaseError.step(errorMessage) }
            var row: [String: SQLValue] = [:]
            for i in 0..<sqlite3_column_count(stmt) {
                let name = String(cString: sqlite3_column_name(stmt, i))
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_INTEGER: row[name] = .int(sqlite3_column_int64(stmt, i))
                case SQLITE_FLOAT: row[name] = .double(sqlite3_column_double(stmt, i))
                case SQLITE_TEXT: row[name] = .text(String(cString: sqlite3_column_text(stmt, i)))
                case SQLITE_BLOB:
                    let n = Int(sqlite3_column_bytes(stmt, i))
                    if let p = sqlite3_column_blob(stmt, i) { row[name] = .blob(Data(bytes: p, count: n)) } else { row[name] = .blob(Data()) }
                default: row[name] = .null
                }
            }
            rows.append(row)
        }
        return rows
    }

    private func prepare(_ sql: String, _ params: [SQLValue]) throws -> OpaquePointer? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw DatabaseError.prepare(errorMessage, sql: sql)
        }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            switch p {
            case .null: sqlite3_bind_null(stmt, idx)
            case .int(let v): sqlite3_bind_int64(stmt, idx, v)
            case .double(let v): sqlite3_bind_double(stmt, idx, v)
            case .text(let v): sqlite3_bind_text(stmt, idx, v, -1, SQLITE_TRANSIENT)
            case .blob(let v):
                _ = v.withUnsafeBytes { buffer in
                    sqlite3_bind_blob(stmt, idx, buffer.baseAddress, Int32(buffer.count), SQLITE_TRANSIENT)
                }
            }
        }
        return stmt
    }

    /// Führt `body` atomar aus. Bei einem Fehler wird vollständig zurückgerollt –
    /// ein abgebrochener Import hinterlässt keine halben Daten.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    public var userVersion: Int {
        guard let rows = try? query("PRAGMA user_version"), let row = rows.first, let v = row.int("user_version") else { return 0 }
        return Int(v)
    }

    /// Konsistente Kopie einer laufenden Datenbank (SQLite Online-Backup-API).
    public func backup(to destinationPath: String) throws {
        lock.lock(); defer { lock.unlock() }
        var dest: OpaquePointer?
        guard sqlite3_open(destinationPath, &dest) == SQLITE_OK else { throw DatabaseError.open("Backup-Ziel") }
        defer { sqlite3_close(dest) }
        guard let backup = sqlite3_backup_init(dest, "main", handle, "main") else {
            throw DatabaseError.step(String(cString: sqlite3_errmsg(dest)))
        }
        let rc = sqlite3_backup_step(backup, -1)
        sqlite3_backup_finish(backup)
        guard rc == SQLITE_DONE else { throw DatabaseError.step("Backup unvollständig (Code \(rc))") }
        // Kopie als eigenständige Datei ohne WAL-Begleitdateien ablegen.
        sqlite3_exec(dest, "PRAGMA journal_mode = DELETE", nil, nil, nil)
    }

    public func integrityCheck() throws {
        let rows = try query("PRAGMA integrity_check")
        let result = rows.first?.values.first
        guard case .text(let text)? = result, text == "ok" else {
            throw DatabaseError.integrity(String(describing: result))
        }
    }
}

public extension Dictionary where Key == String, Value == SQLValue {
    func string(_ key: String) -> String? { if case .text(let s)? = self[key] { return s } else { return nil } }
    func int(_ key: String) -> Int64? { if case .int(let i)? = self[key] { return i } else { return nil } }
}
