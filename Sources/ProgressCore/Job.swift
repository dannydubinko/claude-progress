import Foundation
import Darwin

public enum JobState: String, Codable {
    case running, waiting, paused, done, failed, lost
}

public enum JobKind: String, Codable, CaseIterable {
    case build, test, release
    case claude, pr, deploy, install, lint, devserver, scheduled, notarize, usage

    public var label: String {
        switch self {
        case .build: return "Build"
        case .test: return "Test"
        case .release: return "Release"
        case .claude: return "Claude"
        case .pr: return "PR checks"
        case .deploy: return "Deploy"
        case .install: return "Install"
        case .lint: return "Lint"
        case .devserver: return "Server"
        case .scheduled: return "Task"
        case .notarize: return "Notarize"
        case .usage: return "Usage"
        }
    }
    /// One letter for tiny rings in the menu bar.
    public var letter: String {
        switch self {
        case .build: return "B"
        case .test: return "T"
        case .release: return "R"
        case .claude: return "C"
        case .pr: return "P"
        case .deploy: return "D"
        case .install: return "I"
        case .lint: return "L"
        case .devserver: return "V"
        case .scheduled: return "S"
        case .notarize: return "N"
        case .usage: return "U"
        }
    }
    /// Menu bar order: the work you are waiting for first, Claude chats last.
    public var order: Int { JobKind.allCases.firstIndex(of: self).map { [0, 1, 2, 9, 6, 3, 4, 5, 10, 11, 7, 12][$0] } ?? 99 }
    /// Kinds that are "on" rather than "making progress". They live in an Always on list.
    public var isBackground: Bool { self == .devserver || self == .scheduled || self == .usage }
    /// What one counted unit is called.
    public var unit: String {
        switch self {
        case .build: return "build steps"
        case .test: return "tests"
        case .pr: return "checks"
        case .usage: return "% used"
        default: return "steps"
        }
    }
}

/// One job = one tiny JSON file. Scripts write it, the app only reads it.
public struct Job: Codable, Identifiable, Equatable {
    public var id: String
    public var project: String
    public var kind: JobKind
    public var title: String
    public var state: JobState
    public var step: Int?
    public var steps: Int?
    public var stepName: String?
    public var count: Int?
    public var total: Int?
    public var failedCount: Int?
    public var started: Double
    public var updated: Double
    public var ended: Double?
    public var pid: Int32
    public var exitCode: Int32?
    public var detail: String?
    public var usual: Double?
    public var log: String?

    public init(id: String, project: String, kind: JobKind, title: String,
                state: JobState = .running, step: Int? = nil, steps: Int? = nil,
                stepName: String? = nil, count: Int? = nil, total: Int? = nil,
                failedCount: Int? = nil, started: Double = Date().timeIntervalSince1970,
                updated: Double = Date().timeIntervalSince1970, ended: Double? = nil,
                pid: Int32 = getpid(), exitCode: Int32? = nil, detail: String? = nil,
                usual: Double? = nil, log: String? = nil) {
        self.id = id; self.project = project; self.kind = kind; self.title = title
        self.state = state; self.step = step; self.steps = steps; self.stepName = stepName
        self.count = count; self.total = total; self.failedCount = failedCount
        self.started = started; self.updated = updated; self.ended = ended
        self.pid = pid; self.exitCode = exitCode; self.detail = detail
        self.usual = usual; self.log = log
    }

    public var isActive: Bool { state == .running || state == .waiting || state == .paused }

    /// Claude waiting for you is the one "waiting" that is not normal.
    public var needsYou: Bool { kind == .claude && state == .waiting }

    /// How long a job may stay silent before the app calls it lost. pid <= 0 means no process to check.
    public var maxSilence: Double {
        switch kind {
        case .claude: return state == .waiting ? 12 * 3600 : 20 * 60
        case .usage, .scheduled: return 36 * 3600
        default: return 6 * 3600
        }
    }

    /// A real fraction 0...0.99, or nil when we honestly do not know.
    public var fraction: Double? {
        guard isActive else { return nil }
        if let c = count, let t = total, t > 0 { return min(Double(c) / Double(t), 0.99) }
        if let s = step, let n = steps, n > 0 { return min(Double(max(s - 1, 0)) / Double(n), 0.99) }
        return nil
    }
}

public enum Paths {
    public static var root: URL {
        if let e = ProcessInfo.processInfo.environment["PROGRESS_HOME"], !e.isEmpty {
            return URL(fileURLWithPath: e)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".progress")
    }
    public static var jobsDir: URL { root.appendingPathComponent("jobs") }
    public static var historyDir: URL { root.appendingPathComponent("history") }
    public static var logsDir: URL { root.appendingPathComponent("logs") }

    public static func slug(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        var out = ""
        for u in s.unicodeScalars { out += allowed.contains(u) ? String(u) : "-" }
        return out.isEmpty ? "x" : out
    }
}

public enum JobStore {
    static let fm = FileManager.default

    public static func file(project: String, id: String) -> URL {
        Paths.jobsDir.appendingPathComponent(Paths.slug(project)).appendingPathComponent("\(id).json")
    }

    public static func write(_ job: Job) {
        let url = file(project: job.project, id: job.id)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        if let d = try? enc.encode(job) { try? d.write(to: url, options: .atomic) }
    }

    public static func readAll() -> [Job] {
        var out: [Job] = []
        guard let dirs = try? fm.contentsOfDirectory(at: Paths.jobsDir, includingPropertiesForKeys: nil) else { return [] }
        for d in dirs {
            guard let files = try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil) else { continue }
            for f in files where f.pathExtension == "json" {
                if let data = try? Data(contentsOf: f), let j = try? JSONDecoder().decode(Job.self, from: data) {
                    out.append(j)
                }
            }
        }
        return out
    }

    public static func find(id: String) -> Job? { readAll().first { $0.id == id } }

    /// Housekeeping used by the CLI only (the app never writes).
    public static func prune(olderThanDays days: Double = 7) {
        let cutoff = Date().timeIntervalSince1970 - days * 86400
        for j in readAll() where !j.isActive && (j.ended ?? j.updated) < cutoff {
            try? fm.removeItem(at: file(project: j.project, id: j.id))
        }
    }
}

/// What the last good run looked like: how long it took and how many steps/tests it had.
public struct History: Codable {
    public var duration: Double
    public var total: Int?
    public init(duration: Double, total: Int?) { self.duration = duration; self.total = total }

    static func url(project: String, kind: JobKind, title: String) -> URL {
        Paths.historyDir.appendingPathComponent("\(Paths.slug(project))__\(kind.rawValue)__\(Paths.slug(title)).json")
    }
    public static func load(project: String, kind: JobKind, title: String) -> History? {
        guard let d = try? Data(contentsOf: url(project: project, kind: kind, title: title)) else { return nil }
        return try? JSONDecoder().decode(History.self, from: d)
    }
    public func save(project: String, kind: JobKind, title: String) {
        let u = History.url(project: project, kind: kind, title: title)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: u, options: .atomic) }
    }
}

/// Same project for every worktree: the folder that owns the shared .git directory.
public func detectProject(cwd: String = FileManager.default.currentDirectoryPath) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = ["-C", cwd, "rev-parse", "--path-format=absolute", "--git-common-dir"]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return URL(fileURLWithPath: cwd).lastPathComponent }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let s = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard p.terminationStatus == 0, !s.isEmpty else { return URL(fileURLWithPath: cwd).lastPathComponent }
    let u = URL(fileURLWithPath: s)
    if u.lastPathComponent == ".git" { return u.deletingLastPathComponent().lastPathComponent }
    return u.lastPathComponent.replacingOccurrences(of: ".git", with: "")
}

/// Alive check. EPERM still means the process exists.
public func processAlive(_ pid: Int32) -> Bool {
    if pid <= 0 { return false }
    if kill(pid, 0) == 0 { return true }
    return errno == EPERM
}

public func fmtDuration(_ s: Double) -> String {
    let t = max(Int(s), 0)
    if t >= 3600 { return String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) }
    return String(format: "%d:%02d", t / 60, t % 60)
}
