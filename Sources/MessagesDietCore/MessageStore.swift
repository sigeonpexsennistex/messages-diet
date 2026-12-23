import Foundation

/// Reads a Messages `chat.db` snapshot without changing anything.
public final class MessageStore {
    public let dbURL: URL

    public init(dbURL: URL = MessageStore.defaultDatabaseURL) {
        self.dbURL = dbURL
    }

    public static var defaultDatabaseURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Messages/chat.db")
    }

    /// `attachment.filename` can be a full path or start with `~`. Always hand back a URL.
    public static func resolveAttachmentURL(_ filename: String) -> URL? {
        var path = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }

        if path.hasPrefix("file://"), let url = URL(string: path) {
            path = url.path
        }
        if path.hasPrefix("~/") {
            path = NSHomeDirectory() + String(path.dropFirst(1))
        } else if path == "~" {
            path = NSHomeDirectory()
        }
        if !path.hasPrefix("/") {
            path = NSHomeDirectory() + "/" + path
        }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    /// Cheap read test used for the Full Disk Access step.
    public func probeAccess() throws {
        let connection = try SQLiteConnection(path: dbURL.path)
        _ = try connection.query("SELECT COUNT(*) AS n FROM sqlite_master")
    }

    public func loadSnapshot() throws -> Snapshot {
        let connection = try SQLiteConnection(path: dbURL.path)

        let chatColumns = try connection.columns(of: "chat")
        let displayNameSQL = chatColumns.contains("display_name")
            ? "COALESCE(NULLIF(TRIM(c.display_name), ''), '')"
            : "''"
        let identifierSQL = chatColumns.contains("chat_identifier") ? "COALESCE(c.chat_identifier, '')" : "''"
        let serviceSQL = chatColumns.contains("service_name") ? "COALESCE(c.service_name, '')" : "''"

        let chatRows = try connection.query("""
            SELECT c.ROWID AS id,
                   \(displayNameSQL) AS display_name,
                   \(identifierSQL) AS chat_identifier,
                   \(serviceSQL) AS service
            FROM chat c
            """)

        var messageCounts: [Int64: Int] = [:]
        var lastDates: [Int64: Int64] = [:]
        if try connection.tableExists("chat_message_join"), try connection.tableExists("message") {
            let rows = try connection.query("""
                SELECT cmj.chat_id AS chat_id,
                       COUNT(DISTINCT cmj.message_id) AS message_count,
                       MAX(m.date) AS last_date
                FROM chat_message_join cmj
                LEFT JOIN message m ON m.ROWID = cmj.message_id
                GROUP BY cmj.chat_id
                """)
            for row in rows {
                guard let chatID = row.int("chat_id") else { continue }
                messageCounts[chatID] = Int(row.int("message_count") ?? 0)
                if let last = row.int("last_date") { lastDates[chatID] = last }
            }
        }

        let attachmentColumns = try connection.columns(of: "attachment")
        let filenameSQL = attachmentColumns.contains("filename") ? "COALESCE(filename, '')" : "''"
        let utiSQL = attachmentColumns.contains("uti") ? "COALESCE(uti, '')" : "''"
        let totalSQL = attachmentColumns.contains("total_bytes") ? "COALESCE(total_bytes, 0)" : "0"
        let createdSQL = attachmentColumns.contains("created_date") ? "COALESCE(created_date, 0)" : "0"

        let attachmentRows = try connection.query("""
            SELECT ROWID AS id,
                   \(filenameSQL) AS filename,
                   \(utiSQL) AS uti,
                   \(totalSQL) AS total_bytes,
                   \(createdSQL) AS created_date
            FROM attachment
            """)

        var chatIDsByAttachment: [Int64: Set<Int64>] = [:]
        if try connection.tableExists("message_attachment_join"), try connection.tableExists("chat_message_join") {
            let rows = try connection.query("""
                SELECT cmj.chat_id AS chat_id, maj.attachment_id AS attachment_id
                FROM chat_message_join cmj
                JOIN message_attachment_join maj ON maj.message_id = cmj.message_id
                """)
            for row in rows {
                guard let attachmentID = row.int("attachment_id"), let chatID = row.int("chat_id") else { continue }
                chatIDsByAttachment[attachmentID, default: []].insert(chatID)
            }
        }

        let fileManager = FileManager.default
        var attachments: [Attachment] = []
        attachments.reserveCapacity(attachmentRows.count)
        for row in attachmentRows {
            guard let id = row.int("id") else { continue }
            let filename = row.string("filename") ?? ""
            let uti = row.string("uti") ?? ""
            let url = MessageStore.resolveAttachmentURL(filename)

            var exists = false
            var fileBytes: Int64 = 0
            if let url {
                if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                   values.isRegularFile == true {
                    exists = true
                    fileBytes = Int64(values.fileSize ?? 0)
                }
            }
            _ = fileManager

            var chatIDs = chatIDsByAttachment[id] ?? []
            if chatIDs.isEmpty { chatIDs.insert(ChatSummary.unlinkedAttachmentsID) }
            attachments.append(Attachment(
                id: id,
                filename: filename,
                url: url,
                uti: uti,
                totalBytes: row.int("total_bytes") ?? 0,
                fileBytes: fileBytes,
                existsOnDisk: exists,
                createdDate: messagesDate(row.int("created_date")),
                chatIDs: chatIDs
            ))
        }

        var attachmentCountByChat: [Int64: Int] = [:]
        var attachmentBytesByChat: [Int64: Int64] = [:]
        for attachment in attachments {
            for chatID in attachment.chatIDs {
                attachmentCountByChat[chatID, default: 0] += 1
                attachmentBytesByChat[chatID, default: 0] += attachment.size
            }
        }

        var chats: [ChatSummary] = []
        for row in chatRows {
            guard let id = row.int("id") else { continue }
            let count = attachmentCountByChat[id] ?? 0
            guard count > 0 else { continue }

            let displayName = (row.string("display_name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let identifier = (row.string("chat_identifier") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = !displayName.isEmpty ? displayName : (!identifier.isEmpty ? identifier : "Unknown conversation")
            let service = (row.string("service") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            chats.append(ChatSummary(
                id: id,
                name: name,
                service: service,
                messageCount: messageCounts[id] ?? 0,
                attachmentCount: count,
                attachmentBytes: attachmentBytesByChat[id] ?? 0,
                lastMessageDate: messagesDate(lastDates[id])
            ))
        }

        // Attachment rows can outlive the message that linked them (Messages
        // leaves them behind when a message is deleted). They still count toward
        // the header, so give them a place in the list instead of hiding them.
        if let count = attachmentCountByChat[ChatSummary.unlinkedAttachmentsID], count > 0 {
            chats.append(ChatSummary(
                id: ChatSummary.unlinkedAttachmentsID,
                name: "Unlinked attachments",
                service: "",
                messageCount: 0,
                attachmentCount: count,
                attachmentBytes: attachmentBytesByChat[ChatSummary.unlinkedAttachmentsID] ?? 0,
                lastMessageDate: nil
            ))
        }

        chats.sort {
            if $0.attachmentBytes != $1.attachmentBytes { return $0.attachmentBytes > $1.attachmentBytes }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        attachments.sort {
            if $0.size != $1.size { return $0.size > $1.size }
            return $0.id < $1.id
        }

        let total = attachments.reduce(Int64(0)) { $0 + $1.size }
        return Snapshot(chats: chats, attachments: attachments, totalAttachmentBytes: total)
    }
}
