import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import MessagesDietCore

struct AlertInfo: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    var retryRemoval: [Attachment]? = nil
}

struct PaywallRequest: Identifiable {
    let id = UUID()
    var reason: String? = nil
}

struct ScanProgress: Equatable {
    var done: Int
    var total: Int
    var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }
}

@MainActor
final class AppModel: ObservableObject {
    enum AccessState: Equatable {
        case loading
        case needsAccess(String)
        case ready
    }

    @Published var access: AccessState = .loading
    @Published var snapshot: Snapshot?
    @Published var isScanning = false
    @Published var selectedChatID: Int64?
    @Published var selectedAttachmentIDs: Set<Int64> = []
    @Published var searchText = ""
    @Published var isFindingDuplicates = false
    @Published var duplicateResult: DuplicateScanResult?
    @Published var duplicateProgress: ScanProgress?
    @Published var isWorking = false
    @Published var workingLabel = ""
    @Published var alert: AlertInfo?
    @Published var lastRemoval: StoredRemoval?
    @Published var removalHistory: [StoredRemoval] = []
    @Published var license: StoredLicense?
    @Published var paywall: PaywallRequest?
    @Published var isCheckingLicense = false
    @Published var licenseMessage: String?

    let dbURL: URL
    let store: MessageStore
    let cleaner: Cleaner

    private var didStart = false
    private var duplicateScanToken = UUID()
    private let licenseStore: LicenseStore
    private let licenseVerifier: LicenseVerifier

    init(licenseVerifier: LicenseVerifier = LicenseVerifier()) {
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["MESSAGES_DIET_DB_PATH"], !override.isEmpty {
            dbURL = URL(fileURLWithPath: override)
        } else {
            dbURL = MessageStore.defaultDatabaseURL
        }

        let supportDirectory: URL
        if let override = environment["MESSAGES_DIET_SUPPORT_DIR"], !override.isEmpty {
            supportDirectory = URL(fileURLWithPath: override)
        } else {
            supportDirectory = Cleaner.defaultSupportDirectory
        }

        store = MessageStore(dbURL: dbURL)
        cleaner = Cleaner(dbURL: dbURL, supportDirectory: supportDirectory)
        self.licenseVerifier = licenseVerifier
        licenseStore = LicenseStore(directory: supportDirectory)
        license = licenseStore.load()
    }

    // MARK: - Loading

    func start() {
        guard !didStart else { return }
        didStart = true
        reload()
        Task { await refreshLicense() }
    }

    func reload() {
        guard !isScanning, !isWorking else { return }
        isScanning = true
        Task { [store] in
            do {
                let fresh = try await Task.detached(priority: .userInitiated) {
                    try store.loadSnapshot()
                }.value
                self.apply(snapshot: fresh)
                self.access = .ready
            } catch {
                self.snapshot = nil
                self.access = .needsAccess(Self.detail(for: error))
            }
            self.isScanning = false
        }
    }

    private func apply(snapshot fresh: Snapshot) {
        snapshot = fresh
        if let id = selectedChatID, fresh.chats.contains(where: { $0.id == id }) {
            // Keep the current conversation selected.
        } else {
            selectedChatID = fresh.chats.first?.id
        }
        let validAttachmentIDs = Set(selectedAttachments.map { $0.id })
        selectedAttachmentIDs.formIntersection(validAttachmentIDs)
        let history = cleaner.allRemovals()
        removalHistory = history
        lastRemoval = history.first

        // The snapshot changed, so any previous duplicate scan (running or finished)
        // is stale. Throw it away; the user can ask for a fresh scan on the new data.
        duplicateScanToken = UUID()
        duplicateResult = nil
        duplicateProgress = nil
        isFindingDuplicates = false
    }

    private static func detail(for error: Error) -> String {
        if let sqlite = error as? SQLiteError, sqlite.isAuthorizationDenied {
            return "macOS has not given Messages Diet access to the Messages database."
        }
        return error.localizedDescription
    }

    // MARK: - Pro license

    var isPro: Bool { license != nil }

    func showPaywall(reason: String? = nil) {
        paywall = PaywallRequest(reason: reason)
    }

    /// True when Pro is active. Otherwise opens the Pro sheet and returns
    /// false so the caller leaves the library exactly as it was.
    @discardableResult
    func requirePro(reason: String? = nil) -> Bool {
        guard isPro else {
            showPaywall(reason: reason)
            return false
        }
        return true
    }

    /// Re-checks the stored key with Gumroad. A network failure keeps the
    /// stored entitlement; only an explicit rejection removes it.
    @discardableResult
    func refreshLicense() async -> Bool {
        guard let current = license, !isCheckingLicense else { return isPro }
        isCheckingLicense = true
        let outcome = await licenseVerifier.verify(licenseKey: current.licenseKey)
        isCheckingLicense = false
        switch outcome {
        case .valid(let verified):
            let updated = StoredLicense(
                licenseKey: current.licenseKey,
                email: verified.email ?? current.email,
                purchaseID: verified.purchaseID ?? current.purchaseID,
                productName: verified.productName ?? current.productName,
                verifiedAt: Date()
            )
            try? licenseStore.save(updated)
            license = updated
            licenseMessage = nil
        case .invalid(let message):
            licenseStore.clear()
            license = nil
            licenseMessage = message
            alert = AlertInfo(title: "Pro license no longer active", message: message)
        case .unavailable:
            // Offline, or Gumroad is down: keep the entitlement we have.
            break
        }
        return isPro
    }

    func activateLicense(_ rawKey: String) async -> Bool {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            licenseMessage = "Enter the license key from your Gumroad receipt."
            return false
        }
        guard !isCheckingLicense else { return false }
        isCheckingLicense = true
        licenseMessage = nil
        let outcome = await licenseVerifier.verify(licenseKey: key)
        isCheckingLicense = false
        switch outcome {
        case .valid(let verified):
            let record = StoredLicense(
                licenseKey: key,
                email: verified.email,
                purchaseID: verified.purchaseID,
                productName: verified.productName,
                verifiedAt: Date()
            )
            do {
                try licenseStore.save(record)
                license = record
                licenseMessage = nil
                return true
            } catch {
                licenseMessage = "Gumroad accepted the key, but the license could not be saved: \(error.localizedDescription)"
                return false
            }
        case .invalid(let message), .unavailable(let message):
            licenseMessage = message
            return false
        }
    }

    func deactivateLicense() {
        licenseStore.clear()
        license = nil
        licenseMessage = nil
    }

    // MARK: - Derived values

    var chats: [ChatSummary] { snapshot?.chats ?? [] }

    var filteredChats: [ChatSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return chats }
        return chats.filter { $0.name.lowercased().contains(query) }
    }

    var selectedChat: ChatSummary? {
        chats.first { $0.id == selectedChatID }
    }

    var selectedAttachments: [Attachment] {
        guard let id = selectedChatID, let snapshot else { return [] }
        return snapshot.attachments.filter { $0.chatIDs.contains(id) }
    }

    var selectedRemovalCandidates: [Attachment] {
        selectedAttachments.filter { selectedAttachmentIDs.contains($0.id) }
    }

    var totalAttachmentBytes: Int64 { snapshot?.totalAttachmentBytes ?? 0 }
    var totalAttachmentCount: Int { snapshot?.attachments.count ?? 0 }

    // MARK: - Full Disk Access

    func openFullDiskAccessSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        ]
        for candidate in candidates {
            if let url = URL(string: candidate), NSWorkspace.shared.open(url) {
                return
            }
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func revealSupportFolder() {
        let manager = FileManager.default
        try? manager.createDirectory(at: cleaner.supportDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(cleaner.supportDirectory)
    }

    // MARK: - Storage report

    func exportReport(_ format: StorageReportFormat) {
        guard requirePro(reason: "Storage report export is part of Pro.") else { return }
        guard let snapshot, !isWorking else { return }
        let report = format == .csv
            ? StorageReport.csv(from: snapshot)
            : StorageReport.html(from: snapshot)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let filename = "MessagesDiet-Report-\(formatter.string(from: Date())).\(format.fileExtension)"

        // A test hook so QA can exercise the export without driving a save panel.
        if let directory = ProcessInfo.processInfo.environment["MESSAGES_DIET_REPORT_DIR"], !directory.isEmpty {
            let url = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath)
                .appendingPathComponent(filename)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try report.write(to: url, atomically: true, encoding: .utf8)
                alert = AlertInfo(title: "Report saved", message: url.path)
            } catch {
                alert = AlertInfo(title: "Could not save the report", message: error.localizedDescription)
            }
            return
        }

        let panel = NSSavePanel()
        panel.title = "Export Storage Report"
        panel.nameFieldStringValue = filename
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try report.write(to: url, atomically: true, encoding: .utf8)
            alert = AlertInfo(title: "Report saved", message: url.path)
        } catch {
            alert = AlertInfo(title: "Could not save the report", message: error.localizedDescription)
        }
    }

    // MARK: - Duplicates

    func findDuplicates() {
        guard !isFindingDuplicates, !isWorking, !isScanning, let snapshot else { return }
        isFindingDuplicates = true
        duplicateResult = nil
        duplicateProgress = ScanProgress(done: 0, total: 0)
        let attachments = snapshot.attachments
        let token = UUID()
        duplicateScanToken = token

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                DuplicateFinder.findGroups(in: attachments) { done, total in
                    if done == 1 || done % 20 == 0 || done == total {
                        Task { @MainActor in
                            if token == self.duplicateScanToken {
                                self.duplicateProgress = ScanProgress(done: done, total: total)
                            }
                        }
                    }
                }
            }.value
            guard token == self.duplicateScanToken else { return }
            self.duplicateResult = result
            self.duplicateProgress = nil
            self.isFindingDuplicates = false
        }
    }

    func collapseDuplicates() {
        guard requirePro(reason: "Collapsing duplicate attachments is part of Pro.") else { return }
        guard !isWorking, !isFindingDuplicates, !isScanning, let result = duplicateResult, !result.groups.isEmpty else { return }
        let groups = result.groups
        isWorking = true
        workingLabel = "Collapsing duplicate files…"

        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                Deduplicator.collapse(groups)
            }.value

            if let fresh = try? await (Task.detached(priority: .userInitiated) { [store] in
                try store.loadSnapshot()
            }).value {
                self.apply(snapshot: fresh)
            }

            self.isWorking = false
            self.workingLabel = ""
            self.duplicateResult = nil

            var lines: [String] = []
            if outcome.filesCloned > 0 {
                lines.append("Cloned \(outcome.filesCloned) duplicate files. Every file still opens and every bubble is intact — they now share one copy on disk.")
                lines.append("Estimated space reclaimed: \(formattedBytes(outcome.bytesReclaimed)).")
                if let before = outcome.freeBytesBefore, let after = outcome.freeBytesAfter, after > before {
                    lines.append("Disk free went from \(formattedBytes(before)) to \(formattedBytes(after)).")
                }
            } else {
                lines.append("No files changed.")
            }
            if !outcome.errors.isEmpty {
                lines.append("Some files were left alone:\n" + outcome.errors.prefix(6).joined(separator: "\n"))
            }
            self.alert = AlertInfo(
                title: outcome.filesCloned > 0 ? "Duplicates collapsed" : "Nothing changed",
                message: lines.joined(separator: "\n\n")
            )
            if outcome.errors.isEmpty {
                // No need to re-hash every file: we know these groups now share blocks.
                // Show the same result a fresh scan would show.
                self.duplicateResult = DuplicateScanResult(
                    groups: [],
                    candidateFileCount: result.candidateFileCount,
                    hashedFileCount: result.hashedFileCount,
                    skipped: result.skipped,
                    sharedOnlyGroupCount: result.groups.count
                )
            }
        }
    }

    // MARK: - Removing attachments

    var messagesIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MobileSMS").isEmpty
    }

    /// Call after the user has confirmed the removal.
    func remove(_ attachments: [Attachment]) {
        guard requirePro(reason: "Removing attachments is part of Pro.") else { return }
        guard !attachments.isEmpty, !isWorking, !isScanning else { return }
        if messagesIsRunning {
            alert = AlertInfo(
                title: "Quit Messages first",
                message: "Messages Diet will not change the Messages database while Messages is open. Quit Messages, then try again.",
                retryRemoval: attachments
            )
            return
        }

        isWorking = true
        workingLabel = "Archiving and removing…"
        Task {
            do {
                let outcome = try await Task.detached(priority: .userInitiated) { [cleaner] in
                    try cleaner.remove(attachments)
                }.value

                if let fresh = try? await (Task.detached(priority: .userInitiated) { [store] in
                    try store.loadSnapshot()
                }).value {
                    self.apply(snapshot: fresh)
                }

                var lines = [
                    "Archived \(outcome.record.fileMoves.count) file\(outcome.record.fileMoves.count == 1 ? "" : "s") and removed \(outcome.record.removedCount) attachment record\(outcome.record.removedCount == 1 ? "" : "s").",
                    "Chat text is untouched. A copy of chat.db was saved before the change."
                ]
                if outcome.record.removedBytes > 0 {
                    lines.append("Moved \(formattedBytes(outcome.record.removedBytes)) to Messages Diet’s archive on this Mac. That space is not free until you clear the Archive folder (Messages Diet menu → Show Backups and Archive Folder).")
                }
                if !outcome.skipped.isEmpty {
                    lines.append(outcome.skipped.prefix(5).joined(separator: "\n"))
                }
                lines.append("You can undo this from the toolbar.")
                self.alert = AlertInfo(
                    title: outcome.record.removedCount == 1
                        ? "Removed 1 attachment"
                        : "Removed \(outcome.record.removedCount) attachments",
                    message: lines.joined(separator: "\n\n")
                )
                self.lastRemoval = self.cleaner.latestRemoval()
            } catch {
                self.alert = AlertInfo(
                    title: "Could not remove the attachments",
                    message: error.localizedDescription
                )
            }
            self.isWorking = false
            self.workingLabel = ""
        }
    }

    func quitMessagesAndRetry(removing attachments: [Attachment]) {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MobileSMS")
        for app in apps { app.terminate() }

        Task {
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if !self.messagesIsRunning { break }
            }
            if self.messagesIsRunning {
                self.alert = AlertInfo(
                    title: "Messages is still open",
                    message: "Quit Messages (⌘Q) and try again."
                )
            } else {
                self.remove(attachments)
            }
        }
    }

    // MARK: - Undo

    func undoLastRemoval() {
        guard requirePro(reason: "Undo and the full removal history are part of Pro.") else { return }
        guard let stored = lastRemoval else { return }
        undo(stored)
    }

    /// Restores one archived batch. The History view uses this for older batches.
    func undo(_ stored: StoredRemoval) {
        guard requirePro(reason: "Restoring an earlier removal is part of Pro.") else { return }
        guard !isWorking, !isScanning else { return }
        if messagesIsRunning {
            alert = AlertInfo(
                title: "Quit Messages first",
                message: "Quit Messages (⌘Q), then try the restore again."
            )
            return
        }

        isWorking = true
        workingLabel = "Restoring the attachments…"
        Task {
            do {
                let outcome = try await Task.detached(priority: .userInitiated) { [cleaner] in
                    try cleaner.undo(stored)
                }.value

                if let fresh = try? await (Task.detached(priority: .userInitiated) { [store] in
                    try store.loadSnapshot()
                }).value {
                    self.apply(snapshot: fresh)
                }

                var lines = [
                    "Restored \(outcome.restoredRows) attachment record\(outcome.restoredRows == 1 ? "" : "s") and \(outcome.restoredFiles) file\(outcome.restoredFiles == 1 ? "" : "s").",
                    "Everything is back where it was."
                ]
                if !outcome.skipped.isEmpty {
                    lines.append(outcome.skipped.prefix(5).joined(separator: "\n"))
                }
                self.alert = AlertInfo(title: "Removal undone", message: lines.joined(separator: "\n\n"))
                self.removalHistory = self.cleaner.allRemovals()
                self.lastRemoval = self.removalHistory.first
            } catch {
                self.alert = AlertInfo(title: "Could not undo the removal", message: error.localizedDescription)
            }
            self.isWorking = false
            self.workingLabel = ""
        }
    }
}
