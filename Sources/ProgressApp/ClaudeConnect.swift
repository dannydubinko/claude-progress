import AppKit
import ProgressCore

/// The "Connect Claude Code" and "Disconnect" buttons: always says what will change and asks first.
@MainActor
enum ClaudeConnect {
    /// The helper inside the app (or next to it in a test build).
    static var bundledHelper: URL {
        URL(fileURLWithPath: Bundle.main.executablePath ?? "").deletingLastPathComponent().appendingPathComponent("progress")
    }

    static func ask(connect: Bool) {
        let file = (ClaudeHooks.settingsFile.path as NSString).abbreviatingWithTildeInPath
        let a = NSAlert()
        a.messageText = connect ? "Connect Claude Code?" : "Disconnect Claude Code?"
        a.informativeText = connect
            ? "Progress will add five hooks to \(file). Each runs a small Progress helper when a session starts working, needs you, finishes or closes, so the pop-up can show it. The helper notes the folder and state on this Mac and sends nothing anywhere.\n\nYour other settings are kept (the file may be laid out differently). A copy of the old file is saved next to it."
            : "Progress will take its own hooks out of \(file) and leave everything else. A copy of the old file is saved next to it."
        a.addButton(withTitle: connect ? "Connect" : "Disconnect")
        a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        do {
            if connect { try ClaudeHooks.connect(helperSource: bundledHelper) } else { try ClaudeHooks.disconnect() }
        } catch {
            let e = NSAlert()
            e.messageText = "Nothing was changed"
            e.informativeText = error.localizedDescription
            e.runModal()
        }
        NotificationCenter.default.post(name: .claudeConnection, object: nil)
    }

    /// After an update of the app, the hooks should run the new helper.
    static func refreshHelper() {
        if ClaudeHooks.isConnected, FileManager.default.isExecutableFile(atPath: bundledHelper.path) {
            try? ClaudeHooks.installHelper(from: bundledHelper)
        }
    }
}

extension Notification.Name { static let claudeConnection = Notification.Name("progressClaudeConnection") }
