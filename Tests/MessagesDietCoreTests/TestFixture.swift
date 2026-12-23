import Foundation
@testable import MessagesDietCore

struct TestFixture {
    let root: URL
    let dbURL: URL
    let attachmentsDirectory: URL
    let videoData: Data
    let photoData: Data
    let uniqueData: Data
    let missingBytes: Int64

    init() throws {
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/md-tests", isDirectory: true)
        root = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        attachmentsDirectory = root.appendingPathComponent("Attachments", isDirectory: true)
        dbURL = root.appendingPathComponent("chat.db")
        let manager = FileManager.default
        try manager.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)
        try manager.createDirectory(at: base, withIntermediateDirectories: true)

        videoData = Data(repeating: 0xAB, count: 4 * 1024 * 1024)
        photoData = Data(repeating: 0x5C, count: 1 * 1024 * 1024 + 321)
        uniqueData = Data((0..<120_000).map { UInt8(truncatingIfNeeded: $0) })
        missingBytes = 12_345

        let connection = try SQLiteConnection(path: dbURL.path, createIfNeeded: true)
        try connection.execute("PRAGMA journal_mode=WAL")

        try connection.execute("""
            CREATE TABLE chat (
                ROWID INTEGER PRIMARY KEY AUTOINCREMENT,
                guid TEXT,
                chat_identifier TEXT,
                service_name TEXT,
                display_name TEXT
            )
            """)
        try connection.execute("""
            CREATE TABLE handle (
                ROWID INTEGER PRIMARY KEY AUTOINCREMENT,
                id TEXT,
                service TEXT
            )
            """)
        try connection.execute("""
            CREATE TABLE message (
                ROWID INTEGER PRIMARY KEY AUTOINCREMENT,
                guid TEXT,
                text TEXT,
                handle_id INTEGER DEFAULT 0,
                date INTEGER,
                is_from_me INTEGER DEFAULT 0
            )
            """)
        try connection.execute("""
            CREATE TABLE attachment (
                ROWID INTEGER PRIMARY KEY AUTOINCREMENT,
                guid TEXT,
                created_date INTEGER DEFAULT 0,
                filename TEXT,
                uti TEXT,
                mime_type TEXT,
                transfer_state INTEGER DEFAULT 0,
                total_bytes INTEGER DEFAULT 0,
                is_outgoing INTEGER DEFAULT 0
            )
            """)
        try connection.execute("""
            CREATE TABLE chat_message_join (
                chat_id INTEGER,
                message_id INTEGER,
                PRIMARY KEY (chat_id, message_id)
            )
            """)
        try connection.execute("""
            CREATE TABLE message_attachment_join (
                message_id INTEGER,
                attachment_id INTEGER,
                PRIMARY KEY (message_id, attachment_id)
            )
            """)
        try connection.execute("CREATE TABLE chat_handle_join (chat_id INTEGER, handle_id INTEGER)")

        try connection.execute("INSERT INTO chat (ROWID, guid, chat_identifier, service_name, display_name) VALUES (1, 'c1', '+15551230001', 'iMessage', '')")
        try connection.execute("INSERT INTO chat (ROWID, guid, chat_identifier, service_name, display_name) VALUES (2, 'c2', 'group-abc', 'iMessage', 'Family Group')")
        try connection.execute("INSERT INTO chat (ROWID, guid, chat_identifier, service_name, display_name) VALUES (3, 'c3', '+15551230003', 'iMessage', '')")
        try connection.execute("INSERT INTO chat (ROWID, guid, chat_identifier, service_name, display_name) VALUES (4, 'c4', '+15551230004', 'SMS', '')")

        let now = Int64(Date().timeIntervalSinceReferenceDate * 1_000_000_000)
        for index in 1...7 {
            try connection.execute(
                "INSERT INTO message (ROWID, guid, text, date) VALUES (?, ?, ?, ?)",
                [.integer(Int64(index)), .text("message-\(index)"), .text("text \(index)"), .integer(now - Int64(index) * 1_000_000_000)]
            )
        }

        for (chatID, messageID) in [(1, 1), (1, 2), (1, 3), (2, 4), (2, 5), (4, 6), (3, 7)] {
            try connection.execute(
                "INSERT INTO chat_message_join (chat_id, message_id) VALUES (?, ?)",
                [.integer(Int64(chatID)), .integer(Int64(messageID))]
            )
        }

        var attachmentID: Int64 = 0
        func addAttachment(fileName: String, data: Data?, totalBytes: Int64, uti: String) throws -> Int64 {
            attachmentID += 1
            var filename: String
            if let data {
                let url = attachmentsDirectory.appendingPathComponent("\(attachmentID)_\(fileName)")
                try data.write(to: url)
                filename = url.path
            } else {
                filename = attachmentsDirectory.appendingPathComponent("missing_\(attachmentID).png").path
            }
            try connection.execute("""
                INSERT INTO attachment (ROWID, guid, created_date, filename, uti, mime_type, total_bytes)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """, [
                    .integer(attachmentID),
                    .text("att-\(attachmentID)"),
                    .integer(now - attachmentID * 1_000_000),
                    .text(filename),
                    .text(uti),
                    .text("application/octet-stream"),
                    .integer(totalBytes)
                ])
            return attachmentID
        }

        func link(message: Int64, attachment: Int64) throws {
            try connection.execute(
                "INSERT INTO message_attachment_join (message_id, attachment_id) VALUES (?, ?)",
                [.integer(message), .integer(attachment)]
            )
        }

        // Three copies of the same 4 MB video, spread across two chats.
        let video1 = try addAttachment(fileName: "video.mov", data: videoData, totalBytes: Int64(videoData.count), uti: "com.apple.quicktime-movie")
        let video2 = try addAttachment(fileName: "copy-of-video.mov", data: videoData, totalBytes: Int64(videoData.count), uti: "com.apple.quicktime-movie")
        let video3 = try addAttachment(fileName: "video-again.mov", data: videoData, totalBytes: Int64(videoData.count), uti: "com.apple.quicktime-movie")
        try link(message: 1, attachment: video1)
        try link(message: 4, attachment: video2)
        try link(message: 3, attachment: video3)

        // Two copies of the same photo.
        let photo1 = try addAttachment(fileName: "photo.heic", data: photoData, totalBytes: Int64(photoData.count), uti: "public.heic")
        let photo2 = try addAttachment(fileName: "photo-dup.heic", data: photoData, totalBytes: Int64(photoData.count), uti: "public.heic")
        try link(message: 2, attachment: photo1)
        try link(message: 4, attachment: photo2)

        // One unique attachment.
        let unique = try addAttachment(fileName: "receipt.pdf", data: uniqueData, totalBytes: Int64(uniqueData.count), uti: "com.adobe.pdf")
        try link(message: 1, attachment: unique)

        // One record whose file is not on this Mac (iCloud stub / deleted manually).
        let missing = try addAttachment(fileName: "missing.png", data: nil, totalBytes: missingBytes, uti: "public.png")
        try link(message: 6, attachment: missing)

        _ = (video1, video2, video3, photo1, photo2, unique, missing)
    }
}
