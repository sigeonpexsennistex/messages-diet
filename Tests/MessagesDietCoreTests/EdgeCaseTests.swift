import XCTest
@testable import MessagesDietCore

final class EdgeCaseTests: XCTestCase {
    func testRemovalUndoRoundTripsExtraColumnsAndBlobs() throws {
        let fixture = try TestFixture()
        let connection = try SQLiteConnection(path: fixture.dbURL.path)
        try connection.execute("ALTER TABLE attachment ADD COLUMN user_info BLOB")
        try connection.execute("ALTER TABLE attachment ADD COLUMN ck_record_id TEXT")
        try connection.execute("ALTER TABLE attachment ADD COLUMN hide_attachment INTEGER DEFAULT 0")

        let blob = Data([0x00, 0xFF, 0x10, 0x7F, 0x00, 0xAB])
        try connection.execute(
            "UPDATE attachment SET user_info = ?, ck_record_id = 'rec-2', hide_attachment = 1 WHERE ROWID = 2",
            [.blob(blob)]
        )

        let store = MessageStore(dbURL: fixture.dbURL)
        let cleaner = Cleaner(dbURL: fixture.dbURL, supportDirectory: fixture.root.appendingPathComponent("support-blob"))
        let target = try XCTUnwrap(try store.loadSnapshot().attachments.first { $0.id == 2 })

        let outcome = try cleaner.remove([target])
        XCTAssertEqual(outcome.record.removedCount, 1)

        // The backup must still contain the original attachment row.
        let backup = try SQLiteConnection(path: outcome.record.backupPath)
        let backedUp = try backup.query("SELECT user_info FROM attachment WHERE ROWID = 2").first
        XCTAssertEqual(backedUp?["user_info"], .blob(blob))

        XCTAssertNil(try store.loadSnapshot().attachments.first { $0.id == 2 })

        let undo = try cleaner.undo(try XCTUnwrap(cleaner.latestRemoval()))
        XCTAssertEqual(undo.restoredRows, 1)

        let check = try SQLiteConnection(path: fixture.dbURL.path)
        let row = try XCTUnwrap(check.query("SELECT user_info, ck_record_id, hide_attachment FROM attachment WHERE ROWID = 2").first)
        XCTAssertEqual(row["user_info"], .blob(blob))
        XCTAssertEqual(row.string("ck_record_id"), "rec-2")
        XCTAssertEqual(row.int("hide_attachment"), 1)
    }

    func testRepeatedLinksToSameAttachmentCountOncePerChat() throws {
        let fixture = try TestFixture()
        let connection = try SQLiteConnection(path: fixture.dbURL.path)
        try connection.execute("INSERT INTO message_attachment_join (message_id, attachment_id) VALUES (2, 1)")

        let snapshot = try MessageStore(dbURL: fixture.dbURL).loadSnapshot()
        let mom = try XCTUnwrap(snapshot.chats.first { $0.name == "+15551230001" })
        XCTAssertEqual(mom.attachmentCount, 4)
        XCTAssertEqual(mom.attachmentBytes, 9_557_505)
        XCTAssertEqual(snapshot.attachments.filter { $0.id == 1 }.count, 1)
    }

    func testEmptyDatabaseProducesAnEmptySnapshot() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/md-tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let dbURL = root.appendingPathComponent("chat.db")
        let connection = try SQLiteConnection(path: dbURL.path, createIfNeeded: true)
        try connection.execute("CREATE TABLE chat (ROWID INTEGER PRIMARY KEY, chat_identifier TEXT, display_name TEXT, service_name TEXT)")
        try connection.execute("CREATE TABLE attachment (ROWID INTEGER PRIMARY KEY, filename TEXT, uti TEXT, total_bytes INTEGER, created_date INTEGER)")
        try connection.execute("CREATE TABLE message (ROWID INTEGER PRIMARY KEY, date INTEGER)")
        try connection.execute("CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER)")
        try connection.execute("CREATE TABLE message_attachment_join (message_id INTEGER, attachment_id INTEGER)")

        let snapshot = try MessageStore(dbURL: dbURL).loadSnapshot()
        XCTAssertTrue(snapshot.chats.isEmpty)
        XCTAssertTrue(snapshot.attachments.isEmpty)
        XCTAssertEqual(snapshot.totalAttachmentBytes, 0)
    }

    func testCollapseStillWorksWhenOneDuplicateFileDisappears() throws {
        let fixture = try TestFixture()
        let store = MessageStore(dbURL: fixture.dbURL)
        let before = try store.loadSnapshot()
        let groups = DuplicateFinder.findGroups(in: before.attachments).groups
        let videoGroup = try XCTUnwrap(groups.first { $0.fileSize == 4_194_304 })
        let missing = videoGroup.attachments[0]
        try FileManager.default.removeItem(at: missing.url!)

        let result = Deduplicator.collapse([videoGroup])
        XCTAssertEqual(result.filesCloned, 1, "the two remaining copies should be collapsed")
        XCTAssertEqual(result.bytesReclaimed, 4_194_304)
        XCTAssertTrue(result.errors.isEmpty, "errors: \(result.errors)")

        let after = try store.loadSnapshot()
        XCTAssertFalse(try XCTUnwrap(after.attachments.first { $0.id == missing.id }).existsOnDisk)
        let remaining = DuplicateFinder.findGroups(in: after.attachments)
        XCTAssertTrue(remaining.groups.filter { $0.fileSize == 4_194_304 }.isEmpty)
    }

    func testCollapseReportsAnErrorWhenEveryDuplicateFileIsGone() throws {
        let fixture = try TestFixture()
        let store = MessageStore(dbURL: fixture.dbURL)
        let before = try store.loadSnapshot()
        let group = try XCTUnwrap(DuplicateFinder.findGroups(in: before.attachments).groups.first { $0.fileSize == 4_194_304 })
        for attachment in group.attachments {
            try FileManager.default.removeItem(at: attachment.url!)
        }

        let result = Deduplicator.collapse([group])
        XCTAssertEqual(result.filesCloned, 0)
        XCTAssertFalse(result.errors.isEmpty)
    }

    func testRemovalAndUndoWithRealSchemaDeleteTriggers() throws {
        let fixture = try TestFixture()
        let connection = try SQLiteConnection(path: fixture.dbURL.path)
        try connection.execute("ALTER TABLE attachment ADD COLUMN ck_record_id TEXT")
        try connection.execute("CREATE TABLE sync_deleted_attachments (ROWID INTEGER PRIMARY KEY, guid TEXT NOT NULL, recordID TEXT)")
        try connection.execute("ALTER TABLE message ADD COLUMN cache_has_attachments INTEGER DEFAULT 0")
        try connection.execute("UPDATE message SET cache_has_attachments = 1 WHERE ROWID IN (SELECT message_id FROM message_attachment_join)")
        try connection.execute("CREATE TRIGGER before_delete_on_attachment BEFORE DELETE ON attachment BEGIN SELECT before_delete_attachment_path(OLD.ROWID, OLD.guid); END")
        try connection.execute("CREATE TRIGGER after_delete_on_attachment AFTER DELETE ON attachment BEGIN SELECT delete_attachment_path(OLD.filename); END")
        try connection.execute("CREATE TRIGGER add_to_sync_deleted_attachments AFTER DELETE ON attachment BEGIN INSERT INTO sync_deleted_attachments (guid, recordID) VALUES (OLD.guid, OLD.ck_record_id); END")
        try connection.execute("""
            CREATE TRIGGER after_delete_on_message_attachment_join AFTER DELETE ON message_attachment_join BEGIN
                DELETE FROM attachment
                WHERE attachment.ROWID = OLD.attachment_id
                  AND (SELECT 1 FROM message_attachment_join WHERE attachment_id = OLD.attachment_id LIMIT 1) IS NULL;
            END
            """)
        try connection.execute("""
            CREATE TRIGGER after_insert_on_message_attachment_join AFTER INSERT ON message_attachment_join BEGIN
                UPDATE message SET cache_has_attachments = 1 WHERE message.ROWID = NEW.message_id;
            END
            """)

        let store = MessageStore(dbURL: fixture.dbURL)
        let cleaner = Cleaner(dbURL: fixture.dbURL, supportDirectory: fixture.root.appendingPathComponent("support-triggers"))
        let before = try store.loadSnapshot()
        let targets = before.attachments.filter { $0.id == 1 || $0.id == 3 }
        XCTAssertEqual(targets.count, 2)

        let outcome = try cleaner.remove(targets)
        XCTAssertEqual(outcome.record.removedCount, 2)

        let check = try SQLiteConnection(path: fixture.dbURL.path)
        let cache1 = try check.query("SELECT cache_has_attachments FROM message WHERE ROWID = 1").first?.int("cache_has_attachments")
        let cache3 = try check.query("SELECT cache_has_attachments FROM message WHERE ROWID = 3").first?.int("cache_has_attachments")
        XCTAssertEqual(cache1, 1, "message 1 still has the receipt attachment")
        XCTAssertEqual(cache3, 0, "message 3 had only the removed video")
        let remaining = try check.query("SELECT COUNT(*) AS n FROM attachment WHERE ROWID IN (1, 3)").first?.int("n")
        XCTAssertEqual(remaining, 0)
        let tombstones = try check.query("SELECT COUNT(*) AS n FROM sync_deleted_attachments").first?.int("n")
        XCTAssertEqual(tombstones, 2)

        let undo = try cleaner.undo(try XCTUnwrap(cleaner.latestRemoval()))
        XCTAssertEqual(undo.restoredRows, 2)
        let check2 = try SQLiteConnection(path: fixture.dbURL.path)
        XCTAssertEqual(try check2.query("SELECT cache_has_attachments FROM message WHERE ROWID = 3").first?.int("cache_has_attachments"), 1)
        XCTAssertEqual(try check2.query("SELECT COUNT(*) AS n FROM sync_deleted_attachments").first?.int("n"), 0)
    }

    func testAppleDateConvertsSecondsAndNanoseconds() throws {
        XCTAssertNil(messagesDate(0))
        XCTAssertNil(messagesDate(nil))
        // 2001-01-01 00:00:00 UTC is timeIntervalSinceReferenceDate 0.
        XCTAssertEqual(try XCTUnwrap(messagesDate(1)).timeIntervalSinceReferenceDate, 1)
        XCTAssertEqual(try XCTUnwrap(messagesDate(800_000_000)).timeIntervalSinceReferenceDate, 800_000_000)
        let nanos = try XCTUnwrap(messagesDate(800_000_000_000_000_000))
        XCTAssertEqual(nanos.timeIntervalSinceReferenceDate, 800_000_000, accuracy: 0.001)
    }
    func testEmptyBlobAndEmbeddedNulTextRoundTripThroughSQLite() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/md-tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let dbURL = root.appendingPathComponent("blobs.db")
        let connection = try SQLiteConnection(path: dbURL.path, createIfNeeded: true)
        try connection.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, b BLOB, s TEXT)")
        let nulText = "a\u{0}b"
        try connection.execute("INSERT INTO t VALUES (1, ?, ?)", [.blob(Data()), .text(nulText)])

        let row = try XCTUnwrap(connection.query("SELECT b, s, typeof(b) AS bt, typeof(s) AS st FROM t WHERE id = 1").first)
        XCTAssertEqual(row["b"], .blob(Data()))
        XCTAssertEqual(row["bt"]?.stringValue, "blob")
        XCTAssertEqual(row["s"], .text(nulText))
        XCTAssertEqual(row["st"]?.stringValue, "text")
    }

    func testCollapseRefusesToOverwriteAFileThatChangedSinceTheScan() throws {
        let fixture = try TestFixture()
        let store = MessageStore(dbURL: fixture.dbURL)
        let before = try store.loadSnapshot()
        let group = try XCTUnwrap(DuplicateFinder.findGroups(in: before.attachments).groups.first { $0.fileSize == 4_194_304 })
        let changed = group.attachments[1]
        let changedData = Data(repeating: 0x11, count: Int(changed.fileBytes))
        try changedData.write(to: changed.url!)

        let result = Deduplicator.collapse([group])
        XCTAssertFalse(result.errors.isEmpty)
        XCTAssertEqual(try Data(contentsOf: changed.url!), changedData)
    }

    func testOrphanAttachmentsAreGroupedAndRemovable() throws {
        let fixture = try TestFixture()
        let store = MessageStore(dbURL: fixture.dbURL)
        let connection = try SQLiteConnection(path: fixture.dbURL.path)
        // Make the receipt row orphaned: its link to the message is gone, but the
        // attachment row (and file) are still in chat.db. The real 27.3 database
        // has 19 rows in exactly this state.
        try connection.execute("DELETE FROM message_attachment_join WHERE attachment_id = 6")

        let before = try store.loadSnapshot()
        let group = try XCTUnwrap(before.chats.first { $0.isUnlinkedAttachments })
        XCTAssertEqual(group.id, ChatSummary.unlinkedAttachmentsID)
        XCTAssertEqual(group.attachmentCount, 1)
        let orphan = try XCTUnwrap(before.attachments.first { $0.id == 6 })
        XCTAssertTrue(orphan.chatIDs.contains(ChatSummary.unlinkedAttachmentsID))

        let cleaner = Cleaner(dbURL: fixture.dbURL, supportDirectory: fixture.root.appendingPathComponent("support-orphan"))
        let outcome = try cleaner.remove([orphan])
        XCTAssertEqual(outcome.record.removedCount, 1)
        let after = try store.loadSnapshot()
        XCTAssertFalse(after.attachments.contains { $0.id == orphan.id })
        XCTAssertFalse(after.chats.contains { $0.isUnlinkedAttachments })
    }

    func testAttachmentKindsAndFilterCombinations() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        func attachment(id: Int64, name: String, uti: String, bytes: Int64, ageDays: Double?) -> Attachment {
            let created = ageDays.map { now.addingTimeInterval(-$0 * 86_400) }
            return Attachment(
                id: id, filename: "/tmp/\(name)", url: URL(fileURLWithPath: "/tmp/\(name)"),
                uti: uti, totalBytes: bytes, fileBytes: bytes, existsOnDisk: true,
                createdDate: created, chatIDs: [1]
            )
        }

        let photo = attachment(id: 1, name: "IMG_1.HEIC", uti: "public.heic", bytes: 20_000_000, ageDays: 400)
        let clip = attachment(id: 2, name: "clip.mov", uti: "com.apple.quicktime-movie", bytes: 150_000_000, ageDays: 10)
        let gif = attachment(id: 3, name: "cat.GIF", uti: "com.compuserve.gif", bytes: 2_000_000, ageDays: 900)
        let pdf = attachment(id: 4, name: "lease.pdf", uti: "com.adobe.pdf", bytes: 500_000, ageDays: 2_000)
        let other = attachment(id: 5, name: "note.pluginPayloadAttachment", uti: "dyn.abc", bytes: 1_000, ageDays: nil)

        XCTAssertEqual(photo.kind, .photo)
        XCTAssertEqual(clip.kind, .video)
        XCTAssertEqual(gif.kind, .gif)
        XCTAssertEqual(pdf.kind, .document)
        XCTAssertEqual(other.kind, .other)

        let all = [photo, clip, gif, pdf, other]
        XCTAssertEqual(AttachmentFilter(kind: .photo).apply(to: all), [photo])
        XCTAssertEqual(AttachmentFilter(kind: .video).apply(to: all), [clip])
        XCTAssertEqual(AttachmentFilter(searchText: "clip").apply(to: all), [clip])
        XCTAssertEqual(AttachmentFilter(searchText: "GIF").apply(to: all), [gif])
        XCTAssertEqual(AttachmentFilter(age: .overOneYear).apply(to: all, now: now), [photo, gif, pdf])
        XCTAssertEqual(AttachmentFilter(size: .over10MB).apply(to: all), [photo, clip])
        XCTAssertEqual(AttachmentFilter(size: .over100MB).apply(to: all), [clip])
        XCTAssertEqual(AttachmentFilter(kind: .photo, age: .overOneYear, size: .over10MB).apply(to: all, now: now), [photo])
        XCTAssertTrue(AttachmentFilter(searchText: " ").isActive == false)
        XCTAssertTrue(AttachmentFilter(kind: .gif).isActive)
        XCTAssertTrue(AttachmentFilter(searchText: "clip", kind: .video, age: .overOneYear).apply(to: all, now: now).isEmpty)
    }

    func testStorageReportCSVAndHTMLEscape() {
        let chat = ChatSummary(
            id: 1, name: "A & B, \"friends\"", service: "iMessage", messageCount: 2,
            attachmentCount: 1, attachmentBytes: 10, lastMessageDate: nil
        )
        let name = "a,b\"c<.heic"
        let attachment = Attachment(
            id: 7, filename: "/tmp/\(name)", url: URL(fileURLWithPath: "/tmp/\(name)"),
            uti: "public.heic", totalBytes: 10, fileBytes: 10, existsOnDisk: true,
            createdDate: nil, chatIDs: [1]
        )
        let snapshot = Snapshot(chats: [chat], attachments: [attachment], totalAttachmentBytes: 10)

        let csv = StorageReport.csv(from: snapshot, generatedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(csv.hasPrefix("Conversation,Attachment ID,File,Kind,Bytes,Size,Created,On disk,Path\r\n"))
        XCTAssertTrue(csv.contains("\"A & B, \"\"friends\"\"\""))
        XCTAssertTrue(csv.contains("\"a,b\"\"c<.heic\""))
        XCTAssertTrue(csv.contains(",yes,"))
        XCTAssertEqual(csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }.count, 2)

        let html = StorageReport.html(from: snapshot, generatedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(html.hasPrefix("<!doctype html>"))
        XCTAssertTrue(html.contains("A &amp; B, &quot;friends&quot;"))
        XCTAssertTrue(html.contains("a,b&quot;c&lt;.heic"))
        XCTAssertTrue(html.contains("@media print"))
        XCTAssertFalse(html.contains("<x>"))
    }

    func testRemovalHistoryKeepsAllBatchesAndCanUndoAnOlderOne() throws {
        let fixture = try TestFixture()
        let store = MessageStore(dbURL: fixture.dbURL)
        let cleaner = Cleaner(dbURL: fixture.dbURL, supportDirectory: fixture.root.appendingPathComponent("support-history"))
        let before = try store.loadSnapshot()
        let first = try XCTUnwrap(before.attachments.first { $0.id == 1 })
        let second = try XCTUnwrap(before.attachments.first { $0.id == 6 })

        let one = try cleaner.remove([first])
        let two = try cleaner.remove([second])
        let all = cleaner.allRemovals()
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(Set(all.map(\.record.id)), [one.record.id, two.record.id])
        XCTAssertEqual(cleaner.latestRemoval()?.record.id, all.first?.record.id)

        let older = try XCTUnwrap(all.first { $0.record.id == one.record.id })
        let outcome = try cleaner.undo(older)
        XCTAssertEqual(outcome.restoredRows, 1)
        let after = try store.loadSnapshot()
        XCTAssertTrue(after.attachments.contains { $0.id == first.id })
        XCTAssertFalse(after.attachments.contains { $0.id == second.id })
        XCTAssertEqual(cleaner.allRemovals().map(\.record.id), [two.record.id])
    }

}
