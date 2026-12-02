import SwiftUI

@main
struct RigolViewerApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @StateObject private var stream = ScopeStream()

    var body: some Scene {
        Window("Rigol Viewer", id: "main") {
            ContentView(stream: stream)
        }
        .defaultSize(width: 1000, height: 760)
        .commands {
            CommandGroup(replacing: .saveItem) {
                Button("Save Image…") { stream.saveImage() }
                    .keyboardShortcut("s")
                    .disabled(!stream.canExportImage)
                Button("Export CSV…") { stream.exportCSV() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!stream.canExportCSV)
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Copy Image") { stream.copyImage() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(!stream.canExportImage)
            }
            CommandGroup(before: .toolbar) {
                ForEach(Array(ViewMode.allCases.enumerated()), id: \.element) { index, mode in
                    Button(mode.title) { stream.mode = mode }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
                Divider()
            }
        }

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
