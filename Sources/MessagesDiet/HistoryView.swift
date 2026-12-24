import AppKit
import QuickLook
import SwiftUI
import MessagesDietCore

/// Pro: browse every archived removal batch and restore any one of them.
struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var previewURL: URL?

    var body: some View {
        if model.isPro {
            history
        } else {
            lockedView
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Removal history")
                        .font(.title2.weight(.semibold))
                    Text("Every removal is archived on this Mac. Restore any batch — not just the last one.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Archive Folder") {
                    model.revealSupportFolder()
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 10)

            if model.removalHistory.isEmpty {
                EmptyHint(
                    symbol: "clock.arrow.circlepath",
                    title: "No removals yet",
                    message: "When you remove attachments, their archive batches appear here. You can restore any of them."
                )
            } else {
                List {
                    ForEach(model.removalHistory) { stored in
                        HistoryBatchRow(stored: stored, previewURL: $previewURL)
                    }
                }
                .listStyle(.inset)
            }
        }
        .quickLookPreview($previewURL)
    }

    private var lockedView: some View {
        VStack(spacing: 14) {
            SymbolTile(symbol: "clock.arrow.circlepath", tint: .dietAccent, size: 64)
            Text("Removal history is part of Pro")
                .font(.title2.weight(.semibold))
            Text("See every archived removal, restore any earlier batch, and browse the archive with Quick Look.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            Button("See Messages Diet Pro — \(ProProduct.priceLabel) once") {
                model.showPaywall(reason: "The removal history and archive browser are part of Pro.")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HistoryBatchRow: View {
    @EnvironmentObject private var model: AppModel
    let stored: StoredRemoval
    @Binding var previewURL: URL?
    @State private var isExpanded = false

    private var record: RemovalRecord { stored.record }
    private var dateText: String {
        record.createdAt.formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                SymbolTile(symbol: "archivebox", tint: .dietAccent, size: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(record.removedCount) attachment\(record.removedCount == 1 ? "" : "s") · \(formattedBytes(record.removedBytes))")
                        .font(.callout.weight(.medium))
                    Text("Removed \(dateText) · \(record.fileMoves.count) archived file\(record.fileMoves.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Button(isExpanded ? "Hide files" : "Files (\(record.fileMoves.count))") {
                    isExpanded.toggle()
                }
                .controlSize(.small)

                Button("Restore") {
                    model.undo(stored)
                }
                .controlSize(.small)
                .help("Put this batch's files and database rows back")
                .disabled(model.isWorking)
            }

            if isExpanded {
                if record.fileMoves.isEmpty {
                    Text("No archived files in this batch — database rows only.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 42)
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(record.fileMoves, id: \.archivePath) { move in
                            archivedFileRow(move)
                        }
                    }
                    .padding(.leading, 42)
                }
            }
        }
        .padding(.vertical, 5)
    }

    private func archivedFileRow(_ move: FileMove) -> some View {
        let archiveURL = URL(fileURLWithPath: move.archivePath)
        let originalName = URL(fileURLWithPath: move.originalPath).lastPathComponent
        let exists = FileManager.default.fileExists(atPath: archiveURL.path)
        return HStack(spacing: 8) {
            Image(systemName: exists ? "doc" : "questionmark.folder")
                .foregroundStyle(.secondary)
            Text(originalName)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if exists {
                Button("Quick Look") {
                    previewURL = archiveURL
                }
                .controlSize(.small)
                Button("Reveal") {
                    NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
                }
                .controlSize(.small)
            } else {
                Text("Archive file missing")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
