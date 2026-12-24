import SwiftUI
import MessagesDietCore

@main
struct MessagesDietApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Messages Diet") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 980, minHeight: 640)
        }
        .defaultSize(width: 1120, height: 740)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Divider()
                Button("Messages Diet Pro…") {
                    model.showPaywall()
                }
                Button("Show Backups and Archive Folder") {
                    model.revealSupportFolder()
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])

                Button("Rescan Messages") {
                    model.reload()
                }
                .keyboardShortcut("r", modifiers: [.command])

                Divider()
                Button("Export Storage Report as CSV…") {
                    model.exportReport(.csv)
                }
                Button("Export Storage Report as HTML…") {
                    model.exportReport(.html)
                }
            }
        }
    }
}
