import AppKit
import ProgressCore

/// Which finished sessions you have not looked at yet, like the blue dot in the Claude app.
/// Read only: the Claude desktop app saves when you last opened each session. It does not save "read" itself,
/// so this is worked out: finished after you last opened it, and not the session you had open at the time.
enum UnreadSessions {
    private static let lock = NSLock()
    private static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
    /// file path -> what was in it, so only changed files are read again.
    private static var cache: [String: (changed: Date, id: String, looked: Double, local: String)] = [:]
    /// job id -> the finish you were there to see.
    private static var seen: [String: Double] = (UserDefaults.standard.dictionary(forKey: "seenSessions") as? [String: Double]) ?? [:]

    static func load(_ jobs: [Job], remember: Bool = true) -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        refresh()
        var looked: [String: Double] = [:]
        for c in cache.values { looked["claude-" + Paths.slug(String(c.id.prefix(12)))] = c.looked }
        // The one opened last is the one on screen, so what it has finished counts as read.
        let front = looked.max { $0.value < $1.value }?.key
        var out = Set<String>()
        var changed = false
        for j in jobs where j.kind == .claude && j.state == .done {
            guard let at = looked[j.id], let ended = j.ended else { continue }   // not a Claude app session: no dot
            if j.id == front, seen[j.id] != ended { seen[j.id] = ended; changed = true }
            if ended > at && (seen[j.id] ?? 0) < ended { out.insert(j.id) }
        }
        if changed && remember {
            seen = seen.filter { Date().timeIntervalSince1970 - $0.value < 7 * 86400 }
            UserDefaults.standard.set(seen, forKey: "seenSessions")
        }
        return out
    }

    /// The Claude app's own link to a session. nil for a session that is not in the app, such as one in Terminal.
    /// Not a documented link, so an app update could change it.
    static func link(_ jobID: String) -> URL? {
        lock.lock(); defer { lock.unlock() }
        refresh()
        let found = cache.values.filter { "claude-" + Paths.slug(String($0.id.prefix(12))) == jobID }
        guard let local = found.max(by: { $0.looked < $1.looked })?.local else { return nil }
        return URL(string: "claude://code/continue?session=\(local)")
    }

    static func open(_ jobID: String) {
        if let url = link(jobID) { NSWorkspace.shared.open(url) }
    }

    private static func refresh() {
        let fm = FileManager.default
        func inside(_ u: URL) -> [URL] { (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] }
        for account in inside(root) {
            for folder in inside(account) {
                for f in inside(folder) where f.pathExtension == "json" && f.lastPathComponent.hasPrefix("local_") {
                    guard let changed = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                          cache[f.path]?.changed != changed,
                          let data = try? Data(contentsOf: f),
                          let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let id = o["cliSessionId"] as? String else { continue }
                    cache[f.path] = (changed, id, ((o["lastFocusedAt"] as? Double) ?? 0) / 1000, f.deletingPathExtension().lastPathComponent)
                }
            }
        }
    }
}
