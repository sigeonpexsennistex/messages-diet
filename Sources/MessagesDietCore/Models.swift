import Foundation

public struct ChatSummary: Identifiable, Hashable, Sendable {
    /// Synthetic chat that collects attachment rows with no message link. Real
    /// chat ROWIDs are positive, so this cannot collide with a real conversation.
    public static let unlinkedAttachmentsID: Int64 = -1
    public let id: Int64
    public let name: String
    public let service: String
    public let messageCount: Int
    public let attachmentCount: Int
    public let attachmentBytes: Int64
    public let lastMessageDate: Date?

    public init(
        id: Int64,
        name: String,
        service: String,
        messageCount: Int,
        attachmentCount: Int,
        attachmentBytes: Int64,
        lastMessageDate: Date?
    ) {
        self.id = id
        self.name = name
        self.service = service
        self.messageCount = messageCount
        self.attachmentCount = attachmentCount
        self.attachmentBytes = attachmentBytes
        self.lastMessageDate = lastMessageDate
    }

    public var isUnlinkedAttachments: Bool { id == Self.unlinkedAttachmentsID }

    public var subtitle: String {
        var parts: [String] = []
        if messageCount == 1 { parts.append("1 message") } else { parts.append("\(messageCount) messages") }
        parts.append("\(attachmentCount) \(attachmentCount == 1 ? "attachment" : "attachments")")
        if !service.isEmpty { parts.append(service) }
        return parts.joined(separator: " · ")
    }

    public var initials: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = trimmed.split(separator: " ").first.map(String.init) ?? trimmed
        return String(first.prefix(1)).uppercased()
    }
}

public struct Attachment: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let filename: String
    public let url: URL?
    public let uti: String
    public let totalBytes: Int64
    public let fileBytes: Int64
    public let existsOnDisk: Bool
    public let createdDate: Date?
    public let chatIDs: Set<Int64>

    public init(
        id: Int64,
        filename: String,
        url: URL?,
        uti: String,
        totalBytes: Int64,
        fileBytes: Int64,
        existsOnDisk: Bool,
        createdDate: Date?,
        chatIDs: Set<Int64>
    ) {
        self.id = id
        self.filename = filename
        self.url = url
        self.uti = uti
        self.totalBytes = totalBytes
        self.fileBytes = fileBytes
        self.existsOnDisk = existsOnDisk
        self.createdDate = createdDate
        self.chatIDs = chatIDs
    }

    public var size: Int64 { existsOnDisk ? fileBytes : totalBytes }

    public var displayName: String {
        if let last = url?.lastPathComponent, !last.isEmpty { return last }
        return filename.isEmpty ? "Untitled attachment" : URL(fileURLWithPath: filename).lastPathComponent
    }

    public var kindLabel: String {
        let ext = url?.pathExtension ?? ""
        if !ext.isEmpty { return ext.uppercased() }
        if let last = uti.split(separator: ".").last { return String(last).uppercased() }
        return "FILE"
    }

    public var pathForDisplay: String {
        url?.path ?? filename
    }
}

public struct Snapshot: Sendable {
    public let chats: [ChatSummary]
    public let attachments: [Attachment]
    public let totalAttachmentBytes: Int64

    public init(chats: [ChatSummary], attachments: [Attachment], totalAttachmentBytes: Int64) {
        self.chats = chats
        self.attachments = attachments
        self.totalAttachmentBytes = totalAttachmentBytes
    }
}

public func formattedBytes(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.allowedUnits = [.useGB, .useMB, .useKB]
    formatter.countStyle = .file
    formatter.includesUnit = true
    formatter.isAdaptive = true
    let value = formatter.string(fromByteCount: max(0, bytes))
    return bytes == 0 ? "Zero KB" : value
}

/// Messages stores dates as seconds (or nanoseconds) since 2001-01-01.
public func messagesDate(_ raw: Int64?) -> Date? {
    guard let raw, raw > 0 else { return nil }
    let seconds = raw > 1_000_000_000_000 ? Double(raw) / 1_000_000_000.0 : Double(raw)
    return Date(timeIntervalSinceReferenceDate: seconds)
}
