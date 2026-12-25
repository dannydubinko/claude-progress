import Foundation
import ProgressCore

/// Read only. Looks at the Mac's process list and turns a running xcodebuild / swift build / swift test into a job,
/// even when nobody told Progress about it. It cannot know a percent or how it ended: only that it is running.
/// A stopped process (state T) is shown as paused, which is what Warmth does to a slowed build.
enum ProcessWatcher {
    struct Row { var pid: Int32; var ppid: Int32; var stat: String; var elapsed: Double; var args: [String] }

    static func run(_ exe: String, _ a: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = a
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }

    /// ps prints elapsed time as [[dd-]hh:]mm:ss
    static func seconds(_ s: String) -> Double {
        var days = 0.0, rest = s
        if let i = s.firstIndex(of: "-") { days = Double(s[..<i]) ?? 0; rest = String(s[s.index(after: i)...]) }
        let parts = rest.split(separator: ":").compactMap { Double($0) }
        var t = 0.0
        for p in parts { t = t * 60 + p }
        return days * 86400 + t
    }

    static func rows() -> [Row] {
        var out: [Row] = []
        for line in run("/bin/ps", ["-axo", "pid=,ppid=,stat=,etime=,command="]).split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard f.count == 5, let pid = Int32(f[0]), let ppid = Int32(f[1]) else { continue }
            out.append(Row(pid: pid, ppid: ppid, stat: String(f[2]), elapsed: seconds(String(f[3])),
                           args: f[4].split(separator: " ").map(String.init)))
        }
        return out
    }

    static func cwd(_ pid: Int32) -> String? {
        for l in run("/usr/sbin/lsof", ["-a", "-p", "\(pid)", "-d", "cwd", "-Fn"]).split(separator: "\n") where l.hasPrefix("n") {
            return String(l.dropFirst())
        }
        return nil
    }

    static func classify(_ r: Row) -> (JobKind, String)? {
        guard let exe = r.args.first.map({ URL(fileURLWithPath: $0).lastPathComponent }) else { return nil }
        func value(_ flag: String) -> String? { r.args.firstIndex(of: flag).flatMap { $0 + 1 < r.args.count ? r.args[$0 + 1] : nil } }
        switch exe {
        case "xcodebuild":
            let scheme = value("-scheme") ?? value("-target") ?? "xcodebuild"
            if r.args.contains("test") || r.args.contains("test-without-building") { return (.test, "Tests · \(scheme)") }
            if r.args.contains("archive") || r.args.contains("-exportArchive") { return (.release, "Release · \(scheme)") }
            return (.build, "Build · \(scheme)")
        case "swift-build": return (.build, "swift build")
        case "swift-test": return (.test, "swift test")
        default: return nil
        }
    }

    /// Claude processes that still have a command of their own running, also after their reply has ended.
    static func busy(_ all: [Row]) -> Set<Int32> {
        Set(all.filter { $0.args.contains { $0.contains("shell-snapshots") } }.map { $0.ppid })
    }

    static func scan(_ all: [Row] = rows()) -> [Job] {
        let hits = all.compactMap { r in classify(r).map { (r, $0.0, $0.1) } }
        let hitPIDs = Set(hits.map { $0.0.pid })
        let now = Date().timeIntervalSince1970
        var jobs: [Job] = []
        for (r, kind, title) in hits where !hitPIDs.contains(r.ppid) {   // a child of another hit is the same build
            let project = cwd(r.pid).map { detectProject(cwd: $0) } ?? "Mac"
            jobs.append(Job(id: "proc-\(r.pid)", project: project, kind: kind, title: title,
                            state: r.stat.contains("T") ? .paused : .running,
                            stepName: "seen running, no percent", started: now - r.elapsed, updated: now, pid: r.pid))
        }
        return jobs
    }
}
