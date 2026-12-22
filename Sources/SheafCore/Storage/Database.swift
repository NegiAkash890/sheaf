import Foundation
import SQLite3

/// A value that can be bound to or read from SQLite.
public enum DBValue: Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)

    public var int: Int64? {
        switch self {
        case .int(let v): return v
        case .double(let d): return Int64(d)
        default: return nil
        }
    }
    public var double: Double? {
        switch self {
        case .double(let d): return d
        case .int(let i): return Double(i)
        default: return nil
        }
    }
    public var string: String? { if case .text(let s) = self { return s }; return nil }
    public var data: Data? { if case .blob(let d) = self { return d }; return nil }

    public static func opt(_ s: String?) -> DBValue { s.map { .text($0) } ?? .null }
    public static func opt(_ i: Int64?) -> DBValue { i.map { .int($0) } ?? .null }
    public static func opt(_ d: Double?) -> DBValue { d.map { .double($0) } ?? .null }
    public static func opt(_ d: Data?) -> DBValue { d.map { .blob($0) } ?? .null }
}

public struct Row {
    public let cols: [String: DBValue]
    public subscript(_ key: String) -> DBValue { cols[key] ?? .null }
}

public struct DBError: Error, CustomStringConvertible {
    public let message: String
    public var description: String { "SQLite error: \(message)" }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Minimal thread-safe SQLite wrapper. No third-party dependency.
public final class Database: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()

    public init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open"
            throw DBError(message: msg)
        }
        // Waiting comes first, or another copy of the app holding the file for a moment would fail the very next step.
        sqlite3_busy_timeout(db, 5000)
        try exec("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA synchronous=NORMAL;")
    }

    deinit { forgetPrepared(); sqlite3_close_v2(db) }

    /// Statements already prepared, by their text, so a query run for every file is not worked out again each time.
    private var prepared: [String: OpaquePointer] = [:]
    private func forgetPrepared() {
        for s in prepared.values { sqlite3_finalize(s) }
        prepared.removeAll()
    }

    private var lastError: DBError { DBError(message: String(cString: sqlite3_errmsg(db))) }

    public func exec(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        // Tables may change here, and a kept statement would still have the old columns. BEGIN and COMMIT change none.
        if !["BEGIN IMMEDIATE", "COMMIT", "ROLLBACK"].contains(sql) { forgetPrepared() }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw lastError }
    }

    private func prepare(_ sql: String, _ params: [DBValue]) throws -> OpaquePointer {
        let s: OpaquePointer
        if let kept = prepared.removeValue(forKey: sql) { s = kept } else {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let made = stmt else { throw lastError }
            s = made
        }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            let rc: Int32
            switch p {
            case .null: rc = sqlite3_bind_null(s, idx)
            case .int(let v): rc = sqlite3_bind_int64(s, idx, v)
            case .double(let v): rc = sqlite3_bind_double(s, idx, v)
            case .text(let v): rc = sqlite3_bind_text(s, idx, v, -1, SQLITE_TRANSIENT)
            case .blob(let v):
                rc = v.withUnsafeBytes { sqlite3_bind_blob(s, idx, $0.baseAddress, Int32(v.count), SQLITE_TRANSIENT) }
            }
            guard rc == SQLITE_OK else { sqlite3_finalize(s); throw lastError }
        }
        return s
    }

    /// Hands a statement back for the next time. It is taken out while in use, so it is never run twice at once.
    private func keep(_ s: OpaquePointer, _ sql: String) {
        sqlite3_reset(s); sqlite3_clear_bindings(s)
        // Lists of ids written into the text would never be asked for again.
        guard sql.count < 1000, prepared.count < 150, prepared[sql] == nil else { sqlite3_finalize(s); return }
        prepared[sql] = s
    }

    /// Runs a statement and returns the last inserted row id.
    @discardableResult
    public func run(_ sql: String, _ params: [DBValue] = []) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let s = try prepare(sql, params)
        defer { keep(s, sql) }
        var rc = sqlite3_step(s)
        while rc == SQLITE_ROW { rc = sqlite3_step(s) }
        guard rc == SQLITE_DONE else { throw lastError }
        return sqlite3_last_insert_rowid(db)
    }

    public var changes: Int { Int(sqlite3_changes(db)) }

    public func query(_ sql: String, _ params: [DBValue] = []) throws -> [Row] {
        lock.lock(); defer { lock.unlock() }
        let s = try prepare(sql, params)
        defer { keep(s, sql) }
        var rows: [Row] = []
        let n = sqlite3_column_count(s)
        var names: [String] = []
        for i in 0..<n { names.append(String(cString: sqlite3_column_name(s, i))) }
        while true {
            let rc = sqlite3_step(s)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw lastError }
            var cols: [String: DBValue] = [:]
            for i in 0..<n {
                switch sqlite3_column_type(s, i) {
                case SQLITE_INTEGER: cols[names[Int(i)]] = .int(sqlite3_column_int64(s, i))
                case SQLITE_FLOAT: cols[names[Int(i)]] = .double(sqlite3_column_double(s, i))
                case SQLITE_TEXT: cols[names[Int(i)]] = .text(String(cString: sqlite3_column_text(s, i)))
                case SQLITE_BLOB:
                    let len = Int(sqlite3_column_bytes(s, i))
                    if len > 0, let p = sqlite3_column_blob(s, i) {
                        cols[names[Int(i)]] = .blob(Data(bytes: p, count: len))
                    } else { cols[names[Int(i)]] = .blob(Data()) }
                default: cols[names[Int(i)]] = .null
                }
            }
            rows.append(Row(cols: cols))
        }
        return rows
    }

    /// Runs `body` inside a transaction; rolls back if it throws.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE")
        do {
            let r = try body()
            try exec("COMMIT")
            return r
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }
}
