import Foundation
import SQLite3

/// A value coming out of (or going into) the Messages SQLite database.
public enum SQLiteValue: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    public var int64Value: Int64? {
        switch self {
        case .integer(let value): return value
        case .real(let value): return Int64(value)
        case .text(let value): return Int64(value)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .real(let value): return value
        case .integer(let value): return Double(value)
        case .text(let value): return Double(value)
        default: return nil
        }
    }

    public var stringValue: String? {
        switch self {
        case .text(let value): return value
        default: return nil
        }
    }
}

extension SQLiteValue: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case value
    }

    private enum Kind: String, Codable {
        case null, integer, real, text, blob
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .null:
            try container.encode(Kind.null, forKey: .type)
        case .integer(let value):
            try container.encode(Kind.integer, forKey: .type)
            try container.encode(value, forKey: .value)
        case .real(let value):
            try container.encode(Kind.real, forKey: .type)
            try container.encode(value, forKey: .value)
        case .text(let value):
            try container.encode(Kind.text, forKey: .type)
            try container.encode(value, forKey: .value)
        case .blob(let value):
            try container.encode(Kind.blob, forKey: .type)
            try container.encode(value, forKey: .value)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .type)
        switch kind {
        case .null:
            self = .null
        case .integer:
            self = .integer(try container.decode(Int64.self, forKey: .value))
        case .real:
            self = .real(try container.decode(Double.self, forKey: .value))
        case .text:
            self = .text(try container.decode(String.self, forKey: .value))
        case .blob:
            self = .blob(try container.decode(Data.self, forKey: .value))
        }
    }
}

public struct SQLiteError: Error, LocalizedError, Sendable {
    public let code: Int32
    public let message: String

    public init(code: Int32, message: String) {
        self.code = code
        self.message = message
    }

    public var errorDescription: String? { "\(message) (code \(code))" }

    public var isAuthorizationDenied: Bool {
        code == SQLITE_AUTH || message.localizedCaseInsensitiveContains("authorization denied")
    }

    public var isReadOnly: Bool { code == SQLITE_READONLY }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Messages installs triggers on attachment that call SQL functions only its own
/// process registers (`delete_attachment_path`, `before_delete_attachment_path`).
/// Without stubs, any DELETE from attachment fails with "no such function".
/// Messages Diet has already archived the file itself; these stubs let the trigger
/// run so its SQL side (sync tombstones) still happens.
private func sqliteNoopFunction(
    _ context: OpaquePointer?,
    _ argumentCount: Int32,
    _ arguments: UnsafeMutablePointer<OpaquePointer?>?
) {
    sqlite3_result_null(context)
}

/// A thin, read/write SQLite connection. Not thread-safe; use it on one thread at a time.
public final class SQLiteConnection {
    private var db: OpaquePointer?
    public let path: String

    public init(path: String, readOnly: Bool = false, createIfNeeded: Bool = false) throws {
        self.path = path
        var handle: OpaquePointer?
        let flags: Int32 = readOnly
            ? SQLITE_OPEN_READONLY
            : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX | (createIfNeeded ? SQLITE_OPEN_CREATE : 0))
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        if rc != SQLITE_OK {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Could not open database"
            if let handle { sqlite3_close_v2(handle) }
            throw SQLiteError(code: rc, message: message)
        }
        self.db = handle
        try? execute("PRAGMA busy_timeout=3000")
        try? execute("PRAGMA foreign_keys=OFF")
        registerCompatibilityFunctions()
    }

    private func registerCompatibilityFunctions() {
        guard let db else { return }
        sqlite3_create_function_v2(db, "delete_attachment_path", 1, SQLITE_UTF8, nil, sqliteNoopFunction, nil, nil, nil)
        sqlite3_create_function_v2(db, "before_delete_attachment_path", 2, SQLITE_UTF8, nil, sqliteNoopFunction, nil, nil, nil)
    }

    deinit {
        if let db { sqlite3_close_v2(db) }
    }

    private func lastError() -> SQLiteError {
        let code = sqlite3_errcode(db)
        let message = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "SQLite error"
        return SQLiteError(code: code, message: message)
    }

    private func bind(_ statement: OpaquePointer, _ params: [SQLiteValue]) throws {
        for (offset, value) in params.enumerated() {
            let index = Int32(offset + 1)
            let rc: Int32
            switch value {
            case .null:
                rc = sqlite3_bind_null(statement, index)
            case .integer(let number):
                rc = sqlite3_bind_int64(statement, index, number)
            case .real(let number):
                rc = sqlite3_bind_double(statement, index, number)
            case .text(let text):
                rc = text.utf8CString.withUnsafeBufferPointer { buffer in
                    sqlite3_bind_text(statement, index, buffer.baseAddress, Int32(buffer.count - 1), sqliteTransient)
                }
            case .blob(let data):
                if data.isEmpty {
                    rc = sqlite3_bind_zeroblob(statement, index, 0)
                } else {
                    rc = data.withUnsafeBytes { rawBuffer in
                        sqlite3_bind_blob(statement, index, rawBuffer.baseAddress, Int32(data.count), sqliteTransient)
                    }
                }
            }
            if rc != SQLITE_OK { throw lastError() }
        }
    }

    public func execute(_ sql: String, _ params: [SQLiteValue] = []) throws {
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK, let statement else { throw lastError() }
        defer { sqlite3_finalize(statement) }
        try bind(statement, params)

        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_DONE { return }
            if rc == SQLITE_ROW { continue }
            throw lastError()
        }
    }

    public func query(_ sql: String, _ params: [SQLiteValue] = []) throws -> [[String: SQLiteValue]] {
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK, let statement else { throw lastError() }
        defer { sqlite3_finalize(statement) }
        try bind(statement, params)

        var rows: [[String: SQLiteValue]] = []
        let columnCount = sqlite3_column_count(statement)

        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_DONE { break }
            if rc != SQLITE_ROW { throw lastError() }

            var row: [String: SQLiteValue] = [:]
            for index in 0..<columnCount {
                let name = String(cString: sqlite3_column_name(statement, index))
                let type = sqlite3_column_type(statement, index)
                let value: SQLiteValue
                switch type {
                case SQLITE_INTEGER:
                    value = .integer(sqlite3_column_int64(statement, index))
                case SQLITE_FLOAT:
                    value = .real(sqlite3_column_double(statement, index))
                case SQLITE_TEXT:
                    if let text = sqlite3_column_text(statement, index) {
                        let count = Int(sqlite3_column_bytes(statement, index))
                        value = .text(String(decoding: UnsafeBufferPointer(start: text, count: count), as: UTF8.self))
                    } else {
                        value = .null
                    }
                case SQLITE_BLOB:
                    if let bytes = sqlite3_column_blob(statement, index) {
                        let count = Int(sqlite3_column_bytes(statement, index))
                        value = .blob(Data(bytes: bytes, count: count))
                    } else {
                        value = .blob(Data())
                    }
                default:
                    value = .null
                }
                row[name] = value
            }
            rows.append(row)
        }
        return rows
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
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

    public func columns(of table: String) throws -> Set<String> {
        let rows = try query("PRAGMA table_info(\(table))")
        return Set(rows.compactMap { $0["name"]?.stringValue })
    }

    public func tableExists(_ table: String) throws -> Bool {
        let rows = try query(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
            [.text(table)]
        )
        return !rows.isEmpty
    }

    public var lastInsertRowID: Int64 {
        sqlite3_last_insert_rowid(db)
    }

    /// Makes a consistent, single-file copy of the database (including anything in the WAL).
    public func backup(to destination: URL) throws {
        try? FileManager.default.removeItem(at: destination)
        var destinationDB: OpaquePointer?
        let openCode = sqlite3_open_v2(
            destination.path,
            &destinationDB,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard openCode == SQLITE_OK, let destinationDB else {
            let message = destinationDB.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Could not create backup file"
            if let destinationDB { sqlite3_close_v2(destinationDB) }
            throw SQLiteError(code: openCode, message: message)
        }
        defer { sqlite3_close_v2(destinationDB) }

        guard let backup = sqlite3_backup_init(destinationDB, "main", db, "main") else {
            throw SQLiteError(code: sqlite3_errcode(destinationDB), message: "Could not start backup")
        }
        let stepCode = sqlite3_backup_step(backup, -1)
        sqlite3_backup_finish(backup)
        if stepCode != SQLITE_DONE {
            throw SQLiteError(code: stepCode, message: "Could not finish database backup")
        }
    }
}

public extension Dictionary where Key == String, Value == SQLiteValue {
    func int(_ key: String) -> Int64? { self[key]?.int64Value }
    func string(_ key: String) -> String? { self[key]?.stringValue }
    func double(_ key: String) -> Double? { self[key]?.doubleValue }
}
