import SwiftUI
import ServiceManagement
import ProgressCore

/// The Settings window. Modelled on Warmth's: a fake menu bar is pinned at the top and always shows
/// what your choices will look like. Look choices wait for "Apply"; switches (alerts) work at once.
enum Wallpaper {
    static func gradient(_ dark: Bool) -> LinearGradient {
        LinearGradient(colors: (dark ? [0x1c2440, 0x39244f] : [0xdfe8f5, 0xf1e3ea]).map { Color(hex: UInt32($0)) },
                       startPoint: .leading, endPoint: .trailing)
    }
}

/// Made-up jobs so the preview is never empty. "My jobs" switches to your real ones.
enum SampleJobs {
    static func make(small: Bool = false) -> [Job] {
        let n = Date().timeIntervalSince1970
        func j(_ id: String, _ kind: JobKind, _ title: String, _ state: JobState = .running, ago: Double,
               step: Int? = nil, steps: Int? = nil, name: String? = nil, count: Int? = nil, total: Int? = nil,
               failed: Int? = nil, ended: Double? = nil, detail: String? = nil, usual: Double? = nil) -> Job {
            Job(id: id, project: "my-app", kind: kind, title: title, state: state, step: step, steps: steps,
                stepName: name, count: count, total: total, failedCount: failed, started: n - ago, updated: n,
                ended: ended, pid: 0, detail: detail, usual: usual)
        }
        var out = [
            j("a", .build, "Build · Mac", ago: 250, name: "fix/double-tap", count: 310, total: 500),
            j("b", .test, "Tests · iPad", ago: 130, count: 214, total: 700),
            j("c", .release, "Release upload", ago: 400, step: 3, steps: 5, name: "Archive Mac", usual: 390),
        ]
        if small {
            out.append(j("d", .lint, "Lint", .failed, ago: 60, failed: 2, ended: n, detail: "SwiftLint: 2 violations"))
            return out
        }
        out += [
            j("d", .claude, "my-app", ago: 95),
            j("e", .claude, "my-library", .waiting, ago: 600, detail: "Allow Bash: swift build?"),
            j("f", .pr, "PR checks #41", ago: 300, name: "ui-tests running", count: 4, total: 6),
            j("g", .deploy, "Deploy · site", ago: 40, step: 2, steps: 3, name: "Uploading"),
            j("h", .lint, "Lint", .failed, ago: 60, failed: 2, ended: n, detail: "SwiftLint: 2 violations"),
        ]
        return out
    }
}

enum PreviewStore {
    /// A store that never saves anything and never alerts: only used to draw examples.
    @MainActor static func make(dark: Bool, small: Bool = false) -> Store {
        let s = Store()
        s.isStatic = true
        s.appearance = dark ? "dark" : "light"
        s.acknowledged = []
        s.show = "All"
        s.warmthChoice = "declined"
        s.jobs = SampleJobs.make(small: small)
        return s
    }
}

struct Draft: Equatable {
    var bar: String, font: String, scale: Double, family: String, appearance: String
}

struct SettingsView: View {
    @ObservedObject var store: Store
    @Environment(\.colorScheme) private var scheme
    private var tabState = State<Int>(initialValue: 0)
    private var tab: Int { get { tabState.wrappedValue } nonmutating set { tabState.wrappedValue = newValue } }
    private var draftState: State<Draft>
    private var draft: Draft { get { draftState.wrappedValue } nonmutating set { draftState.wrappedValue = newValue } }
    private var hoverBarState = State<String?>(initialValue: nil)
    private var hoverBar: String? { get { hoverBarState.wrappedValue } nonmutating set { hoverBarState.wrappedValue = newValue } }
    private var hoverFontState = State<String?>(initialValue: nil)
    private var hoverFont: String? { get { hoverFontState.wrappedValue } nonmutating set { hoverFontState.wrappedValue = newValue } }
    private var hoverFamilyState = State<String?>(initialValue: nil)
    private var hoverFamily: String? { get { hoverFamilyState.wrappedValue } nonmutating set { hoverFamilyState.wrappedValue = newValue } }
    private var liveState = State<Bool>(initialValue: false)
    private var live: Bool { get { liveState.wrappedValue } nonmutating set { liveState.wrappedValue = newValue } }
    private var copiedState = State<Bool>(initialValue: false)
    private var copied: Bool { get { copiedState.wrappedValue } nonmutating set { copiedState.wrappedValue = newValue } }
    @StateObject private var darkP = PreviewStore.make(dark: true)
    @StateObject private var lightP = PreviewStore.make(dark: false)
    @StateObject private var popP = PreviewStore.make(dark: true, small: true)
    @AppStorage("alertRelease") private var alertRelease = true
    @AppStorage("alertClaude") private var alertClaude = true
    @AppStorage("watchProcs") private var watchProcs = true
    @AppStorage("sessions") private var sessionsMode = "all"
    private var connectedState = State<Bool>(initialValue: ClaudeHooks.isConnected)
    private var connected: Bool { get { connectedState.wrappedValue } nonmutating set { connectedState.wrappedValue = newValue } }
    private var atLoginState = State<Bool>(initialValue: SMAppService.mainApp.status == .enabled)
    private var atLogin: Bool { get { atLoginState.wrappedValue } nonmutating set { atLoginState.wrappedValue = newValue } }

    init(store: Store) {
        self.store = store
        let e = ProcessInfo.processInfo.environment   // only used by the render test
        tabState = State(initialValue: Int(e["PROGRESS_TAB"] ?? "") ?? 0)
        draftState = State(initialValue: Draft(bar: e["PROGRESS_DRAFT_BAR"] ?? store.barStyle, font: store.fontChoice, scale: store.fontScale,
                                          family: store.themeFamily, appearance: store.appearance))
    }

    var committed: Draft { Draft(bar: store.barStyle, font: store.fontChoice, scale: store.fontScale, family: store.themeFamily, appearance: store.appearance) }
    var dirty: Bool { draft != committed }
    /// What the preview shows: the draft, plus whatever you are pointing at.
    var shown: Draft {
        var d = draft
        if let h = hoverBar { d.bar = h }
        if let h = hoverFont { d.font = h }
        if let h = hoverFamily { d.family = h }
        return d
    }

    func sync() {
        let d = shown
        for p in [darkP, lightP, popP] {
            p.barStyle = d.bar; p.fontChoice = d.font; p.fontScale = d.scale; p.themeFamily = d.family
        }
        popP.appearance = d.appearance == "auto" ? (store.systemDark ? "dark" : "light") : d.appearance
        if live { for p in [darkP, lightP] { p.jobs = store.jobs } } else {
            for p in [darkP, lightP] where p.jobs.count < 3 { p.jobs = SampleJobs.make() }
        }
    }

    // MARK: pieces

    func strip(_ dark: Bool) -> some View {
        let p = dark ? darkP : lightP
        let fg: Color = dark ? .white : .black
        return HStack(spacing: 13) {
            Text(dark ? "Your menu bar (dark)" : "Your menu bar (light)").font(.system(size: 10)).foregroundColor(fg.opacity(0.45))
            Spacer()
            BarContent(store: p, fg: fg)
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Text("Thu 9:41 AM").monospacedDigit().lineLimit(1).fixedSize()
        }
        .font(.system(size: 13, weight: .medium)).foregroundColor(fg)
        .padding(.horizontal, 13).frame(height: 34)
        .background(Wallpaper.gradient(dark))
    }

    var header: some View {
        VStack(spacing: 0) {
            strip(store.systemDark)
            HStack(spacing: 8) {
                if dirty {
                    Circle().fill(Color.orange).frame(width: 8, height: 8)
                    Text("Preview only. Not applied yet.").font(.system(size: 12, weight: .medium))
                    Spacer()
                    button("Revert", primary: false) { draft = committed; hoverBar = nil; hoverFont = nil; hoverFamily = nil }
                    button("Apply", primary: true) { apply() }
                } else {
                    Text(live ? "Your real jobs" : "Example jobs").font(.system(size: 12)).foregroundColor(.secondary)
                    Spacer()
                    button(live ? "Show examples" : "Show my jobs", primary: false) { live.toggle(); sync() }
                }
            }
            .padding(.horizontal, 16).frame(height: 38)
            .background(Color.primary.opacity(0.05))
            tabBar
        }
    }

    func button(_ s: String, primary: Bool, _ action: @escaping () -> Void) -> some View {
        Text(s).font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 5)
            .foregroundColor(primary ? .white : .primary)
            .background(RoundedRectangle(cornerRadius: 7).fill(primary ? Color.accentColor : Color.primary.opacity(0.10)))
            .contentShape(Rectangle()).onTapGesture(perform: action)
    }

    var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(Array(["Menu bar", "Look", "General"].enumerated()), id: \.offset) { i, n in
                Text(n).font(.system(size: 13, weight: tab == i ? .semibold : .regular))
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7).fill(tab == i ? Color.primary.opacity(0.12) : Color.clear))
                    .contentShape(Rectangle()).onTapGesture { tab = i }
            }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.06)))
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    func apply() {
        store.barStyle = draft.bar; store.fontChoice = draft.font; store.fontScale = draft.scale
        store.themeFamily = draft.family; store.appearance = draft.appearance
        hoverBar = nil; hoverFont = nil; hoverFamily = nil
    }

    func tile(_ selected: Bool, _ onHover: @escaping (Bool) -> Void, _ tap: @escaping () -> Void, @ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
            .contentShape(Rectangle()).onTapGesture(perform: tap).onHover(perform: onHover)
    }

    func section(_ title: String, _ note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
            if let note { Text(note).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    // MARK: tabs

    var barTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            section("Pick one", "Point at a style to try it, click to pick it, then Apply. Red ✕ = something failed. Amber number = Claude needs you.")
            ForEach(BarStyle.all, id: \.id) { b in
                let dark = store.systemDark
                tile(draft.bar == b.id, { hoverBar = $0 ? b.id : nil; sync() }, { draft.bar = b.id; sync() }) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.name).font(.system(size: 13, weight: draft.bar == b.id ? .semibold : .regular))
                            Text(BarStyle.why[b.id] ?? "").font(.system(size: 11)).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        BarContent(store: dark ? darkP : lightP, fg: dark ? .white : .black, styleOverride: b.id)
                            .padding(.horizontal, 10)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Wallpaper.gradient(dark)))
                    }
                }
            }
        }
    }

    var lookTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                section("Preview", "The pop-up with your pending choices. Point at a colour or a font to try it.")
                HStack {
                    Spacer()
                    PopupView(store: popP).fixedSize().scaleEffect(0.62, anchor: .topLeading)
                        .frame(width: 340 * 0.62, height: 275, alignment: .topLeading).clipped()
                        .allowsHitTesting(false)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Spacer()
                }
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    section("Colours")
                    HStack(spacing: 6) {
                        ForEach([("auto", "Auto"), ("light", "Light"), ("dark", "Dark")], id: \.0) { m in
                            tile(draft.appearance == m.0, { _ in }, { draft.appearance = m.0; sync() }) {
                                Text(m.1).font(.system(size: 12, weight: draft.appearance == m.0 ? .semibold : .regular)).frame(maxWidth: .infinity)
                            }
                        }
                    }
                    Text("Auto follows your Mac.").font(.system(size: 11)).foregroundColor(.secondary)
                    ForEach(Theme.families, id: \.self) { fam in
                        let th = Theme.named(fam, dark: popP.isDark)
                        tile(draft.family == fam, { hoverFamily = $0 ? fam : nil; sync() }, { draft.family = fam; sync() }) {
                            HStack(spacing: 7) {
                                Circle().fill(th.build).frame(width: 10, height: 10)
                                Circle().fill(th.test).frame(width: 10, height: 10).padding(.leading, -3)
                                Text(th.name).font(.system(size: 12, weight: draft.family == fam ? .semibold : .regular)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 6) {
                    section("Fonts")
                    HStack(spacing: 6) {
                        ForEach([("Small", 0.9), ("Normal", 1.0), ("Large", 1.12)], id: \.0) { z in
                            tile(abs(draft.scale - z.1) < 0.01, { _ in }, { draft.scale = z.1; sync() }) {
                                Text(z.0).font(.system(size: 12)).frame(maxWidth: .infinity)
                            }
                        }
                    }
                    Text("The menu bar uses the font, not the size.").font(.system(size: 11)).foregroundColor(.secondary)
                    ForEach(Theme.fonts, id: \.id) { f in
                        tile(draft.font == f.id, { hoverFont = $0 ? f.id : nil; sync() }, { draft.font = f.id; sync() }) {
                            Text(f.name).font(fontSample(f.id)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    func fontSample(_ id: String) -> Font {
        switch id {
        case "system": return .system(size: 13)
        case "rounded": return .system(size: 13, design: .rounded)
        case "serif": return .system(size: 13, design: .serif)
        case "mono": return .system(size: 13, design: .monospaced)
        case "avenir": return .custom("Avenir Next", size: 13)
        case "helvetica": return .custom("Helvetica Neue", size: 13)
        case "georgia": return .custom("Georgia", size: 13)
        default: return .system(size: 13)
        }
    }

    var generalTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                section("Alerts", "Failures always alert.")
                Toggle("Mac alert when a release, deploy or notarize finishes", isOn: $alertRelease)
                Toggle("Mac alert when a Claude chat needs you", isOn: $alertClaude)
            }
            VStack(alignment: .leading, spacing: 8) {
                section("Claude sessions", "Lists running sessions under Needs you, Working and Done. Without the hooks it can only say that a session is open.")
                Toggle("Show Claude sessions in the pop-up", isOn: Binding(
                    get: { sessionsMode != "off" },
                    set: { sessionsMode = $0 ? "all" : "off" }))
            }
            VStack(alignment: .leading, spacing: 8) {
                section("Builds", "Shows any xcodebuild or swift build/test that is running, even if a script did not report it. It can show that something runs, not a percent or whether it passed. Wrap a command with progress run for that.")
                Toggle("Watch for builds and tests automatically", isOn: $watchProcs)
            }
            if store.warmthFound {
                VStack(alignment: .leading, spacing: 8) {
                    section("Warmth", "Optional. Progress only reads it.")
                    Toggle("Connect Warmth (read only)", isOn: Binding(
                        get: { store.warmthChoice == "connected" },
                        set: { store.warmthChoice = $0 ? "connected" : "declined" }))
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                section("Claude Code", connected
                        ? "Connected. Progress hears when a session is working, needs you or is done."
                        : "Not connected. Without this Progress can only say that a session is open. It asks before it changes anything.")
                HStack {
                    button(connected ? "Disconnect" : "Connect Claude Code", primary: !connected) { ClaudeConnect.ask(connect: !connected) }
                    button(copied ? "Copied" : "Copy hook settings", primary: false) { copyHooks() }
                    Spacer()
                }
                .onReceive(NotificationCenter.default.publisher(for: .claudeConnection)) { _ in connected = ClaudeHooks.isConnected }
                .onAppear { connected = ClaudeHooks.isConnected }
            }
            VStack(alignment: .leading, spacing: 8) {
                section("Progress")
                // Only the installed app can open at login, not a test copy.
                if Bundle.main.bundleIdentifier != nil {
                    Toggle("Open Progress when I log in", isOn: Binding(
                        get: { atLogin },
                        set: { on in
                            if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                            atLogin = SMAppService.mainApp.status == .enabled
                        }))
                }
                button("Quit Progress", primary: false) { NSApplication.shared.terminate(nil) }
            }
        }.toggleStyle(.switch).font(.system(size: 13))
    }

    func copyHooks() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ClaudeHooks.snippet, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }

    var body: some View {
        VStack(spacing: 0) {
            header.zIndex(1)
            let tabs = Group {
                if tab == 0 { barTab } else if tab == 1 { lookTab } else { generalTab }
            }.padding(.horizontal, 16).padding(.bottom, 16).frame(maxWidth: .infinity, alignment: .leading)
            if store.isStatic { tabs.frame(maxHeight: .infinity, alignment: .top) }   // ImageRenderer cannot draw a ScrollView
            else { ScrollView { tabs } }
        }
        .frame(width: 620, height: 720)
        .onAppear { sync() }
        .onReceive(store.$jobs) { _ in if live { sync() } }
    }
}

@MainActor
enum SettingsWindow {
    static var win: NSWindow?
    static func show(_ store: Store) {
        if win == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(store: store)))
            w.title = "Progress Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            win = w
        }
        NotificationCenter.default.post(name: .progressClosePanel, object: nil)
        NSApp.activate(ignoringOtherApps: true)
        win?.makeKeyAndOrderFront(nil)
    }
}
