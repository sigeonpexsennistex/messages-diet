import SwiftUI
import MessagesDietCore

extension Color {
    static let dietAccent = Color(red: 0.09, green: 0.55, blue: 0.49)
}

func attachmentSymbol(_ attachment: Attachment) -> String {
    switch attachment.kindLabel {
    case "JPG", "JPEG", "PNG", "HEIC", "HEIF", "GIF", "WEBP", "TIFF", "TIF", "BMP":
        return "photo"
    case "MOV", "MP4", "M4V", "AVI": 
        return "film"
    case "CAF", "M4A", "MP3", "AMR", "WAV", "AAC":
        return "waveform"
    case "PDF":
        return "doc.richtext"
    case "ZIP":
        return "doc.zipper"
    default:
        return "doc"
    }
}

func attachmentTint(_ attachment: Attachment) -> Color {
    switch attachmentSymbol(attachment) {
    case "photo": return .orange
    case "film": return .purple
    case "waveform": return .pink
    case "doc.richtext": return .red
    case "doc.zipper": return .brown
    default: return .blue
    }
}

func chatTint(_ id: Int64) -> Color {
    let palette: [Color] = [.blue, .teal, .orange, .purple, .pink, .indigo, .green, .brown]
    let index = Int(abs(id)) % palette.count
    return palette[index]
}

struct SymbolTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(tint.opacity(0.14))
            Image(systemName: symbol)
                .font(.system(size: size * 0.45, weight: .medium))
                .foregroundStyle(tint)
        }
        .frame(width: size, height: size)
    }
}

struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
    }
}

struct EmptyHint: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
