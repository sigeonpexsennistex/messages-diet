import AppKit
import SwiftUI
import MessagesDietCore

struct ConversationsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 320)
            Divider()
            detail
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search conversations", text: $model.searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            if model.filteredChats.isEmpty {
                Text("No conversations match.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: chatSelection) {
                    ForEach(model.filteredChats) { chat in
                        ChatRow(chat: chat)
                            .tag(chat.id)
                    }
                }
                .listStyle(.sidebar)
            }
        }
    }

    private var chatSelection: Binding<Int64?> {
        Binding(
            get: { model.selectedChatID },
            set: { newValue in
                if model.selectedChatID != newValue {
                    model.selectedChatID = newValue
                    model.selectedAttachmentIDs = []
                }
            }
        )
    }

    @ViewBuilder
    private var detail: some View {
        if let chat = model.selectedChat {
            ChatDetailView(chat: chat)
                .id(chat.id)
        } else if model.chats.isEmpty {
            EmptyHint(
                symbol: "checkmark.circle",
                title: "No attachments in Messages",
                message: "Every conversation is free of attachments. Nothing to clean up."
            )
        } else {
            EmptyHint(
                symbol: "message",
                title: "Choose a conversation",
                message: "Pick a conversation on the left to see the files it holds."
            )
        }
    }
}

struct ChatRow: View {
    let chat: ChatSummary

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(chatTint(chat.id).opacity(0.16))
                Text(chat.initials)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(chatTint(chat.id))
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(chat.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text("\(chat.attachmentCount) \(chat.attachmentCount == 1 ? "attachment" : "attachments") · \(chat.messageCount) \(chat.messageCount == 1 ? "message" : "messages")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Text(formattedBytes(chat.attachmentBytes))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct ChatDetailView: View {
    @EnvironmentObject private var model: AppModel
    let chat: ChatSummary
    @State private var showRemoveConfirmation = false
    @State private var attachmentSearchText = ""
    @State private var kindFilter: AttachmentKind?
    @State private var ageFilter: AttachmentAge = .any
    @State private var sizeFilter: AttachmentSizeThreshold = .any

    private var attachments: [Attachment] { model.selectedAttachments }
    private var activeFilter: AttachmentFilter {
        AttachmentFilter(searchText: attachmentSearchText, kind: kindFilter, age: ageFilter, size: sizeFilter)
    }
    private var visibleAttachments: [Attachment] { activeFilter.apply(to: attachments) }
    private var selected: [Attachment] {
        let visibleIDs = Set(visibleAttachments.map { $0.id })
        return model.selectedRemovalCandidates.filter { visibleIDs.contains($0.id) }
    }
    private var allSelected: Bool {
        !visibleAttachments.isEmpty && visibleAttachments.allSatisfy { model.selectedAttachmentIDs.contains($0.id) }
    }

    private func clearFilters() {
        attachmentSearchText = ""
        kindFilter = nil
        ageFilter = .any
        sizeFilter = .any
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(chat.name)
                    .font(.system(size: 26, weight: .bold))
                    .lineLimit(2)
                    .textSelection(.enabled)
                Text(chat.subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if chat.isUnlinkedAttachments {
                    Text("These attachment records are not linked to any message in chat.db. They still take up space on this Mac.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    StatTile(value: "\(chat.attachmentCount)", label: chat.attachmentCount == 1 ? "attachment" : "attachments")
                    StatTile(value: formattedBytes(chat.attachmentBytes), label: "size")
                    StatTile(value: "\(chat.messageCount)", label: chat.messageCount == 1 ? "message" : "messages")
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 14)

            HStack(spacing: 8) {
                Text("Attachments")
                    .font(.headline)
                if model.isPro, activeFilter.isActive {
                    Text("Showing \(visibleAttachments.count) of \(attachments.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.isPro {
                    Button(allSelected ? "Clear selection" : (activeFilter.isActive ? "Select matching" : "Select all")) {
                        if allSelected {
                            model.selectedAttachmentIDs = []
                        } else {
                            model.selectedAttachmentIDs = Set(visibleAttachments.map { $0.id })
                        }
                    }
                    .disabled(visibleAttachments.isEmpty || model.isWorking)

                    Button(role: .destructive) {
                        showRemoveConfirmation = true
                    } label: {
                        Text(selected.isEmpty ? "Remove selected…" : "Remove \(selected.count) selected…")
                    }
                    .disabled(selected.isEmpty || model.isWorking)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 6)

            if model.isPro {
                filterBar
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            } else {
                ProUpsellRow(text: "Search, filters, bulk selection and removal are part of Pro.")
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }

            if visibleAttachments.isEmpty {
                EmptyHint(
                    symbol: "line.3.horizontal.decrease.circle",
                    title: activeFilter.isActive ? "No attachments match" : "No attachments in this chat",
                    message: activeFilter.isActive
                        ? "Try a different search or clear the filters."
                        : "This conversation has no attachment files."
                )
            } else {
                List(selection: attachmentSelection) {
                    ForEach(visibleAttachments) { attachment in
                        AttachmentRow(attachment: attachment)
                            .tag(attachment.id)
                    }
                }
                .listStyle(.inset)
            }

            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                Text("Removing an attachment keeps the message text. Files are archived first, and a copy of chat.db is saved.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
        }
        .confirmationDialog(
            "Remove \(selected.count) attachment\(selected.count == 1 ? "" : "s")?",
            isPresented: $showRemoveConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove \(selected.count) attachment\(selected.count == 1 ? "" : "s")", role: .destructive) {
                model.remove(selected)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The files move to Messages Diet's archive and are removed from Messages. Chat text stays. A backup of chat.db is saved first. If Messages in iCloud is on, this change may sync to your other devices.")
        }
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Search files", text: $attachmentSearchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 210)

                Picker("Type", selection: $kindFilter) {
                    Text("All types").tag(Optional<AttachmentKind>.none)
                    ForEach(AttachmentKind.allCases) { kind in
                        Text(kind.title).tag(Optional(kind))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 112)

                Picker("Age", selection: $ageFilter) {
                    ForEach(AttachmentAge.allCases) { age in
                        Text(age.title).tag(age)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 155)

                Picker("Size", selection: $sizeFilter) {
                    ForEach(AttachmentSizeThreshold.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 125)

                if activeFilter.isActive {
                    Button("Clear") { clearFilters() }
                        .buttonStyle(.link)
                }
                Spacer(minLength: 0)
            }
        }
        .onChange(of: activeFilter) { _, _ in
            // Do not leave hidden files selected when a filter changes.
            model.selectedAttachmentIDs = []
        }
    }

    private var attachmentSelection: Binding<Set<Int64>> {
        Binding(
            get: { model.selectedAttachmentIDs },
            set: { model.selectedAttachmentIDs = $0 }
        )
    }
}

struct AttachmentRow: View {
    let attachment: Attachment

    var body: some View {
        HStack(spacing: 10) {
            SymbolTile(symbol: attachmentSymbol(attachment), tint: attachmentTint(attachment), size: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.displayName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(formattedBytes(attachment.size))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                if !attachment.existsOnDisk {
                    Label("Not on this Mac", systemImage: "icloud.slash")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 3)
        .help(attachment.pathForDisplay)
    }

    private var subtitle: String {
        var parts = [attachment.kindLabel]
        if let date = attachment.createdDate {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        return parts.joined(separator: " · ")
    }
}
