import SwiftUI
import MessagesDietCore

struct DuplicatesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showCollapseConfirmation = false

    var body: some View {
        Group {
            if model.isFindingDuplicates {
                scanningView
            } else if let result = model.duplicateResult {
                resultsView(result)
            } else {
                startView
            }
        }
    }

    private var startView: some View {
        VStack(spacing: 16) {
            SymbolTile(symbol: "doc.on.doc", tint: .dietAccent, size: 64)
            Text("Find duplicate attachments")
                .font(.title2.weight(.semibold))
            Text("If two attachments are byte-for-byte identical, Messages stores both. Collapsing makes them share one copy on disk without deleting either one.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 460)
            Button("Find Duplicates") {
                model.findDuplicates()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Text("Only files already on this Mac are read. Nothing is uploaded.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var scanningView: some View {
        VStack(spacing: 16) {
            if let progress = model.duplicateProgress, progress.total > 0 {
                ProgressView(value: Double(progress.done), total: Double(progress.total))
                    .frame(width: 340)
                Text("Comparing \(progress.done) of \(progress.total) files…")
                    .font(.callout)
                    .monospacedDigit()
            } else {
                ProgressView()
                    .controlSize(.large)
                Text("Looking for files that share a size…")
                    .font(.callout)
            }
            Text("Only files with an identical size get hashed.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func resultsView(_ result: DuplicateScanResult) -> some View {
        let duplicateCount = result.groups.reduce(0) { $0 + max(0, $1.copyCount - 1) }
        let sharedOnly = result.sharedOnlyGroupCount > 0 && result.groups.isEmpty
        let title: String
        let subtitle: String
        if result.groups.isEmpty {
            title = sharedOnly ? "Duplicates already share storage" : "No duplicates found"
            subtitle = sharedOnly
                ? "\(result.candidateFileCount) same-size \(result.candidateFileCount == 1 ? "file was" : "files were") compared. Every exact match is already collapsed."
                : "\(result.candidateFileCount) same-size \(result.candidateFileCount == 1 ? "file was" : "files were") compared. None matched."
        } else {
            title = "\(result.groups.count) duplicate group\(result.groups.count == 1 ? "" : "s")"
            subtitle = "\(formattedBytes(result.totalReclaimableBytes)) reclaimable · \(result.candidateFileCount) same-size \(result.candidateFileCount == 1 ? "file" : "files") compared"
        }

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !result.groups.isEmpty {
                    Button(model.isPro ? "Collapse all duplicates…" : "Unlock collapsing — Pro") {
                        if model.isPro {
                            showCollapseConfirmation = true
                        } else {
                            model.showPaywall(reason: "Collapsing duplicate attachments is part of Pro.")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isWorking || model.isFindingDuplicates)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 10)

            if result.groups.isEmpty {
                EmptyHint(
                    symbol: "checkmark.circle",
                    title: sharedOnly ? "Nothing more to reclaim" : "Nothing to collapse",
                    message: sharedOnly
                        ? "The matching attachments already share their storage. No extra space is being used."
                        : "No two attachments have the same bytes. Your messages are already as small as this check can make them."
                )
            } else {
                List {
                    ForEach(result.groups) { group in
                        DuplicateGroupRow(group: group)
                    }
                }
                .listStyle(.inset)
            }
        }
        .confirmationDialog(
            "Collapse \(duplicateCount) duplicate file\(duplicateCount == 1 ? "" : "s")?",
            isPresented: $showCollapseConfirmation,
            titleVisibility: .visible
        ) {
            Button("Collapse \(duplicateCount) duplicate file\(duplicateCount == 1 ? "" : "s")", role: .destructive) {
                model.collapseDuplicates()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each duplicate becomes a copy that shares one set of bytes on disk with the original. Every file stays in place and still opens. Nothing is deleted.")
        }
    }
}

struct DuplicateGroupRow: View {
    let group: DuplicateGroup

    private var chatCount: Int {
        Set(group.attachments.flatMap { $0.chatIDs }).count
    }

    var body: some View {
        HStack(spacing: 10) {
            if let first = group.attachments.first {
                SymbolTile(symbol: attachmentSymbol(first), tint: attachmentTint(first), size: 30)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(group.fileName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(group.copyCount) identical copies · \(formattedBytes(group.fileSize)) each · \(chatCount) conversation\(chatCount == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text("Reclaim \(formattedBytes(group.reclaimableBytes))")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color.dietAccent)
        }
        .padding(.vertical, 4)
        .help(group.attachments.map { $0.pathForDisplay }.joined(separator: "\n"))
    }
}
