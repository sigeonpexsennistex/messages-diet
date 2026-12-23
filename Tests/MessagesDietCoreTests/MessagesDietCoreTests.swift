import XCTest
@testable import MessagesDietCore

final class MessagesDietCoreTests: XCTestCase {
    func testSnapshotReadsChatsAttachmentsAndSizes() throws {
        let fixture = try TestFixture()
        let snapshot = try MessageStore(dbURL: fixture.dbURL).loadSnapshot()

        XCTAssertEqual(snapshot.attachments.count, 7)
        XCTAssertEqual(snapshot.chats.count, 3)
        XCTAssertEqual(snapshot.totalAttachmentBytes, 14_813_051)

        let mom = try XCTUnwrap(snapshot.chats.first { $0.name == "+15551230001" })
        XCTAssertEqual(mom.messageCount, 3)
        XCTAssertEqual(mom.attachmentCount, 4)
        XCTAssertEqual(mom.attachmentBytes, 9_557_505)
        XCTAssertEqual(mom.service, "iMessage")

        let group = try XCTUnwrap(snapshot.chats.first { $0.name == "Family Group" })
        XCTAssertEqual(group.attachmentCount, 2)
        XCTAssertEqual(group.attachmentBytes, 5_243_201)

        // A chat with no attachments is not in the list.
        XCTAssertFalse(snapshot.chats.contains { $0.name == "+15551230003" })

        // The missing file is kept (it is an attachment record) but marked as not on disk.
        let missing = try XCTUnwrap(snapshot.attachments.first { !$0.existsOnDisk })
        XCTAssertEqual(missing.totalBytes, 12_345)
        XCTAssertEqual(missing.size, 12_345)
        XCTAssertTrue(snapshot.chats.contains { $0.name == "+15551230004" })
    }

    func testDuplicateFinderFindsExactDuplicatesOnly() throws {
        let fixture = try TestFixture()
        let snapshot = try MessageStore(dbURL: fixture.dbURL).loadSnapshot()
        let result = DuplicateFinder.findGroups(in: snapshot.attachments)

        XCTAssertEqual(result.groups.count, 2)
        XCTAssertEqual(result.candidateFileCount, 5)
        XCTAssertEqual(result.totalReclaimableBytes, 9_437_505)

        let video = try XCTUnwrap(result.groups.first { $0.fileSize == 4_194_304 })
        XCTAssertEqual(video.copyCount, 3)
        XCTAssertEqual(video.reclaimableBytes, 8_388_608)

        let photo = try XCTUnwrap(result.groups.first { $0.fileSize == 1_048_897 })
        XCTAssertEqual(photo.copyCount, 2)
    }

    func testCollapseClonesDuplicatesAndKeepsContent() throws {
        let fixture = try TestFixture()
        let store = MessageStore(dbURL: fixture.dbURL)
        let before = try store.loadSnapshot()
        let groups = DuplicateFinder.findGroups(in: before.attachments).groups

        let result = Deduplicator.collapse(groups)
        XCTAssertEqual(result.filesCloned, 3)
        XCTAssertEqual(result.bytesReclaimed, 9_437_505)
        XCTAssertTrue(result.errors.isEmpty, "errors: \(result.errors)")

        let hashesBefore = try before.attachments.filter { $0.existsOnDisk }.map { try FileHasher.sha256(of: $0.url!) }
        let after = try store.loadSnapshot()
        let hashesAfter = try after.attachments.filter { $0.existsOnDisk }.map { try FileHasher.sha256(of: $0.url!) }
        XCTAssertEqual(Set(hashesBefore), Set(hashesAfter))
        XCTAssertEqual(after.attachments.count, before.attachments.count)

        for group in groups {
            for attachment in group.attachments {
                XCTAssertEqual(try FileHasher.sha256(of: attachment.url!), group.contentHash)
            }
        }

        // Once they share blocks, the same files must not be offered for collapsing again.
        let secondPass = DuplicateFinder.findGroups(in: after.attachments)
        XCTAssertTrue(secondPass.groups.isEmpty, "clones should not count as reclaimable duplicates anymore")
    }

    func testRemoveArchivesBacksUpKeepsMessageTextAndCanUndo() throws {
        let fixture = try TestFixture()
        let store = MessageStore(dbURL: fixture.dbURL)
        let cleaner = Cleaner(dbURL: fixture.dbURL, supportDirectory: fixture.root.appendingPathComponent("support"))
        let before = try store.loadSnapshot()

        let groupChat = try XCTUnwrap(before.chats.first { $0.name == "Family Group" })
        let selected = before.attachments.filter { $0.chatIDs.contains(groupChat.id) }
        XCTAssertEqual(selected.count, 2)

        let outcome = try cleaner.remove(selected)
        XCTAssertEqual(outcome.record.removedCount, 2)
        XCTAssertEqual(outcome.record.fileMoves.count, 2)
        XCTAssertEqual(outcome.skipped.count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outcome.record.backupPath))

        let after = try store.loadSnapshot()
        XCTAssertEqual(after.attachments.count, 5)
        XCTAssertFalse(after.chats.contains { $0.name == "Family Group" })
        for attachment in selected {
            XCTAssertFalse(FileManager.default.fileExists(atPath: attachment.url!.path))
            XCTAssertTrue(outcome.record.fileMoves.contains { $0.originalPath == attachment.url!.path })
            XCTAssertTrue(FileManager.default.fileExists(atPath: outcome.record.fileMoves.first { $0.originalPath == attachment.url!.path }!.archivePath))
        }

        // The message rows and their text are still there.
        let connection = try SQLiteConnection(path: fixture.dbURL.path)
        let messageCount = try connection.query("SELECT COUNT(*) AS n FROM message").first?.int("n")
        XCTAssertEqual(messageCount, 7)
        let msg4 = try connection.query("SELECT text FROM message WHERE ROWID = 4").first?.string("text")
        XCTAssertEqual(msg4, "text 4")

        let stored = try XCTUnwrap(cleaner.latestRemoval())
        XCTAssertEqual(stored.record.id, outcome.record.id)
        let undo = try cleaner.undo(stored)
        XCTAssertEqual(undo.restoredFiles, 2)
        XCTAssertEqual(undo.restoredRows, 2)

        let restored = try store.loadSnapshot()
        XCTAssertEqual(restored.attachments.count, 7)
        XCTAssertEqual(restored.totalAttachmentBytes, before.totalAttachmentBytes)
        XCTAssertNotNil(restored.chats.first { $0.name == "Family Group" })
        XCTAssertNil(cleaner.latestRemoval())
        for attachment in selected {
            XCTAssertTrue(FileManager.default.fileExists(atPath: attachment.url!.path))
        }
    }

    func testRemovingMissingFileRecordWorksWithoutAFileMove() throws {
        let fixture = try TestFixture()
        let store = MessageStore(dbURL: fixture.dbURL)
        let cleaner = Cleaner(dbURL: fixture.dbURL, supportDirectory: fixture.root.appendingPathComponent("support"))
        let before = try store.loadSnapshot()
        let missing = try XCTUnwrap(before.attachments.first { !$0.existsOnDisk })

        let outcome = try cleaner.remove([missing])
        XCTAssertEqual(outcome.record.removedCount, 1)
        XCTAssertEqual(outcome.record.fileMoves.count, 0)

        let after = try store.loadSnapshot()
        XCTAssertEqual(after.attachments.count, 6)
        XCTAssertEqual(after.totalAttachmentBytes, before.totalAttachmentBytes - 12_345)

        let undo = try cleaner.undo(try XCTUnwrap(cleaner.latestRemoval()))
        XCTAssertEqual(undo.restoredFiles, 0)
        XCTAssertEqual(try store.loadSnapshot().attachments.count, 7)
    }

    func testTildeAttachmentPathResolves() {
        let url = MessageStore.resolveAttachmentURL("~/Library/Messages/Attachments/ab/cd/thing.heic")
        XCTAssertEqual(url?.path, NSHomeDirectory() + "/Library/Messages/Attachments/ab/cd/thing.heic")
        XCTAssertNil(MessageStore.resolveAttachmentURL("   "))
    }
}
