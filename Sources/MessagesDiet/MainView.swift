import SwiftUI
import MessagesDietCore

struct MainView: View {
    enum Tab {
        case conversations
        case duplicates
    }

    @EnvironmentObject private var model: AppModel
    @State private var tab: Tab = .conversations

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                switch tab {
                case .conversations:
                    ConversationsView()
                case .duplicates:
                    DuplicatesView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if model.isWorking {
                Divider()
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text(model.workingLabel)
                        .font(.callout)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(.thinMaterial)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var summaryLine: String {
        let conversations = model.chats.count
        let files = model.totalAttachmentCount
        return "\(conversations) \(conversations == 1 ? "conversation" : "conversations") with attachments · \(files) \(files == 1 ? "file" : "files") · nothing uploaded"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MESSAGES DIET")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(formattedBytes(model.totalAttachmentBytes))
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("in Messages attachments")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    Text(summaryLine)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 8) {
                    if model.lastRemoval != nil {
                        Button {
                            model.undoLastRemoval()
                        } label: {
                            Label("Undo last removal", systemImage: "arrow.uturn.backward")
                        }
                        .disabled(model.isWorking)
                        .help("Put the last removed attachments and their database rows back")
                    }
                    Button {
                        model.reload()
                    } label: {
                        Label("Rescan", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.isScanning || model.isWorking)
                }
            }

            Picker("View", selection: $tab) {
                Text("Conversations").tag(Tab.conversations)
                Text("Duplicates").tag(Tab.duplicates)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 300)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }
}
