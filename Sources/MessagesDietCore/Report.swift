import Foundation

public enum StorageReportFormat: String, Sendable {
    case csv, html

    public var fileExtension: String { rawValue }
    public var displayName: String { self == .csv ? "CSV" : "HTML" }
}

public enum StorageReport {
    /// CSV of every attachment, in the same size order as the app.
    public static func csv(from snapshot: Snapshot, generatedAt: Date = Date()) -> String {
        var lines: [String] = []
        lines.append([
            "Conversation", "Attachment ID", "File", "Kind", "Bytes", "Size",
            "Created", "On disk", "Path"
        ].map(csvField).joined(separator: ","))

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        for attachment in snapshot.attachments {
            let row: [String] = [
                conversationNames(for: attachment, in: snapshot),
                String(attachment.id),
                attachment.displayName,
                attachment.kind.title,
                String(attachment.size),
                formattedBytes(attachment.size),
                attachment.createdDate.map { iso.string(from: $0) } ?? "",
                attachment.existsOnDisk ? "yes" : "no",
                attachment.pathForDisplay
            ]
            lines.append(row.map(csvField).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// A self-contained, printable report. Open in Safari and print to PDF.
    public static func html(from snapshot: Snapshot, generatedAt: Date = Date()) -> String {
        let dateText = DateFormatter.localizedString(from: generatedAt, dateStyle: .long, timeStyle: .short)
        let createdFormatter = DateFormatter()
        createdFormatter.dateStyle = .medium
        createdFormatter.timeStyle = .none

        var rows = ""
        for attachment in snapshot.attachments {
            rows += "<tr>"
            rows += "<td>\(htmlEscape(conversationNames(for: attachment, in: snapshot)))</td>"
            rows += "<td>\(htmlEscape(attachment.displayName))</td>"
            rows += "<td>\(htmlEscape(attachment.kind.title))</td>"
            rows += "<td class=\"num\">\(htmlEscape(formattedBytes(attachment.size)))</td>"
            rows += "<td>\(htmlEscape(attachment.createdDate.map { createdFormatter.string(from: $0) } ?? "—"))</td>"
            rows += "<td>\(attachment.existsOnDisk ? "yes" : "no")</td>"
            rows += "</tr>\n"
        }

        var chatRows = ""
        for chat in snapshot.chats {
            chatRows += "<tr><td>\(htmlEscape(chat.name))</td>"
            chatRows += "<td class=\"num\">\(chat.messageCount)</td>"
            chatRows += "<td class=\"num\">\(chat.attachmentCount)</td>"
            chatRows += "<td class=\"num\">\(htmlEscape(formattedBytes(chat.attachmentBytes)))</td></tr>\n"
        }

        let title = "Messages Diet — storage report"
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <title>\(htmlEscape(title))</title>
        <style>
          :root { color-scheme: light; }
          body { font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif; color: #1d1d1f; margin: 40px auto; max-width: 1000px; padding: 0 24px; line-height: 1.45; }
          h1 { font-size: 30px; margin: 0 0 4px; }
          h2 { font-size: 19px; margin: 32px 0 10px; }
          .muted { color: #6e6e73; }
          .cards { display: flex; gap: 12px; margin: 20px 0 6px; flex-wrap: wrap; }
          .card { border: 1px solid #d2d2d7; border-radius: 12px; padding: 12px 16px; min-width: 150px; }
          .card .value { font-size: 24px; font-weight: 700; }
          .card .label { font-size: 12px; color: #6e6e73; }
          table { width: 100%; border-collapse: collapse; font-size: 13px; }
          th, td { text-align: left; padding: 7px 8px; border-bottom: 1px solid #e5e5ea; vertical-align: top; }
          th { font-size: 11px; text-transform: uppercase; letter-spacing: 0.04em; color: #6e6e73; }
          td.num, th.num { text-align: right; white-space: nowrap; font-variant-numeric: tabular-nums; }
          tr { page-break-inside: avoid; }
          .foot { margin-top: 28px; font-size: 12px; color: #6e6e73; }
          @media print { body { margin: 0.5in; max-width: none; } h2 { page-break-after: avoid; } thead { display: table-header-group; } }
        </style>
        </head>
        <body>
        <h1>Messages Diet</h1>
        <div class="muted">Storage report · \(htmlEscape(dateText))</div>
        <div class="cards">
          <div class="card"><div class="value">\(htmlEscape(formattedBytes(snapshot.totalAttachmentBytes)))</div><div class="label">attachments</div></div>
          <div class="card"><div class="value">\(snapshot.attachments.count)</div><div class="label">files</div></div>
          <div class="card"><div class="value">\(snapshot.chats.count)</div><div class="label">conversations</div></div>
        </div>

        <h2>Conversations</h2>
        <table>
          <thead><tr><th>Conversation</th><th class="num">Messages</th><th class="num">Attachments</th><th class="num">Size</th></tr></thead>
          <tbody>
        \(chatRows)  </tbody>
        </table>

        <h2>Attachments</h2>
        <table>
          <thead><tr><th>Conversation</th><th>File</th><th>Kind</th><th class="num">Size</th><th>Created</th><th>On disk</th></tr></thead>
          <tbody>
        \(rows)  </tbody>
        </table>

        <div class="foot">Made on this Mac by Messages Diet. Nothing was uploaded. Sizes are the files actually present on disk; missing files show their database size in the app.</div>
        </body>
        </html>
        """
    }

    private static func conversationNames(for attachment: Attachment, in snapshot: Snapshot) -> String {
        let names = snapshot.chats.filter { attachment.chatIDs.contains($0.id) }.map(\.name)
        return names.isEmpty ? "Unlinked attachments" : names.joined(separator: "; ")
    }

    private static func csvField(_ value: String) -> String {
        if value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    private static func htmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
