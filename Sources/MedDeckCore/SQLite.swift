import Foundation
import SQLite3

public enum SQLiteError: LocalizedError, CustomStringConvertible {
    public var errorDescription: String? { description }
    case open(String)
    case prepare(String, String)
    case step(String)

    public var description: String {
        switch self {
        case .open(let m): return "Could not open database: \(m)"
        case .prepare(let sql, let m): return "SQL error: \(m)\n\(sql)"
        case .step(let m): return "SQL error: \(m)"
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// A small, thread-safe (FULLMUTEX) wrapper around the SQLite C API.
public final class SQLiteDB: @unchecked Sendable {
    let handle: OpaquePointer

    public init(path: String, readOnly: Bool = false) throws {
        var db: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)) | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close(db)
            throw SQLiteError.open(msg)
        }
        handle = db
        sqlite3_busy_timeout(db, 10_000)
        registerUnicaseCollation()
    }

    deinit { sqlite3_close(handle) }

    var errorMessage: String { String(cString: sqlite3_errmsg(handle)) }

    public var changes: Int { Int(sqlite3_changes(handle)) }
    public var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }

    public func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &err) != SQLITE_OK {
            let m = err.map { String(cString: $0) } ?? errorMessage
            sqlite3_free(err)
            throw SQLiteError.step(m)
        }
    }

    public func prepare(_ sql: String) throws -> Statement {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SQLiteError.prepare(sql, errorMessage)
        }
        return Statement(stmt: stmt, db: self)
    }

    public func run(_ sql: String, _ args: [Any?] = []) throws {
        let s = try prepare(sql)
        try s.bind(args)
        while try s.step() {}
    }

    public func query<T>(_ sql: String, _ args: [Any?] = [], _ map: (Statement) throws -> T) throws -> [T] {
        let s = try prepare(sql)
        try s.bind(args)
        var out: [T] = []
        while try s.step() { out.append(try map(s)) }
        return out
    }

    public func scalarInt(_ sql: String, _ args: [Any?] = []) throws -> Int64 {
        try query(sql, args) { $0.int(0) }.first ?? 0
    }

    public func tableExists(_ name: String) throws -> Bool {
        try scalarInt("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?", [name]) > 0
    }

    @discardableResult
    public func transaction<T>(_ body: () throws -> T) throws -> T {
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

    /// Anki's schema 18 indexes use a "unicase" collation; register a compatible one
    /// so imported collections can be queried.
    private func registerUnicaseCollation() {
        sqlite3_create_collation_v2(handle, "unicase", SQLITE_UTF8, nil, { _, l1, p1, l2, p2 in
            let a = p1.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: Int(l1)), as: UTF8.self) } ?? ""
            let b = p2.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: Int(l2)), as: UTF8.self) } ?? ""
            switch a.caseInsensitiveCompare(b) {
            case .orderedAscending: return -1
            case .orderedDescending: return 1
            case .orderedSame: return 0
            }
        }, nil)
    }
}

public final class Statement {
    let stmt: OpaquePointer
    let db: SQLiteDB

    init(stmt: OpaquePointer, db: SQLiteDB) {
        self.stmt = stmt
        self.db = db
    }

    deinit { sqlite3_finalize(stmt) }

    public func bind(_ args: [Any?]) throws {
        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)
        for (i, arg) in args.enumerated() {
            let idx = Int32(i + 1)
            let rc: Int32
            switch arg {
            case nil: rc = sqlite3_bind_null(stmt, idx)
            case let v as Int: rc = sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as Int64: rc = sqlite3_bind_int64(stmt, idx, v)
            case let v as Int32: rc = sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as Bool: rc = sqlite3_bind_int64(stmt, idx, v ? 1 : 0)
            case let v as Double: rc = sqlite3_bind_double(stmt, idx, v)
            case let v as String: rc = sqlite3_bind_text(stmt, idx, v, -1, SQLITE_TRANSIENT)
            case let v as Data:
                rc = v.withUnsafeBytes { sqlite3_bind_blob(stmt, idx, $0.baseAddress, Int32($0.count), SQLITE_TRANSIENT) }
            default:
                rc = sqlite3_bind_text(stmt, idx, "\(arg!)", -1, SQLITE_TRANSIENT)
            }
            if rc != SQLITE_OK { throw SQLiteError.step(db.errorMessage) }
        }
    }

    /// Ends the current query so the statement can be reused or its read lock released.
    public func reset() throws { sqlite3_reset(stmt) }

    /// Returns true when a row is available.
    public func step() throws -> Bool {
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_ROW { return true }
        if rc == SQLITE_DONE { return false }
        throw SQLiteError.step(db.errorMessage)
    }

    public func isNull(_ i: Int) -> Bool { sqlite3_column_type(stmt, Int32(i)) == SQLITE_NULL }
    public func int(_ i: Int) -> Int64 { sqlite3_column_int64(stmt, Int32(i)) }
    public func double(_ i: Int) -> Double { sqlite3_column_double(stmt, Int32(i)) }
    public func optDouble(_ i: Int) -> Double? { isNull(i) ? nil : double(i) }
    public func string(_ i: Int) -> String {
        guard let p = sqlite3_column_text(stmt, Int32(i)) else { return "" }
        return String(cString: p)
    }
    public func blob(_ i: Int) -> Data {
        let n = Int(sqlite3_column_bytes(stmt, Int32(i)))
        guard n > 0, let p = sqlite3_column_blob(stmt, Int32(i)) else { return Data() }
        return Data(bytes: p, count: n)
    }
}
