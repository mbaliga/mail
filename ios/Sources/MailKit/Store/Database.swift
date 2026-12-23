import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

/// The few calls of SQLite this app needs, on the system's own library. Safe from any thread: one at a time.
final class Database: @unchecked Sendable {
    enum Value: Equatable {
        case null, int(Int64), text(String), blob(Data)

        var int: Int64 { if case .int(let i) = self { return i } else { return 0 } }
        var optInt: Int64? { if case .int(let i) = self { return i } else { return nil } }
        var optText: String? { if case .text(let t) = self { return t } else { return nil } }
        var text: String { optText ?? "" }
        var data: Data { if case .blob(let d) = self { return d } else { return Data() } }

        // Each by its own name: a long row of values is then quick for the compiler to read.
        static func ref(_ v: Int64?) -> Value { v.map { .int($0) } ?? .null }
        static func whole(_ v: Int?) -> Value { v.map { .int(Int64($0)) } ?? .null }
        static func flag(_ v: Bool) -> Value { .int(v ? 1 : 0) }
        static func words(_ v: String?) -> Value { v.map { .text($0) } ?? .null }
    }

    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    /// SQLite copies what it is given.
    private static let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(_ path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else { throw failure() }
        sqlite3_busy_timeout(db, 5000)
        try batch("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;")
    }

    deinit { sqlite3_close_v2(db) }

    private func failure() -> MailError { .store(db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "it could not be opened") }

    func batch(_ sql: String) throws {
        try lock.withLock { guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() } }
    }

    @discardableResult
    func rows(_ sql: String, _ args: [Value] = []) throws -> [[Value]] {
        try lock.withLock {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw failure() }
            defer { sqlite3_finalize(st) }
            for (n, a) in args.enumerated() {
                let i = Int32(n + 1)
                switch a {
                case .null: sqlite3_bind_null(st, i)
                case .int(let v): sqlite3_bind_int64(st, i, v)
                case .text(let t):
                    var t = t
                    t.withUTF8 { p in _ = p.withMemoryRebound(to: CChar.self) { sqlite3_bind_text(st, i, $0.baseAddress ?? UnsafePointer(bitPattern: 1), Int32($0.count), Self.copy) } }
                case .blob(let d): d.withUnsafeBytes { p in _ = sqlite3_bind_blob(st, i, p.baseAddress ?? UnsafeRawPointer(bitPattern: 1), Int32(p.count), Self.copy) }
                }
            }
            var out: [[Value]] = []
            while true {
                let rc = sqlite3_step(st)
                if rc == SQLITE_DONE { return out }
                guard rc == SQLITE_ROW else { throw failure() }
                out.append((0..<sqlite3_column_count(st)).map { i in
                    switch sqlite3_column_type(st, i) {
                    case SQLITE_INTEGER: return .int(sqlite3_column_int64(st, i))
                    case SQLITE_NULL: return .null
                    case SQLITE_BLOB:
                        guard let p = sqlite3_column_blob(st, i) else { return .blob(Data()) }
                        return .blob(Data(bytes: p, count: Int(sqlite3_column_bytes(st, i))))
                    default:
                        guard let p = sqlite3_column_text(st, i) else { return .text("") }
                        return .text(String(decoding: UnsafeBufferPointer(start: p, count: Int(sqlite3_column_bytes(st, i))), as: UTF8.self))
                    }
                })
            }
        }
    }

    /// Answers how many rows it changed.
    @discardableResult
    func run(_ sql: String, _ args: [Value] = []) throws -> Int {
        try lock.withLock {
            try rows(sql, args)
            return Int(sqlite3_changes(db))
        }
    }

    func insert(_ sql: String, _ args: [Value] = []) throws -> Int64 {
        try lock.withLock {
            try rows(sql, args)
            return sqlite3_last_insert_rowid(db)
        }
    }

    /// All of it or none of it, with nobody else in between.
    @discardableResult
    func together<T>(_ f: () throws -> T) throws -> T {
        try lock.withLock {
            try batch("SAVEPOINT s")
            do {
                let v = try f()
                try batch("RELEASE s")
                return v
            } catch {
                try? batch("ROLLBACK TO s; RELEASE s")
                throw error
            }
        }
    }
}
