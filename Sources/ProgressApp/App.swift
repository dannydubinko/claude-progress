import SwiftUI
import ProgressCore
import ServiceManagement

@main
enum Launcher {
    static func main() {
        // "--login on" / "--login off": switch opening at login, say how it went, and stop.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--login"), i + 1 < args.count {
            do {
                if args[i + 1] == "on" { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                print("open at login: \(SMAppService.mainApp.status == .enabled ? "on" : "off")")
            } catch { print("open at login failed: \(error.localizedDescription)"); exit(1) }
            return
        }
        if ProcessInfo.processInfo.environment["PROGRESS_SCAN"] != nil {   // for testing: print what the watcher sees
            for s in SessionScan.scan() ?? [] { print("session | \(s.name)") }
            for j in JobStore.readAll() where j.kind == .claude { print("link | \(j.id) | \(UnreadSessions.link(j.id)?.absoluteString ?? "-")") }
            print("unread | \(UnreadSessions.load(JobStore.readAll(), remember: false).sorted())")
            print("still running a command | \(ProcessWatcher.busy(ProcessWatcher.rows()).sorted())")
            let rows = ProcessWatcher.rows(), seen = ProcessWatcher.scan(rows), reported = JobStore.readAll()
            let owners = Owners.find(reported + seen, parents: Dictionary(rows.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a }))
            let titles = SessionTitles.load(reported)
            for j in seen { print("\(j.kind.rawValue) | \(j.project) | \(j.title) | \(j.state.rawValue) | \(Int(j.updated - j.started)) s | pid \(j.pid) | from \(owners[j.id].map { titles[$0] ?? $0 } ?? "-")") }
            return
        }
        if let out = ProcessInfo.processInfo.environment["PROGRESS_RENDER"], !out.isEmpty {
            MainActor.assumeIsolated { RenderTool.run(to: out) }
        } else {
            MainActor.assumeIsolated {
                let app = NSApplication.shared
                app.setActivationPolicy(.accessory)
                let delegate = AppDelegate()
                app.delegate = delegate
                app.run()
            }
        }
    }
}

/// Draws the pop-up and menu bar strip to a PNG (used for the renders). No screen access needed.
@MainActor
enum RenderTool {
    static func run(to path: String) {
        let e = ProcessInfo.processInfo.environment
        let store = Store()
        store.isStatic = true
        if let names = e["PROGRESS_OPEN_NAMES"] {   // for testing: pretend these sessions are open ("name,name")
            store.openSessions = names.split(separator: ",").map { OpenSession(name: String($0), project: String($0).components(separatedBy: " · ")[0]) }
        }
        store.show = e["PROGRESS_SHOW"] ?? "All"
        store.themeFamily = e["PROGRESS_THEME"] ?? "glass"
        store.appearance = e["PROGRESS_MODE"] ?? "dark"
        store.barStyle = e["PROGRESS_BAR"] ?? "ring"
        store.fontChoice = e["PROGRESS_FONT"] ?? "theme"
        store.fontScale = Double(e["PROGRESS_FSIZE"] ?? "") ?? 1.0
        if e["PROGRESS_FIT"] != nil {
            // Test: how tall does SwiftUI say the pop-up wants to be?
            store.jobs = JobStore.readAll()
            let h = NSHostingView(rootView: PopupView(store: store))
            print("pop-up wants \(h.fittingSize.width) x \(h.fittingSize.height) pt")
        }
        switch e["PROGRESS_FIRSTRUN"] {
        case "found": store.forceFound = true; store.warmthChoice = ""
        case "missing": store.forceFound = false; store.warmthChoice = ""
        default: store.warmthChoice = e["PROGRESS_NOWARMTH"] != nil ? "declined" : "connected"
        }
        if e["PROGRESS_NOWARMTH"] != nil { store.warmthChoice = "declined" }
        store.warmth = WarmthInfo(line: e["PROGRESS_WARMTH"] ?? "Warmth: Build mode · chip 48°", pausedNow: false)
        var jobs = JobStore.readAll()
        jobs.sort { $0.started < $1.started }
        store.jobs = jobs
        store.owners = Owners.find(jobs, parents: [:])
        store.sessionTitles = SessionTitles.load(jobs)
        store.unread = UnreadSessions.load(jobs, remember: false)
        store.lit = e["PROGRESS_LIT"]   // for testing: draw a row as just clicked
        if e["PROGRESS_SETTINGS"] != nil {
            let v = SettingsView(store: store).background(Color(nsColor: store.theme.dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.95, alpha: 1)))
                .environment(\.colorScheme, store.theme.dark ? .dark : .light)
            let r = ImageRenderer(content: v); r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: path)); print("wrote \(path)") }
            return
        }
        let title = e["PROGRESS_TITLE"] ?? ""
        let view = VStack(alignment: .leading, spacing: 14) {
            if !title.isEmpty { Text(title).font(.system(size: 13, weight: .semibold)).foregroundColor(store.theme.dark ? .white.opacity(0.7) : .black.opacity(0.6)) }
            // Drawn like the right end of the Mac's menu bar, so it is clear where the icon lives.
            HStack(spacing: 12) {
                Text("Mac menu bar").font(.system(size: 11)).opacity(0.5).fixedSize()
                Spacer(minLength: 8)
                MenuLabel(store: store)
                    .padding(.horizontal, 7)
                    .background(RoundedRectangle(cornerRadius: 6).fill(store.theme.dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)))
                Image(systemName: "battery.75percent")
                Text("9:41 AM").fixedSize()
            }
            .foregroundColor(store.theme.dark ? .white : .black)
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(width: 340)
            .background(RoundedRectangle(cornerRadius: 8).fill(store.theme.dark ? Color(white: 1, opacity: 0.09) : Color(white: 1, opacity: 0.6)))
            PopupView(store: store)
                .clipShape(RoundedRectangle(cornerRadius: store.theme.popRadius))
                .overlay(RoundedRectangle(cornerRadius: store.theme.popRadius).stroke(store.theme.border, lineWidth: 1))
        }
        .padding(24).fixedSize()
        .background(store.theme.dark ? Color(red: 0.05, green: 0.05, blue: 0.07) : Color(red: 0.86, green: 0.85, blue: 0.84))
        
        let r = ImageRenderer(content: view)
        r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
            print("wrote \(path)")
        } else { print("render failed") }
    }
}
