#if os(tvOS)
import Foundation
import SQLite3

struct LiveTVSQLiteError: Error, CustomStringConvertible {
    let code: Int32
    let message: String
    var description: String { "SQLite \(code): \(message)" }

    var isCorruption: Bool { code == SQLITE_CORRUPT || code == SQLITE_NOTADB }
}

/// SQLite's "copy this text now" destructor.
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// A minimal wrapper around one SQLite connection. Not thread-safe on its
/// own: `LiveTVStore` (an actor) is its only owner.
final class LiveTVSQLite {
    private(set) var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]

    init(path: String) throws {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(db)
            throw LiveTVSQLiteError(code: rc, message: message)
        }
        handle = db
        sqlite3_busy_timeout(db, 2_000)
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close(handle)
    }

    func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &error)
        if rc != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? lastMessage
            sqlite3_free(error)
            throw LiveTVSQLiteError(code: rc, message: message)
        }
    }

    /// Runs `body` in one transaction; rolls back if it throws.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    /// Executes a statement once for its side effects.
    func run(_ sql: String, _ values: [LiveTVSQLValue] = []) throws {
        let statement = try prepared(sql)
        try bind(values, to: statement)
        defer { sqlite3_reset(statement) }
        let rc = sqlite3_step(statement)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else { throw error(rc) }
    }

    /// Executes a query and maps each row.
    func query<T>(_ sql: String, _ values: [LiveTVSQLValue] = [], map: (LiveTVSQLRow) throws -> T) throws -> [T] {
        let statement = try prepared(sql)
        try bind(values, to: statement)
        defer { sqlite3_reset(statement) }
        var rows: [T] = []
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw error(rc) }
            rows.append(try map(LiveTVSQLRow(statement: statement)))
        }
        return rows
    }

    func scalarInt(_ sql: String, _ values: [LiveTVSQLValue] = []) throws -> Int64? {
        try query(sql, values) { $0.isNull(0) ? nil : $0.int64(0) }.first ?? nil
    }

    var changes: Int { Int(sqlite3_changes(handle)) }

    private var lastMessage: String { handle.map { String(cString: sqlite3_errmsg($0)) } ?? "no connection" }

    private func error(_ rc: Int32) -> LiveTVSQLiteError {
        LiveTVSQLiteError(code: rc, message: lastMessage)
    }

    private func prepared(_ sql: String) throws -> OpaquePointer {
        if let cached = statements[sql] { return cached }
        var statement: OpaquePointer?
        let rc = sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &statement, nil)
        guard rc == SQLITE_OK, let statement else { throw error(rc) }
        statements[sql] = statement
        return statement
    }

    private func bind(_ values: [LiveTVSQLValue], to statement: OpaquePointer) throws {
        sqlite3_clear_bindings(statement)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let rc: Int32
            switch value {
            case .null: rc = sqlite3_bind_null(statement, index)
            case .int(let v): rc = sqlite3_bind_int64(statement, index, v)
            case .double(let v): rc = sqlite3_bind_double(statement, index, v)
            case .text(let v): rc = sqlite3_bind_text(statement, index, v, -1, SQLITE_TRANSIENT)
            }
            guard rc == SQLITE_OK else { throw error(rc) }
        }
    }
}

enum LiveTVSQLValue: Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)

    static func integer(_ v: Int) -> LiveTVSQLValue { .int(Int64(v)) }
    static func bool(_ v: Bool) -> LiveTVSQLValue { .int(v ? 1 : 0) }
    static func optionalText(_ v: String?) -> LiveTVSQLValue { v.map(LiveTVSQLValue.text) ?? .null }
    static func optionalInt(_ v: Int?) -> LiveTVSQLValue { v.map { .int(Int64($0)) } ?? .null }
    static func date(_ v: Date) -> LiveTVSQLValue { .int(Int64(v.timeIntervalSince1970.rounded())) }
    static func optionalDate(_ v: Date?) -> LiveTVSQLValue { v.map(LiveTVSQLValue.date) ?? .null }
}

struct LiveTVSQLRow {
    let statement: OpaquePointer

    func isNull(_ i: Int32) -> Bool { sqlite3_column_type(statement, i) == SQLITE_NULL }
    func int64(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
    func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(statement, i)) }
    func bool(_ i: Int32) -> Bool { sqlite3_column_int64(statement, i) != 0 }
    func double(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }

    func text(_ i: Int32) -> String {
        guard let c = sqlite3_column_text(statement, i) else { return "" }
        return String(cString: c)
    }

    func optionalText(_ i: Int32) -> String? { isNull(i) ? nil : text(i) }
    func optionalInt(_ i: Int32) -> Int? { isNull(i) ? nil : int(i) }
    func date(_ i: Int32) -> Date { Date(timeIntervalSince1970: TimeInterval(int64(i))) }
    func optionalDate(_ i: Int32) -> Date? { isNull(i) ? nil : date(i) }
}
#endif
