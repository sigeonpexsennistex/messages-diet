import Foundation

public struct FileMove: Codable, Hashable, Sendable {
    public let attachmentID: Int64
    public let originalPath: String
    public let archivePath: String

    public init(attachmentID: Int64, originalPath: String, archivePath: String) {
        self.attachmentID = attachmentID
        self.originalPath = originalPath
        self.archivePath = archivePath
    }
}

public struct RemovalRecord: Codable, Identifiable, Sendable {
    public let id: String
    public let createdAt: Date
    public let backupPath: String
    public let archiveDirectory: String
    public let attachmentRows: [[String: SQLiteValue]]
    public let joinRows: [[String: SQLiteValue]]
    public let fileMoves: [FileMove]
    public let removedCount: Int
    public let removedBytes: Int64
}

public struct StoredRemoval: Sendable, Identifiable {
    public let record: RemovalRecord
    public let fileURL: URL
    public var id: String { record.id }
}

public struct RemovalOutcome: Sendable {
    public let record: RemovalRecord
    public let recordURL: URL
    public let skipped: [String]
}

public struct UndoOutcome: Sendable {
    public let restoredRows: Int
    public let restoredFiles: Int
    public let skipped: [String]
}

public enum CleanerError: Error, LocalizedError {
    case noAttachments
    case recordWriteFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noAttachments:
            return "Nothing was selected to remove."
        case .recordWriteFailed(let detail):
            return "Could not write the undo record: \(detail)"
        }
    }
}

/// Archives attachment files, removes their database rows (never the message text), and
/// keeps a record that can put both back.
public final class Cleaner {
    public let dbURL: URL
    public let supportDirectory: URL

    public init(dbURL: URL = MessageStore.defaultDatabaseURL, supportDirectory: URL = Cleaner.defaultSupportDirectory) {
        self.dbURL = dbURL
        self.supportDirectory = supportDirectory
    }

    public static var defaultSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("MessagesDiet", isDirectory: true)
    }

    public var backupsDirectory: URL { supportDirectory.appendingPathComponent("Backups", isDirectory: true) }
    public var archivesDirectory: URL { supportDirectory.appendingPathComponent("Archive", isDirectory: true) }
    public var removalsDirectory: URL { supportDirectory.appendingPathComponent("Removals", isDirectory: true) }
    public var undoneDirectory: URL { removalsDirectory.appendingPathComponent("Undone", isDirectory: true) }

    private func prepareDirectory(_ url: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private func makeBatchName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date()) + "-" + String(UUID().uuidString.prefix(6))
    }

    // MARK: - Remove

    public func remove(_ attachments: [Attachment]) throws -> RemovalOutcome {
        var seen: Set<Int64> = []
        let chosen = attachments.filter { seen.insert($0.id).inserted }
        guard !chosen.isEmpty else { throw CleanerError.noAttachments }

        let manager = FileManager.default
        let batch = makeBatchName()
        let backupDirectory = backupsDirectory.appendingPathComponent(batch, isDirectory: true)
        let archiveDirectory = archivesDirectory.appendingPathComponent(batch, isDirectory: true)

        try prepareDirectory(supportDirectory)
        try prepareDirectory(backupsDirectory)
        try prepareDirectory(archiveDirectory)
        try prepareDirectory(removalsDirectory)
        try prepareDirectory(backupDirectory)

        let connection = try SQLiteConnection(path: dbURL.path)
        let backupURL = backupDirectory.appendingPathComponent("chat.db")
        try connection.backup(to: backupURL)

        let ids = chosen.map { $0.id }.sorted()
        let requestedIDs = Set(ids)

        var attachmentRows: [[String: SQLiteValue]] = []
        var joinRows: [[String: SQLiteValue]] = []
        for chunk in ids.chunked(into: 400) {
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let params = chunk.map { SQLiteValue.integer($0) }
            attachmentRows += try connection.query("SELECT * FROM attachment WHERE ROWID IN (\(placeholders))", params)
            joinRows += try connection.query("SELECT * FROM message_attachment_join WHERE attachment_id IN (\(placeholders))", params)
        }

        // Move files into the archive first. If a move fails, leave that attachment alone.
        var idsToDelete = requestedIDs
        var moves: [FileMove] = []
        var skipped: [String] = []

        for attachment in chosen {
            guard attachment.existsOnDisk, let url = attachment.url else { continue }
            let candidateName = "\(attachment.id)_\(url.lastPathComponent)"
            let archiveURL = archiveDirectory.appendingPathComponent(candidateName)
            do {
                try manager.createDirectory(at: archiveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.moveItem(at: url, to: archiveURL)
                moves.append(FileMove(attachmentID: attachment.id, originalPath: url.path, archivePath: archiveURL.path))
            } catch {
                idsToDelete.remove(attachment.id)
                skipped.append("\(attachment.displayName): \(error.localizedDescription)")
            }
        }
        idsToDelete = idsToDelete.filter { id in
            attachmentRows.contains { $0["ROWID"]?.int64Value == id }
        }
        let keptIDs = idsToDelete
        let keptMoves = moves.filter { keptIDs.contains($0.attachmentID) }

        let messageColumns = (try? connection.columns(of: "message")) ?? []
        let hasCacheFlag = messageColumns.contains("cache_has_attachments")
        let affectedMessageIDs = Set(joinRows.compactMap { $0["message_id"]?.int64Value })

        do {
            try connection.transaction {
                for chunk in idsToDelete.sorted().chunked(into: 400) {
                    let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                    let params = chunk.map { SQLiteValue.integer($0) }
                    try connection.execute("DELETE FROM message_attachment_join WHERE attachment_id IN (\(placeholders))", params)
                    try connection.execute("DELETE FROM attachment WHERE ROWID IN (\(placeholders))", params)
                }
                // The real chat.db caches "this message has attachments" in this column.
                // The delete trigger does not clear it, so set it ourselves for messages
                // that now have no attachments left.
                if hasCacheFlag {
                    for chunk in affectedMessageIDs.sorted().chunked(into: 400) {
                        let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                        let params = chunk.map { SQLiteValue.integer($0) }
                        try connection.execute("""
                            UPDATE message SET cache_has_attachments = 0
                            WHERE ROWID IN (\(placeholders))
                              AND cache_has_attachments != 0
                              AND NOT EXISTS (
                                SELECT 1 FROM message_attachment_join WHERE message_id = message.ROWID
                              )
                            """, params)
                    }
                }
            }
        } catch {
            // Put the archived files back so the database and disk agree again.
            for move in keptMoves.reversed() {
                try? manager.moveItem(
                    at: URL(fileURLWithPath: move.archivePath),
                    to: URL(fileURLWithPath: move.originalPath)
                )
            }
            throw error
        }

        let keptAttachmentRows = attachmentRows.filter { row in
            guard let id = row["ROWID"]?.int64Value else { return false }
            return keptIDs.contains(id)
        }
        let keptJoinRows = joinRows.filter { row in
            guard let attachmentID = row["attachment_id"]?.int64Value else { return false }
            return keptIDs.contains(attachmentID)
        }
        let removedBytes = chosen
            .filter { keptIDs.contains($0.id) }
            .reduce(Int64(0)) { $0 + $1.fileBytes }

        let record = RemovalRecord(
            id: batch,
            createdAt: Date(),
            backupPath: backupURL.path,
            archiveDirectory: archiveDirectory.path,
            attachmentRows: keptAttachmentRows,
            joinRows: keptJoinRows,
            fileMoves: keptMoves,
            removedCount: keptIDs.count,
            removedBytes: removedBytes
        )

        let recordURL = removalsDirectory.appendingPathComponent("\(batch).json")
        do {
            try encode(record).write(to: recordURL, options: .atomic)
        } catch {
            skipped.append("The removal happened, but its undo record could not be saved: \(error.localizedDescription)")
        }

        return RemovalOutcome(record: record, recordURL: recordURL, skipped: skipped)
    }

    // MARK: - Undo

    /// Every still-restorable removal batch, newest first. The toolbar undo is
    /// just the first entry; History can restore any of the others.
    public func allRemovals() -> [StoredRemoval] {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(
            at: removalsDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var stored: [StoredRemoval] = []
        for url in files where url.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: url), let record = decode(data) else { continue }
            stored.append(StoredRemoval(record: record, fileURL: url))
        }
        // Sort by the record's own date, not the JSON file's modification date.
        stored.sort {
            if $0.record.createdAt != $1.record.createdAt { return $0.record.createdAt > $1.record.createdAt }
            return $0.record.id > $1.record.id
        }
        return stored
    }

    public func latestRemoval() -> StoredRemoval? {
        allRemovals().first
    }

    public func undo(_ stored: StoredRemoval) throws -> UndoOutcome {
        let manager = FileManager.default
        let record = stored.record
        var restoredFiles = 0
        var skipped: [String] = []

        // Bring the files back first.
        for move in record.fileMoves {
            let archiveURL = URL(fileURLWithPath: move.archivePath)
            let originalURL = URL(fileURLWithPath: move.originalPath)
            guard manager.fileExists(atPath: archiveURL.path) else { continue }
            if manager.fileExists(atPath: originalURL.path) {
                skipped.append("Left the existing file in place: \(originalURL.path)")
                continue
            }
            do {
                try manager.createDirectory(at: originalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.moveItem(at: archiveURL, to: originalURL)
                restoredFiles += 1
            } catch {
                skipped.append("Could not restore \(originalURL.lastPathComponent): \(error.localizedDescription)")
            }
        }

        let connection = try SQLiteConnection(path: dbURL.path)
        do {
            try connection.transaction {
                for row in record.attachmentRows {
                    try insert(row: row, into: "attachment", connection: connection)
                }
                for row in record.joinRows {
                    try insert(row: row, into: "message_attachment_join", connection: connection, orIgnore: true)
                }
                // The real schema's delete trigger records a tombstone so iCloud
                // deletes the attachment. If we are putting it back, remove that tombstone.
                if try connection.tableExists("sync_deleted_attachments") {
                    let guids = record.attachmentRows.compactMap { $0["guid"]?.stringValue }
                    for chunk in guids.chunked(into: 200) {
                        let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                        try connection.execute(
                            "DELETE FROM sync_deleted_attachments WHERE guid IN (\(placeholders))",
                            chunk.map { SQLiteValue.text($0) }
                        )
                    }
                }
            }
        } catch {
            // A failed undo goes back to the archived state.
            for move in record.fileMoves {
                let archiveURL = URL(fileURLWithPath: move.archivePath)
                let originalURL = URL(fileURLWithPath: move.originalPath)
                if manager.fileExists(atPath: originalURL.path), !manager.fileExists(atPath: archiveURL.path) {
                    try? manager.createDirectory(at: archiveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? manager.moveItem(at: originalURL, to: archiveURL)
                }
            }
            throw error
        }

        try? manager.createDirectory(at: undoneDirectory, withIntermediateDirectories: true)
        let doneURL = undoneDirectory.appendingPathComponent(stored.fileURL.lastPathComponent)
        try? manager.removeItem(at: doneURL)
        try? manager.moveItem(at: stored.fileURL, to: doneURL)

        return UndoOutcome(restoredRows: record.attachmentRows.count, restoredFiles: restoredFiles, skipped: skipped)
    }

    // MARK: - Helpers

    private func insert(
        row: [String: SQLiteValue],
        into table: String,
        connection: SQLiteConnection,
        orIgnore: Bool = false
    ) throws {
        let columns = row.keys.sorted()
        guard !columns.isEmpty else { return }
        let columnList = columns.map(quoteIdentifier).joined(separator: ", ")
        let placeholders = Array(repeating: "?", count: columns.count).joined(separator: ", ")
        let verb = orIgnore ? "INSERT OR IGNORE" : "INSERT"
        let sql = "\(verb) INTO \(quoteIdentifier(table)) (\(columnList)) VALUES (\(placeholders))"
        try connection.execute(sql, columns.map { row[$0] ?? .null })
    }

    private func encode(_ record: RemovalRecord) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(record)
    }

    private func decode(_ data: Data) -> RemovalRecord? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RemovalRecord.self, from: data)
    }
}

private func quoteIdentifier(_ name: String) -> String {
    "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        var result: [[Element]] = []
        var index = 0
        while index < count {
            let end = Swift.min(index + size, count)
            result.append(Array(self[index..<end]))
            index += size
        }
        return result
    }
}
