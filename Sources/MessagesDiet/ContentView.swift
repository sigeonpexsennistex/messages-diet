import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            switch model.access {
            case .loading:
                LoadingView()
            case .needsAccess(let detail):
                AccessView(detail: detail)
            case .ready:
                MainView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { model.start() }
        .alert(item: $model.alert) { info in
            if let retry = info.retryRemoval {
                return Alert(
                    title: Text(info.title),
                    message: Text(info.message),
                    primaryButton: .destructive(Text("Quit Messages")) {
                        model.quitMessagesAndRetry(removing: retry)
                    },
                    secondaryButton: .cancel(Text("Not now"))
                )
            }
            return Alert(
                title: Text(info.title),
                message: Text(info.message),
                dismissButton: .default(Text("OK"))
            )
        }
    }
}

struct LoadingView: View {
    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("Looking at your Messages…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

struct AccessView: View {
    @EnvironmentObject private var model: AppModel
    let detail: String

    private let steps: [(String, String)] = [
        ("1", "Press Open Full Disk Access. System Settings opens on the right pane."),
        ("2", "Turn on Messages Diet. If it is not listed, press the + button and pick it from Applications."),
        ("3", "Come back here and press Try Again. If it still cannot read Messages, quit and reopen the app.")
    ]

    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(Color.dietAccent.opacity(0.14))
                    .frame(width: 92, height: 92)
                Image(systemName: "lock.open.shield")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(Color.dietAccent)
            }

            Text("Let Messages Diet read your Messages database")
                .font(.system(size: 24, weight: .semibold))
                .multilineTextAlignment(.center)

            Text("macOS protects the Messages database. Give Messages Diet Full Disk Access and it can show which conversations hold the space. Nothing leaves this Mac.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 530)

            VStack(alignment: .leading, spacing: 12) {
                ForEach(steps, id: \.0) { number, text in
                    HStack(alignment: .top, spacing: 12) {
                        Text(number)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.dietAccent.opacity(0.14)))
                            .foregroundStyle(Color.dietAccent)
                        Text(text)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: 540)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.045)))

            HStack(spacing: 10) {
                Button {
                    model.openFullDiskAccessSettings()
                } label: {
                    Label("Open Full Disk Access", systemImage: "gear")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Try Again") { model.reload() }
                    .controlSize(.large)

                Button("Show App in Finder") { model.revealAppInFinder() }
                    .controlSize(.large)
            }

            Text(detail)
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 540)
        }
        .padding(40)
    }
}
