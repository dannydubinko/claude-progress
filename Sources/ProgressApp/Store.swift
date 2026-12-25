import AppKit
import Foundation
import SwiftUI
import ProgressCore

enum SimReader {
    /// Read only: which iPhone/iPad simulators are switched on right now.
    static func booted() -> [(String, String)]? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = ["simctl", "list", "devices", "booted", "--json"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard p.terminationStatus == 0,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let runtimes = o["devices"] as? [String: [[String: Any]]] else { return nil }
        var out: [(String, String)] = []
        for (_, list) in runtimes { for dev in list where (dev["state"] as? String) == "Booted" {
            if let u = dev["udid"] as? String, let n = dev["name"] as? String { out.append((u, "\(n) simulator")) }
        } }
        return out
    }
}

struct WarmthInfo: Equatable {
    var line: String
    var pausedNow: Bool
}

enum WarmthReader {
    static let bin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Code/mac-heat-check/warmth").path

    static func run(_ a: [String]) -> String? {
        guard FileManager.default.isExecutableFile(atPath: bin) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = a
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: d, encoding: .utf8)
    }

    /// Read only. Warmth is never changed from here.
    static func read() -> WarmthInfo? {
        guard let s = run(["status", "--json"]),
              let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { return nil }
        let mode = (o["mode"] as? String) ?? "?"
        let chip = (o["chip_temp_c"] as? Int).map { "\($0)°" } ?? "?"
        let jobs = (run(["jobs"]) ?? "").lowercased()
        let paused = jobs.contains("paused") && !jobs.contains("no job")
        return WarmthInfo(line: "Warmth: \(mode) mode · chip \(chip)", pausedNow: paused)
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var jobs: [Job] = []
    @Published var warmth: WarmthInfo?
    @Published var acknowledged: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "ack") ?? [])
    @Published var show: String = UserDefaults.standard.string(forKey: "show") ?? "All" {
        didSet { if !isStatic { UserDefaults.standard.set(show, forKey: "show") } }
    }
    var isStatic = false
    /// The look (family) and whether to follow the Mac's light/dark setting.
    @Published var themeFamily: String = {
        let v = UserDefaults.standard.string(forKey: "theme") ?? "glass"
        return v == "light" ? "mac" : v   // old id from the first themed build
    }() {
        didSet { if !isStatic { UserDefaults.standard.set(themeFamily, forKey: "theme") } }
    }
    @Published var appearance: String = UserDefaults.standard.string(forKey: "appearance") ?? "auto" {
        didSet { if !isStatic { UserDefaults.standard.set(appearance, forKey: "appearance") } }
    }
    /// Which of the 12 menu bar designs is showing.
    @Published var barStyle: String = UserDefaults.standard.string(forKey: "barStyle") ?? "ring" {
        didSet { if !isStatic { UserDefaults.standard.set(barStyle, forKey: "barStyle") } }
    }
    /// Ticks every 3 s so the "rotating label" style can move on.
    @Published var rot = 0
    private var rotTimer: Timer?
    private var detected: [Job] = []
    private var busyClaude: Set<Int32> = []
    private var parents: [Int32: Int32] = [:]
    var owners: [String: String] = [:]
    @Published var openSessions: [OpenSession] = []
    @Published var sessionTitles: [String: String] = [:]
    @Published var unread: Set<String> = []
    /// What was just clicked, lit for a moment so you see the click landed.
    @Published var lit: String? = nil
    private var simSeen: [String: Double] = [:]
    private var simNames: [String: String] = [:]
    @Published var systemDark: Bool = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    var isDark: Bool { appearance == "dark" || (appearance == "auto" && systemDark) }
    /// Font: "theme" = whatever the theme uses. Size is a multiplier.
    @Published var fontChoice: String = UserDefaults.standard.string(forKey: "font") ?? "theme" {
        didSet { if !isStatic { UserDefaults.standard.set(fontChoice, forKey: "font") } }
    }
    @Published var fontScale: Double = {
        let v = UserDefaults.standard.double(forKey: "fontScale"); return v == 0 ? 1.0 : v
    }() {
        didSet { if !isStatic { UserDefaults.standard.set(fontScale, forKey: "fontScale") } }
    }
    var theme: Theme {
        var t = Theme.named(themeFamily, dark: isDark)
        t.scale = CGFloat(fontScale)
        // Round corners everywhere, like Warmth.
        t.popRadius = PanelSkin.radius
        t.cardRadius = max(t.cardRadius, 15)
        t.barRadius = max(t.barRadius, 4)
        switch fontChoice {
        case "system": t.fontDesign = .default
        case "rounded": t.fontDesign = .rounded
        case "serif": t.fontDesign = .serif
        case "mono": t.fontDesign = .monospaced
        case "avenir": t.fontName = "Avenir Next"
        case "helvetica": t.fontName = "Helvetica Neue"
        case "georgia": t.fontName = "Georgia"
        default: break
        }
        return t
    }
    /// "" = not asked yet, "connected", "declined". Warmth is optional and is only ever read.
    @Published var warmthChoice: String = UserDefaults.standard.string(forKey: "warmthChoice") ?? "" {
        didSet {
            if !isStatic { UserDefaults.standard.set(warmthChoice, forKey: "warmthChoice") }
            if warmthChoice == "connected" { tick = 0; reload() } else { warmth = nil }
        }
    }
    var forceFound: Bool?
    var warmthFound: Bool { forceFound ?? FileManager.default.isExecutableFile(atPath: WarmthReader.bin) }

    private var prev: [String: JobState] = [:]
    private var firstLoad = true
    private var timer: Timer?
    private var tick = 0

    init() {
        UserDefaults.standard.register(defaults: ["alertRelease": true, "alertClaude": true, "watchProcs": true, "sessions": "all", "ringOnly": false, "showWarmth": true])
    }

    func start() {
        ClaudeConnect.refreshHelper()
        reload()
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        rotTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in if self?.barStyle == "rotating" { self?.rot += 1 } }
        }
    }

    var projects: [String] { Array(Set(jobs.map { $0.project })).sorted() }

    func reload() {
        tick += 1
        if !isStatic {
            let d = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
            if d != systemDark { systemDark = d }
        }
        let wantWarmth = tick % 4 == 1 && warmthChoice == "connected"
        let wantSims = tick % 4 == 2
        let watch = UserDefaults.standard.bool(forKey: "watchProcs")
        let wantProcs = tick % 2 == 0 && !isStatic
        let wantSessions = wantProcs && UserDefaults.standard.string(forKey: "sessions") != "off"
        let isStatic = self.isStatic
        DispatchQueue.global(qos: .utility).async {
            var list = JobStore.readAll()
            let w: WarmthInfo? = wantWarmth ? WarmthReader.read() : nil
            let sims: [(String, String)]? = (wantSims && !isStatic) ? SimReader.booted() : nil
            let rows = wantProcs ? ProcessWatcher.rows() : []
            let procs: [Job]? = wantProcs ? (watch ? ProcessWatcher.scan(rows) : []) : nil
            let busy: Set<Int32>? = wantProcs ? ProcessWatcher.busy(rows) : nil
            let parents = Dictionary(rows.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
            let open: [OpenSession]? = wantSessions ? SessionScan.scan() : nil
            let titles = wantSessions ? SessionTitles.load(list) : nil
            let unread = wantSessions ? UnreadSessions.load(list) : nil
            let nowT = Date().timeIntervalSince1970
            for i in list.indices where list[i].isActive && !isStatic {
                let deadProcess = list[i].pid > 0 && !processAlive(list[i].pid)
                if deadProcess || nowT - list[i].updated > list[i].maxSilence {
                    // A quiet Claude chat or an old meter is not an error: it just ends. Real jobs that vanish are "lost".
                    list[i].state = (list[i].kind == .claude || list[i].kind.isBackground) ? .done : .lost
                    list[i].ended = list[i].updated
                }
            }
            DispatchQueue.main.async {
                if let open = open { self.updateSessions(open) }
                if let titles = titles, titles != self.sessionTitles { self.sessionTitles = titles }
                if let busy = busy { self.busyClaude = busy }
                if !parents.isEmpty { self.parents = parents }
                if let unread = unread, unread != self.unread { self.unread = unread }
                self.apply(list, warmth: w, refreshedWarmth: wantWarmth, sims: sims, procs: procs)
            }
        }
    }

    private func apply(_ list: [Job], warmth w: WarmthInfo?, refreshedWarmth: Bool, sims: [(String, String)]?, procs: [Job]?) {
        if refreshedWarmth { warmth = w }
        var list = list
        if let procs = procs { detected = procs }
        // The reply ended but a command it started is still going: the session is still working.
        for i in list.indices where list[i].kind == .claude && list[i].state == .done && busyClaude.contains(list[i].pid) {
            list[i].state = .running
            list[i].ended = nil
        }
        // Builds seen in the process list. A job a script already reports (same project and kind) wins.
        for d in detected where !list.contains(where: { $0.isActive && $0.project == d.project && $0.kind == d.kind }) {
            var j = d; j.updated = Date().timeIntervalSince1970
            list.append(j)
        }
        if let sims = sims {
            let t = Date().timeIntervalSince1970
            let ids = Set(sims.map { $0.0 })
            simSeen = simSeen.filter { ids.contains($0.key) }
            for (udid, name) in sims where simSeen[udid] == nil { simSeen[udid] = t }
            simNames = Dictionary(uniqueKeysWithValues: sims)
        }
        for (udid, since) in simSeen {
            list.append(Job(id: "sim-\(udid)", project: "Simulators", kind: .devserver, title: "\(simNames[udid] ?? "Simulator")",
                            state: .running, started: since, updated: Date().timeIntervalSince1970, pid: 0, detail: "simulator on"))
        }
        if let w = warmth, w.pausedNow {
            for i in list.indices where list[i].state == .running { list[i].state = .paused }
        }
        list.sort { $0.started < $1.started }
        // Remembered, so a job that has finished (its process is gone) still says who started it.
        let ids = Set(list.map { $0.id })
        owners = owners.filter { ids.contains($0.key) }.merging(Owners.find(list, parents: parents)) { _, new in new }
        for j in list {
            let old = prev[j.id]
            if !firstLoad, old != j.state {
                if j.state == .failed || j.state == .lost {
                    notify("\(j.title) failed", j.detail ?? "\(j.project) · exit \(j.exitCode.map(String.init) ?? "?")")
                } else if j.needsYou, UserDefaults.standard.bool(forKey: "alertClaude") {
                    notify("Claude needs you", "\(j.project) · \(j.detail ?? j.title)")
                } else if j.state == .done, j.kind == .release || j.kind == .deploy || j.kind == .notarize, UserDefaults.standard.bool(forKey: "alertRelease") {
                    notify("\(j.title) finished", "\(j.project) · took \(fmtDuration((j.ended ?? j.updated) - j.started))")
                }
            }
            prev[j.id] = j.state
        }
        firstLoad = false
        if list != jobs { jobs = list }
    }

    /// The session that started this job, as the Claude app names it.
    /// Lights the row first and opens a beat later, so the light is seen before the Claude app comes forward.
    /// A session with no link (Terminal, or not reporting) does not light: nothing would happen.
    func open(session id: String, lighting row: String? = nil) {
        guard let url = UnreadSessions.link(id) else { return }
        let row = row ?? id
        lit = row
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { NSWorkspace.shared.open(url) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in if self?.lit == row { self?.lit = nil } }
    }
    func openStarter(_ job: Job) { if let id = owners[job.id] { open(session: id, lighting: job.id) } }

    func startedBy(_ job: Job) -> String? {
        guard let id = owners[job.id], let s = jobs.first(where: { $0.id == id }) else { return nil }
        return sessionTitles[id] ?? SessionScan.name(project: s.project, folder: s.title)
    }

    func notify(_ title: String, _ body: String) {
        if isStatic { return }
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
            p.arguments = ["-e", "display notification \(q(body)) with title \(q(title))"]
            try? p.run()
        }
    }

    func acknowledge(_ j: Job) {
        acknowledged.insert(j.id)
        UserDefaults.standard.set(Array(acknowledged), forKey: "ack")
        if let log = j.log, let text = try? String(contentsOfFile: log, encoding: .utf8) {
            let line = text.split(separator: "\n").first { $0.contains("error:") || $0.contains("✘") }
            if let l = line {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(String(l), forType: .string)
            }
        }
    }

    // MARK: what the views show
    var scoped: [Job] { show == "All" ? jobs : jobs.filter { $0.project == show } }
    /// Everything running, in menu bar order (builds first, Claude chats last).
    var active: [Job] { scoped.filter { $0.isActive && !$0.kind.isBackground }.sorted { ($0.kind.order, $0.started) < ($1.kind.order, $1.started) } }
    /// Always-on things: simulators, dev servers, scheduled tasks, the usage meter.
    var always: [Job] {
        var latest: [String: Job] = [:]
        for j in scoped where j.kind.isBackground && j.isActive { latest[j.project + j.title + j.kind.rawValue] = j }
        return latest.values.sorted { $0.title < $1.title }
    }
    /// One job per kind, the one that started first. This is what a "lane" in the menu bar means.
    var lanes: [Job] {
        var seen = Set<JobKind>(); var out: [Job] = []
        for j in active where !seen.contains(j.kind) { seen.insert(j.kind); out.append(j) }
        return out
    }
    var claudeWorking: Int { active.filter { $0.kind == .claude && $0.state == .running }.count }
    var claudeWaiting: Int { active.filter { $0.needsYou }.count }
    var problems: [Job] { scoped.filter { ($0.state == .failed || $0.state == .lost) && !acknowledged.contains($0.id) } }
    var recentDone: [Job] {
        let t = Date().timeIntervalSince1970
        return scoped.filter { $0.state == .done && t - ($0.ended ?? $0.updated) < 10 }
    }
    var lastFinished: [Job] {
        var latest: [String: Job] = [:]
        for j in scoped where j.state == .done {
            if let o = latest[j.title], (o.ended ?? 0) >= (j.ended ?? 0) { continue }
            latest[j.title] = j
        }
        return latest.values.sorted { ($0.ended ?? 0) > ($1.ended ?? 0) }.prefix(3).map { $0 }
    }
}
