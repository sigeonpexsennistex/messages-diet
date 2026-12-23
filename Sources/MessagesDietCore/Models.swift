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

// MARK: - Attachment filters

public enum AttachmentKind: String, CaseIterable, Identifiable, Sendable {
    case photo, video, gif, document, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .photo: return "Photos"
        case .video: return "Videos"
        case .gif: return "GIFs"
        case .document: return "Documents"
        case .other: return "Other"
        }
    }
}

public enum AttachmentAge: String, CaseIterable, Identifiable, Sendable {
    case any, overOneYear, overTwoYears, overFiveYears

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .any: return "Any age"
        case .overOneYear: return "Older than 1 year"
        case .overTwoYears: return "Older than 2 years"
        case .overFiveYears: return "Older than 5 years"
        }
    }

    public var minimumAge: TimeInterval? {
        switch self {
        case .any: return nil
        case .overOneYear: return 365.25 * 24 * 60 * 60
        case .overTwoYears: return 2 * 365.25 * 24 * 60 * 60
        case .overFiveYears: return 5 * 365.25 * 24 * 60 * 60
        }
    }
}

public enum AttachmentSizeThreshold: String, CaseIterable, Identifiable, Sendable {
    case any, over10MB, over100MB, over500MB

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .any: return "Any size"
        case .over10MB: return "Over 10 MB"
        case .over100MB: return "Over 100 MB"
        case .over500MB: return "Over 500 MB"
        }
    }

    public var minimumBytes: Int64? {
        switch self {
        case .any: return nil
        case .over10MB: return 10_000_000
        case .over100MB: return 100_000_000
        case .over500MB: return 500_000_000
        }
    }
}

public extension Attachment {
    /// Broad type used by the Pro filters. GIFs get their own bucket so they
    /// are easy to find and clean up.
    var kind: AttachmentKind {
        let ext = (url?.pathExtension ?? URL(fileURLWithPath: filename).pathExtension).lowercased()
        let uti = uti.lowercased()
        if ext == "gif" || uti == "com.compuserve.gif" { return .gif }
        if uti.hasPrefix("public.movie") || uti.hasPrefix("public.video") ||
            ["mov", "mp4", "m4v", "avi", "mkv", "webm", "mts", "3gp"].contains(ext) {
            return .video
        }
        if uti.hasPrefix("public.image") ||
            ["jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "bmp", "webp", "raw", "dng"].contains(ext) {
            return .photo
        }
        if uti.hasPrefix("public.document") ||
            ["pdf", "doc", "docx", "pages", "txt", "rtf", "xls", "xlsx", "numbers", "ppt", "pptx", "key", "zip"].contains(ext) {
            return .document
        }
        return .other
    }
}

public struct AttachmentFilter: Equatable, Sendable {
    public var searchText: String
    public var kind: AttachmentKind?
    public var age: AttachmentAge
    public var size: AttachmentSizeThreshold

    public init(
        searchText: String = "",
        kind: AttachmentKind? = nil,
        age: AttachmentAge = .any,
        size: AttachmentSizeThreshold = .any
    ) {
        self.searchText = searchText
        self.kind = kind
        self.age = age
        self.size = size
    }

    public var isActive: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || kind != nil || age != .any || size != .any
    }

    public func matches(_ attachment: Attachment, now: Date = Date()) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            let haystack = "\(attachment.displayName) \(attachment.kindLabel) \(attachment.kind.title)".lowercased()
            if !haystack.contains(query) { return false }
        }
        if let kind, attachment.kind != kind { return false }
        if let minimumAge = age.minimumAge {
            guard let created = attachment.createdDate, now.timeIntervalSince(created) >= minimumAge else { return false }
        }
        if let minimumBytes = size.minimumBytes, attachment.size < minimumBytes { return false }
        return true
    }

    public func apply(to attachments: [Attachment], now: Date = Date()) -> [Attachment] {
        attachments.filter { matches($0, now: now) }
    }
}
