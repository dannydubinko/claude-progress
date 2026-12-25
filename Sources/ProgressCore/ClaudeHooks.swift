import Foundation

/// The five Claude Code hooks Progress needs, and how to add them to (or take them out of) Claude's settings file.
/// Only entries that run `progress claude …` are ever touched. Everything else in the file is kept.
public enum ClaudeHooks {
    static let events: [(name: String, arg: String, matcher: String?)] = [
        ("UserPromptSubmit", "working", nil), ("PostToolUse", "working", nil),
        ("Notification", "waiting", "permission_prompt|elicitation_dialog"),
        ("Stop", "done", nil), ("SessionEnd", "end", nil),
    ]

    /// PROGRESS_CLAUDE_SETTINGS points somewhere else, for testing.
    public static var settingsFile: URL {
        if let e = ProcessInfo.processInfo.environment["PROGRESS_CLAUDE_SETTINGS"], !e.isEmpty { return URL(fileURLWithPath: e) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }
    /// The hooks run a copy of the helper here, so they keep working if the app is moved.
    public static var helper: URL { Paths.root.appendingPathComponent("bin/progress") }

    static func command(_ arg: String) -> String {
        let p = "\"\(helper.path)\""
        return "[ -x \(p) ] && \(p) claude \(arg) >/dev/null 2>&1 || true"
    }
    static func isOurs(_ hook: Any) -> Bool {
        let c = (hook as? [String: Any])?["command"] as? String ?? ""
        return c.range(of: "progress\"? claude (working|waiting|done|end)", options: .regularExpression) != nil
    }
    static func group(_ arg: String, _ matcher: String?) -> [String: Any] {
        var g: [String: Any] = ["hooks": [["type": "command", "command": command(arg), "timeout": 5] as [String: Any]]]
        if let m = matcher { g["matcher"] = m }
        return g
    }

    /// The settings without any Progress hooks.
    public static func removed(from settings: [String: Any]) -> [String: Any] {
        var s = settings
        guard var hooks = s["hooks"] as? [String: Any] else { return s }
        for (event, value) in hooks {
            guard let groups = value as? [[String: Any]] else { continue }
            let kept: [[String: Any]] = groups.compactMap { g in
                guard let list = g["hooks"] as? [Any], list.contains(where: isOurs) else { return g }
                let rest = list.filter { !isOurs($0) }
                if rest.isEmpty { return nil }
                var g = g; g["hooks"] = rest; return g
            }
            hooks[event] = kept.isEmpty ? nil : kept
        }
        s["hooks"] = hooks.isEmpty ? nil : hooks
        return s
    }

    /// The settings with the Progress hooks added once.
    public static func added(to settings: [String: Any]) throws -> [String: Any] {
        var s = removed(from: settings)
        if s["hooks"] != nil, !(s["hooks"] is [String: Any]) { throw Problem.unexpected }
        var hooks = s["hooks"] as? [String: Any] ?? [:]
        for e in events {
            if hooks[e.name] != nil, !(hooks[e.name] is [[String: Any]]) { throw Problem.unexpected }
            hooks[e.name] = (hooks[e.name] as? [[String: Any]] ?? []) + [group(e.arg, e.matcher)]
        }
        s["hooks"] = hooks
        return s
    }

    public enum Problem: LocalizedError {
        case unreadable, unexpected
        public var errorDescription: String? {
            switch self {
            case .unreadable: return "Claude's settings file is not readable JSON, so it was left alone."
            case .unexpected: return "Claude's settings file is laid out in a way Progress does not know, so it was left alone."
            }
        }
    }

    static func read() throws -> [String: Any] {
        let f = settingsFile.resolvingSymlinksInPath()
        if !FileManager.default.fileExists(atPath: f.path) { return [:] }
        guard let d = try? Data(contentsOf: f) else { throw Problem.unreadable }
        if d.isEmpty { return [:] }
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw Problem.unreadable }
        return o
    }

    public static var isConnected: Bool {
        guard let hooks = (try? read())?["hooks"] as? [String: Any] else { return false }
        return ["UserPromptSubmit", "Stop"].allSatisfy { e in
            (hooks[e] as? [[String: Any]] ?? []).contains { ($0["hooks"] as? [Any] ?? []).contains(where: isOurs) }
        }
    }

    /// Writes the file, keeping a dated copy of the old one next to it. Returns that copy's name.
    @discardableResult static func write(_ settings: [String: Any]) throws -> String? {
        let fm = FileManager.default
        let f = settingsFile.resolvingSymlinksInPath()
        try fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        var backup: URL?
        if fm.fileExists(atPath: f.path) {
            let df = DateFormatter(); df.dateFormat = "yyyyMMdd-HHmmss"; df.locale = Locale(identifier: "en_US_POSIX")
            let b = f.deletingLastPathComponent().appendingPathComponent("\(f.lastPathComponent).progress-backup-\(df.string(from: Date()))")
            if !fm.fileExists(atPath: b.path) { try fm.copyItem(at: f, to: b) }
            backup = b
        }
        let mode = (try? fm.attributesOfItem(atPath: f.path))?[.posixPermissions]
        try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: f, options: .atomic)
        if let m = mode { try? fm.setAttributes([.posixPermissions: m], ofItemAtPath: f.path) }
        return backup?.lastPathComponent
    }

    /// Copies the helper the hooks run, when it is missing or differs.
    public static func installHelper(from source: URL) throws {
        let fm = FileManager.default
        if fm.contentsEqual(atPath: source.path, andPath: helper.path) { return }
        try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = helper.appendingPathExtension("new")
        try? fm.removeItem(at: tmp)
        try fm.copyItem(at: source, to: tmp)
        if fm.fileExists(atPath: helper.path) { _ = try fm.replaceItemAt(helper, withItemAt: tmp) }
        else { try fm.moveItem(at: tmp, to: helper) }
    }

    @discardableResult public static func connect(helperSource: URL) throws -> String? {
        let new = try added(to: read())   // fails before anything is written
        try installHelper(from: helperSource)
        return try write(new)
    }
    @discardableResult public static func disconnect() throws -> String? {
        try write(removed(from: read()))
    }

    /// For people who would rather paste it in themselves.
    public static var snippet: String {
        let s = (try? added(to: [:])) ?? [:]
        let d = (try? JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: d, as: UTF8.self)
    }
}
