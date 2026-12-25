import Foundation
import ProgressCore

/// The name each Claude session has in the Claude app, so two sessions in one project can be told apart.
/// Read only: Claude Code writes the name into the session's own transcript file, and only the end of it is read.
enum SessionTitles {
    private static let lock = NSLock()
    private static var paths: [String: String] = [:]
    private static var cache: [String: (changed: Date, title: String?)] = [:]
    private static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")

    /// job id -> session name, for the Claude jobs that have one.
    static func load(_ jobs: [Job]) -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        var out: [String: String] = [:]
        for j in jobs where j.kind == .claude && j.id.hasPrefix("claude-") {
            if let t = title(String(j.id.dropFirst("claude-".count))) { out[j.id] = t }
        }
        return out
    }

    /// `start` is the first 12 characters of the session id.
    private static func title(_ start: String) -> String? {
        let fm = FileManager.default
        if paths[start] == nil {
            for dir in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                if let f = (try? fm.contentsOfDirectory(atPath: dir.path))?.first(where: { $0.hasPrefix(start) && $0.hasSuffix(".jsonl") }) {
                    paths[start] = dir.appendingPathComponent(f).path
                    break
                }
            }
        }
        guard let path = paths[start],
              let changed = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { return nil }
        if let c = cache[start], c.changed == changed { return c.title }
        let found = read(path) ?? cache[start]?.title
        cache[start] = (changed, found)
        return found
    }

    /// The newest name in the last 512 KB. A name you typed wins over one Claude made up.
    private static func read(_ path: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 512_000 ? size - 512_000 : 0)
        let text = String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
        var custom: String?, ai: String?
        for line in text.split(separator: "\n") where line.contains("-title\"") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if o["type"] as? String == "custom-title" { custom = o["customTitle"] as? String ?? custom }
            if o["type"] as? String == "ai-title" { ai = o["aiTitle"] as? String ?? ai }
        }
        return custom ?? ai
    }
}
