import Foundation
#if PORTABLE
import CSQLite
#else
import SQLite3
#endif
#if os(Windows)
import WinSDK
#endif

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

/// The names of the columns of one query, shared by all of its rows.
public final class ColumnNames: @unchecked Sendable {
    let place: [String: Int]
    init(_ names: [String]) {
        var m: [String: Int] = [:]
        for (i, n) in names.enumerated() { m[n] = i }
        place = m
    }
}

/// One row, kept as a plain list of values. A dictionary for every row was most of the cost of reading a library.
public struct Row {
    let names: ColumnNames
    let values: [DBValue]
    public subscript(_ key: String) -> DBValue {
        guard let i = names.place[key] else { return .null }
        return values[i]
    }
}

/// The row a statement stands on, read by the number of the column, without making anything that is not asked for.
/// Only valid inside the closure of `Database.each`.
public struct Cursor {
    let s: OpaquePointer
    public func isNull(_ i: Int) -> Bool { sqlite3_column_type(s, Int32(i)) == SQLITE_NULL }
    public func int(_ i: Int) -> Int64 { sqlite3_column_int64(s, Int32(i)) }
    public func double(_ i: Int) -> Double { sqlite3_column_double(s, Int32(i)) }
    public func text(_ i: Int) -> String {
        guard let p = sqlite3_column_text(s, Int32(i)) else { return "" }
        return String(cString: p)
    }
    public func textOrNil(_ i: Int) -> String? { isNull(i) ? nil : text(i) }
    /// The bytes as SQLite holds them, valid until the next row.
    public func bytes(_ i: Int) -> UnsafeRawBufferPointer {
        let n = Int(sqlite3_column_bytes(s, Int32(i)))
        guard n > 0, let p = sqlite3_column_blob(s, Int32(i)) else { return UnsafeRawBufferPointer(start: nil, count: 0) }
        return UnsafeRawBufferPointer(start: p, count: n)
    }
}

public struct DBError: Error, CustomStringConvertible {
    public let message: String
    public var description: String { "SQLite error: \(message)" }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// One open connection, with the statements it has prepared. Used only while its lock is held.
private final class Connection {
    var db: OpaquePointer?
    let lock = NSRecursiveLock()
    /// Statements already prepared, by their text, so a query run for every file is not worked out again each time.
    private var prepared: [String: OpaquePointer] = [:]

    func forgetPrepared() {
        for s in prepared.values { sqlite3_finalize(s) }
        prepared.removeAll()
    }

    var lastError: DBError { DBError(message: db.map { String(cString: sqlite3_errmsg($0)) } ?? "not open") }

    func prepare(_ sql: String, _ params: [DBValue]) throws -> OpaquePointer {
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
            guard rc == SQLITE_OK else { let e = lastError; sqlite3_finalize(s); throw e }
        }
        return s
    }

    /// Hands a statement back for the next time. It is taken out while in use, so it is never run twice at once.
    func keep(_ s: OpaquePointer, _ sql: String) {
        sqlite3_reset(s); sqlite3_clear_bindings(s)
        // Lists of ids written into the text would never be asked for again.
        guard sql.utf8.count < 1000, prepared.count < 150, prepared[sql] == nil else { sqlite3_finalize(s); return }
        prepared[sql] = s
    }

    func close() { forgetPrepared(); sqlite3_close_v2(db); db = nil }
}

/// Minimal thread-safe SQLite wrapper. No third-party dependency.
/// Three connections to the same file: one writes, two only read, one of them for the main thread alone. A screen that asks for
/// something while files are being read or sorted gets its answer at once, as things stood after the last finished change, instead of
/// waiting for the writing, or for a long read in the background, to end.
public final class Database: @unchecked Sendable {
    private let writer = Connection()
    /// Nil for a library that is only in memory: a second connection would see another, empty one.
    private let reader: Connection?
    private let mainReader: Connection?
    /// The thread that holds the writer in a transaction, so that what it reads includes what it has just written.
    private let ownerLock = NSLock()
    private var owner: UInt = 0
    #if os(Windows)
    private static var thisThread: UInt { UInt(GetCurrentThreadId()) }
    #else
    private static var thisThread: UInt { UInt(bitPattern: pthread_self()) }
    #endif
    private var isOwner: Bool {
        ownerLock.lock(); defer { ownerLock.unlock() }
        return owner == Database.thisThread
    }

    public init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &writer.db, flags, nil) == SQLITE_OK else { throw writer.lastError }
        // Waiting comes first, or another copy of the app holding the file for a moment would fail the very next step.
        sqlite3_busy_timeout(writer.db, 5000)
        guard sqlite3_exec(writer.db, "PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA synchronous=NORMAL; PRAGMA temp_store=MEMORY; PRAGMA mmap_size=268435456;", nil, nil, nil) == SQLITE_OK
        else { throw writer.lastError }
        reader = Database.openReader(path)
        mainReader = reader == nil ? nil : Database.openReader(path)
    }

    private static func openReader(_ path: String) -> Connection? {
        guard !path.isEmpty, path != ":memory:" else { return nil }
        let c = Connection()
        // Opened like the writer and then told never to write. Opened read-only, macOS refuses a library whose log is not there yet.
        let ready = "PRAGMA query_only=ON; PRAGMA busy_timeout=5000; PRAGMA temp_store=MEMORY; PRAGMA mmap_size=268435456; SELECT count(*) FROM sqlite_master;"
        if sqlite3_open_v2(path, &c.db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
           sqlite3_exec(c.db, ready, nil, nil, nil) == SQLITE_OK { return c }
        c.close()
        return nil
    }

    /// Whether reading goes on while something is written. False only for a library in memory.
    var readsAside: Bool { reader != nil && mainReader != nil }

    deinit { mainReader?.close(); reader?.close(); writer.close() }

    public func exec(_ sql: String) throws {
        writer.lock.lock(); defer { writer.lock.unlock() }
        // Tables may change here, and a kept statement would still have the old columns. BEGIN and COMMIT change none.
        if !["BEGIN IMMEDIATE", "COMMIT", "ROLLBACK", "SAVEPOINT inner", "RELEASE inner", "ROLLBACK TO inner"].contains(sql) {
            writer.forgetPrepared()
            for r in [reader, mainReader].compactMap({ $0 }) { r.lock.lock(); r.forgetPrepared(); r.lock.unlock() }
        }
        guard sqlite3_exec(writer.db, sql, nil, nil, nil) == SQLITE_OK else { throw writer.lastError }
    }

    /// Runs a statement and returns the last inserted row id.
    @discardableResult
    public func run(_ sql: String, _ params: [DBValue] = []) throws -> Int64 {
        writer.lock.lock(); defer { writer.lock.unlock() }
        let s = try writer.prepare(sql, params)
        defer { writer.keep(s, sql) }
        var rc = sqlite3_step(s)
        while rc == SQLITE_ROW { rc = sqlite3_step(s) }
        guard rc == SQLITE_DONE else { throw writer.lastError }
        return sqlite3_last_insert_rowid(writer.db)
    }

    public var changes: Int { Int(sqlite3_changes(writer.db)) }

    /// Where a query goes: the reader, unless this thread is in the middle of a change and must see it, or the query is not a plain read.
    private func connection(for sql: String) -> Connection {
        guard let r = Thread.isMainThread ? (mainReader ?? reader) : reader else { return writer }
        guard sql.utf8.first == 0x53 || sql.utf8.first == 0x57 else { return writer }     // S(ELECT), W(ITH)
        return isOwner ? writer : r
    }

    /// Goes through the rows one at a time. For large reads: nothing is made for a column that is not asked for.
    /// `body` must not write to the library: the write would wait for this read, and this read for the write.
    public func each(_ sql: String, _ params: [DBValue] = [], _ body: (Cursor) throws -> Void) throws {
        let c = connection(for: sql)
        c.lock.lock(); defer { c.lock.unlock() }
        let s = try c.prepare(sql, params)
        defer { c.keep(s, sql) }
        let row = Cursor(s: s)
        while true {
            let rc = sqlite3_step(s)
            if rc == SQLITE_DONE { return }
            guard rc == SQLITE_ROW else { throw c.lastError }
            try body(row)
        }
    }

    public func query(_ sql: String, _ params: [DBValue] = []) throws -> [Row] {
        let c = connection(for: sql)
        c.lock.lock(); defer { c.lock.unlock() }
        let s = try c.prepare(sql, params)
        defer { c.keep(s, sql) }
        var rows: [Row] = []
        var shared: ColumnNames?
        var n = 0
        while true {
            let rc = sqlite3_step(s)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw c.lastError }
            let names: ColumnNames
            if let known = shared { names = known } else {
                // Asked for after the first step: a statement kept from before a change to the tables is worked out again by then.
                n = Int(sqlite3_column_count(s))
                names = ColumnNames((0..<n).map { String(cString: sqlite3_column_name(s, Int32($0))) })
                shared = names
            }
            var values: [DBValue] = []
            values.reserveCapacity(n)
            for i in 0..<Int32(n) {
                switch sqlite3_column_type(s, i) {
                case SQLITE_INTEGER: values.append(.int(sqlite3_column_int64(s, i)))
                case SQLITE_FLOAT: values.append(.double(sqlite3_column_double(s, i)))
                case SQLITE_TEXT: values.append(.text(String(cString: sqlite3_column_text(s, i))))
                case SQLITE_BLOB:
                    let len = Int(sqlite3_column_bytes(s, i))
                    if len > 0, let p = sqlite3_column_blob(s, i) { values.append(.blob(Data(bytes: p, count: len))) }
                    else { values.append(.blob(Data())) }
                default: values.append(.null)
                }
            }
            rows.append(Row(names: names, values: values))
        }
        return rows
    }

    /// Runs `body` inside a transaction; rolls back if it throws.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        writer.lock.lock(); defer { writer.lock.unlock() }
        // One inside another: it is undone by itself when it fails, and kept only when the outer one is.
        if isOwner {
            try exec("SAVEPOINT inner")
            do { let r = try body(); try exec("RELEASE inner"); return r }
            catch { try? exec("ROLLBACK TO inner"); try? exec("RELEASE inner"); throw error }
        }
        try exec("BEGIN IMMEDIATE")
        setOwner(Database.thisThread)
        do {
            let r = try body()
            try exec("COMMIT")
            setOwner(0)
            return r
        } catch {
            try? exec("ROLLBACK")
            setOwner(0)
            throw error
        }
    }
    private func setOwner(_ t: UInt) { ownerLock.lock(); owner = t; ownerLock.unlock() }
}
