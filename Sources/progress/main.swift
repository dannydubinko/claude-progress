import Foundation
import Darwin
import ProgressCore

// progress: tiny helper that scripts call. It must NEVER break the caller:
// every failure is swallowed and the exit code is 0 (except `run`, which returns the command's own code).

var args = Array(CommandLine.arguments.dropFirst())

func take(_ name: String) -> String? {
    if let i = args.firstIndex(of: name), i + 1 < args.count {
        let v = args[i + 1]
        args.removeSubrange(i...i + 1)
        return v
    }
    return nil
}

let env = ProcessInfo.processInfo.environment
func now() -> Double { Date().timeIntervalSince1970 }
func newID() -> String { "\(Int(now()))-\(getpid())-\(Int.random(in: 1000...9999))" }

func jobID() -> String? {
    if let j = take("--job") { return j }
    if let e = env["PROGRESS_JOB"], !e.isEmpty { return e }
    return nil
}

func mutate(_ id: String?, _ f: (inout Job) -> Void) {
    guard let id = id, var j = JobStore.find(id: id) else { return }
    f(&j)
    j.updated = now()
    JobStore.write(j)
}

func finish(_ id: String?, code: Int32, detail: String?) {
    guard let id = id, let j0 = JobStore.find(id: id) else { return }
    var j = j0
    j.ended = now(); j.updated = j.ended!
    j.exitCode = code
    j.state = code == 0 ? .done : .failed
    if let d = detail { j.detail = d }
    JobStore.write(j)
    if code == 0 {
        History(duration: j.ended! - j.started, total: j.count ?? j.total)
            .save(project: j.project, kind: j.kind, title: j.title)
    }
}

func kindFrom(_ s: String?) -> JobKind { JobKind(rawValue: s ?? "") ?? .build }

func countLines(kind: JobKind, text: Substring, into j: inout Job) {
    switch kind {
    case .build:
        let keys = ["CompileSwift ", "SwiftCompile ", "CompileC ", "Ld ", "CodeSign ", "SwiftEmitModule ", "Libtool ", "CompileAssetCatalog ", "ProcessInfoPlistFile "]
        if keys.contains(where: { text.hasPrefix($0) }) { j.count = (j.count ?? 0) + 1 }
    case .test:
        if text.hasPrefix("Test case '") && (text.contains(" passed") || text.contains(" failed")) {
            j.count = (j.count ?? 0) + 1
            if text.contains(" failed") { j.failedCount = (j.failedCount ?? 0) + 1 }
        } else if (text.hasPrefix("✔ Test ") || text.hasPrefix("✘ Test ")) && (text.contains(" passed") || text.contains(" failed")) {
            j.count = (j.count ?? 0) + 1
            if text.hasPrefix("✘") { j.failedCount = (j.failedCount ?? 0) + 1 }
        }
    default: break
    }
}

func runWrapped(_ cmdArgs: [String]) -> Int32 {
    guard !cmdArgs.isEmpty else { return 2 }
    JobStore.prune()
    let kind = kindFrom(take("--kind"))
    let title = take("--title") ?? (cmdArgs.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "job")
    let project = take("--project") ?? detectProject()
    let steps = take("--steps").flatMap { Int($0) }
    let id = newID()
    let logPath = Paths.logsDir.appendingPathComponent("\(id).log").path
    try? FileManager.default.createDirectory(at: Paths.logsDir, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: logPath, contents: nil)

    var job = Job(id: id, project: project, kind: kind, title: title, steps: steps, pid: getpid(), log: logPath)
    if let h = History.load(project: project, kind: kind, title: title) {
        job.usual = h.duration
        if kind != .release { job.total = h.total }
    }
    JobStore.write(job)

    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = cmdArgs
    var e = env; e["PROGRESS_JOB"] = id
    p.environment = e
    // No pipe: the command writes straight into a file, so we can never slow or block it.
    if let fh = FileHandle(forWritingAtPath: logPath) {
        p.standardOutput = fh; p.standardError = fh
    }
    do { try p.run() } catch {
        finish(id, code: 127, detail: "could not start: \(cmdArgs[0])")
        return 127
    }

    signal(SIGINT, SIG_IGN); signal(SIGTERM, SIG_IGN)
    var sigSources: [DispatchSourceSignal] = []
    for s in [SIGINT, SIGTERM] {
        let src = DispatchSource.makeSignalSource(signal: s, queue: .global())
        src.setEventHandler { kill(p.processIdentifier, s) }
        src.resume(); sigSources.append(src)
    }

    let lock = NSLock()
    var finished = false
    var offset: UInt64 = 0
    var carry = ""
    let timer = DispatchSource.makeTimerSource(queue: .global())
    timer.schedule(deadline: .now() + 2, repeating: 2)
    timer.setEventHandler {
        lock.lock(); defer { lock.unlock() }
        if finished { return }
        if let fh = FileHandle(forReadingAtPath: logPath) {
            try? fh.seek(toOffset: offset)
            let data = fh.readDataToEndOfFile()
            try? fh.close()
            offset += UInt64(data.count)
            let text = carry + String(decoding: data, as: UTF8.self)
            var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            carry = String(lines.removeLast())
            for l in lines { countLines(kind: kind, text: l, into: &job) }
        }
        job.updated = now()
        JobStore.write(job)
    }
    timer.resume()

    p.waitUntilExit()
    lock.lock()
    finished = true
    timer.cancel()
    lock.unlock()

    // final read of whatever was left
    if let fh = FileHandle(forReadingAtPath: logPath) {
        try? fh.seek(toOffset: offset)
        let data = fh.readDataToEndOfFile(); try? fh.close()
        for l in (carry + String(decoding: data, as: UTF8.self)).split(separator: "\n") {
            countLines(kind: kind, text: l, into: &job)
        }
    }
    let code = p.terminationReason == .uncaughtSignal ? 128 + p.terminationStatus : p.terminationStatus
    job.updated = now(); job.ended = job.updated; job.exitCode = code
    job.state = code == 0 ? .done : .failed
    if code != 0 {
        let text = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n")
        let firstErr = lines.first { $0.contains("error:") || $0.contains("✘") || $0.contains("failed") }
        job.detail = firstErr.map { String($0.prefix(160)) } ?? "exit code \(code)"
        FileHandle.standardError.write(Data((lines.suffix(15).joined(separator: "\n") + "\nprogress: log at \(logPath)\n").utf8))
    }
    JobStore.write(job)
    if code == 0 {
        History(duration: job.ended! - job.started, total: kind == .release ? nil : job.count)
            .save(project: project, kind: kind, title: title)
    }
    return code
}

// MARK: helpers for the extra kinds

func readStdinJSON() -> [String: Any] {
    if isatty(0) != 0 { return [:] }
    var fds = [pollfd(fd: 0, events: Int16(POLLIN), revents: 0)]
    guard poll(&fds, 1, 300) > 0 else { return [:] }
    let d = FileHandle.standardInput.readDataToEndOfFile()
    return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
}

/// Rewrites a long-lived job (same id every time) and keeps when it first started.
func upsert(id: String, project: String, kind: JobKind, title: String, _ f: (inout Job) -> Void) {
    var j = JobStore.find(id: id) ?? Job(id: id, project: project, kind: kind, title: title, pid: 0)
    f(&j)
    j.updated = now()
    JobStore.write(j)
}

/// The Claude session that ran this hook: the nearest parent process called claude. 0 if there is none.
func claudePID() -> Int32 {
    var parents: [Int32: (Int32, String)] = [:]
    for line in runCapture("ps", ["-axo", "pid=,ppid=,comm="]).1.split(separator: "\n") {
        let f = line.split(separator: " ", maxSplits: 2)
        if f.count == 3, let p = Int32(f[0]), let pp = Int32(f[1]) { parents[p] = (pp, String(f[2])) }
    }
    var p = getppid()
    for _ in 0..<12 {
        guard let (pp, comm) = parents[p] else { break }
        if comm == "claude" || comm.hasSuffix("/claude") { return p }
        p = pp
    }
    return 0
}

func runCapture(_ exe: String, _ a: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = [exe] + a
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return (127, "") }
    let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return (p.terminationStatus, String(decoding: d, as: UTF8.self))
}

/// One look at a pull request's checks. Returns true while some are still running.
@discardableResult
func prOnce(id: String, project: String, title: String, pr: String?) -> Bool {
    let (code, out) = runCapture("gh", ["pr", "checks"] + (pr.map { [$0] } ?? []) + ["--json", "name,bucket"])
    guard let arr = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [[String: Any]], !arr.isEmpty, code == 0 || code == 8 else { return false }
    let buckets = arr.map { ($0["bucket"] as? String) ?? "" }
    let failed = buckets.filter { $0 == "fail" || $0 == "cancel" }.count
    let pending = buckets.filter { $0 == "pending" }.count
    let passed = buckets.count - failed - pending
    let firstBad = arr.first { ["fail", "cancel"].contains(($0["bucket"] as? String) ?? "") }?["name"] as? String
    upsert(id: id, project: project, kind: .pr, title: title) { j in
        j.count = passed; j.total = buckets.count; j.failedCount = failed
        if failed > 0 && pending == 0 { j.state = .failed; j.ended = now(); j.detail = firstBad.map { "\($0) failed" } ?? "a check failed" }
        else if pending == 0 { j.state = .done; j.ended = now() }
        else { j.state = .running; j.ended = nil; j.detail = failed > 0 ? (firstBad.map { "\($0) failed, others still running" }) : nil }
        j.pid = getpid()
    }
    return pending > 0
}

let usage = """
progress start --kind build|test|release --title T [--project P] [--steps N]   prints a job id
progress step N "name"      progress count N [TOTAL]     progress state running|waiting
progress done               progress fail [CODE] [why]   progress finish CODE   (for an EXIT trap)
progress run --kind K --title T [--project P] -- command args...
   kinds: build test release deploy install lint notarize devserver claude pr scheduled usage
progress claude working|waiting|done|end      for Claude Code hooks (reads the hook's JSON from stdin)
progress hooks                                prints the hook settings to paste into Claude Code (changes nothing)
progress connect | disconnect                 adds or removes those hooks in Claude Code's settings (keeps a copy)
progress pr [--pr N] [--watch]                shows a pull request's checks (needs the gh tool)
progress usage PERCENT ["resets 3:00 PM"]     sets the Claude usage meter by hand
progress schedule "Nightly check" --next 02:00 --last ok|failed
The job id comes from $PROGRESS_JOB (or --job ID). Errors never reach your script.
"""

guard let cmd = args.first else { print(usage); exit(0) }
args.removeFirst()

if cmd == "run" {
    var cmdArgs: [String] = []
    if let i = args.firstIndex(of: "--") { cmdArgs = Array(args[(i + 1)...]); args = Array(args[..<i]) }
    exit(runWrapped(cmdArgs))
}

switch cmd {
case "start":
    JobStore.prune()
    let kind = kindFrom(take("--kind"))
    let title = take("--title") ?? "job"
    let project = take("--project") ?? detectProject()
    let steps = take("--steps").flatMap { Int($0) }
    var j = Job(id: newID(), project: project, kind: kind, title: title, steps: steps, pid: getppid())
    if let h = History.load(project: project, kind: kind, title: title) { j.usual = h.duration; if kind != .release { j.total = h.total } }
    JobStore.write(j)
    print(j.id)
case "step":
    let id = jobID()
    let n = args.first.flatMap { Int($0) }
    let name = args.count > 1 ? args[1] : nil
    mutate(id) { $0.step = n; $0.stepName = name; $0.state = .running }
case "count":
    let id = jobID()
    let c = args.first.flatMap { Int($0) }
    let t = args.count > 1 ? Int(args[1]) : nil
    mutate(id) { $0.count = c; if let t = t { $0.total = t } }
case "state":
    let id = jobID()
    if let s = args.first, let st = JobState(rawValue: s) { mutate(id) { $0.state = st } }
case "done":
    finish(jobID(), code: 0, detail: nil)
case "fail":
    let id = jobID()
    let code = args.first.flatMap { Int32($0) } ?? 1
    finish(id, code: code == 0 ? 1 : code, detail: args.count > 1 ? args[1] : nil)
case "finish":
    let id = jobID()
    finish(id, code: args.first.flatMap { Int32($0) } ?? 1, detail: args.count > 1 ? args[1] : nil)
case "claude":
    let ev = args.first ?? "working"
    let j = readStdinJSON()
    let sid = (j["session_id"] as? String) ?? env["CLAUDE_SESSION_ID"] ?? "\(getppid())"
    let cwd = (j["cwd"] as? String) ?? FileManager.default.currentDirectoryPath
    let project = take("--project") ?? detectProject(cwd: cwd)
    let id = "claude-" + Paths.slug(String(sid.prefix(12)))
    let title = URL(fileURLWithPath: cwd).lastPathComponent
    if ev == "end" {
        try? FileManager.default.removeItem(at: JobStore.file(project: project, id: id))
    } else {
        let owner = claudePID()
        upsert(id: id, project: project, kind: .claude, title: title) { jb in
            if owner > 0 { jb.pid = owner }   // lets the app see a command still running after the reply
            switch ev {
            case "waiting":
                jb.state = .waiting; jb.ended = nil
                jb.detail = (j["message"] as? String).map { String($0.prefix(120)) }
            case "done":
                jb.state = .done; jb.ended = now(); jb.detail = nil
            default:
                if jb.state == .done { jb.started = now() }   // a new turn starts
                jb.state = .running; jb.ended = nil; jb.detail = nil
            }
        }
    }
case "hooks":
    print(ClaudeHooks.snippet)
case "connect", "disconnect":
    do {
        let me = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0])
        let backup = cmd == "connect" ? try ClaudeHooks.connect(helperSource: me) : try ClaudeHooks.disconnect()
        print("\(cmd)ed. \(backup.map { "Old settings saved as \($0)" } ?? "There was no settings file before.")")
    } catch { print(error.localizedDescription); exit(1) }
case "pr":
    let pr = take("--pr")
    let watch = args.contains("--watch")
    let project = take("--project") ?? detectProject()
    let title = "PR checks" + (pr.map { " #\($0)" } ?? "")
    let id = "pr-" + Paths.slug(project + (pr ?? "current"))
    var more = prOnce(id: id, project: project, title: title, pr: pr)
    while watch && more { sleep(30); more = prOnce(id: id, project: project, title: title, pr: pr) }
case "usage":
    let pct = args.first.flatMap { Int($0) } ?? 0
    let resets = args.count > 1 ? args[1] : nil
    upsert(id: "usage-claude", project: "Claude", kind: .usage, title: "Claude usage") { j in
        j.state = .running; j.count = pct; j.total = 100; j.stepName = resets
    }
case "schedule":
    let title = args.first ?? "Scheduled task"
    let next = take("--next"), last = take("--last") ?? "ok"
    let project = take("--project") ?? detectProject()
    upsert(id: "sched-" + Paths.slug(title), project: project, kind: .scheduled, title: title) { j in
        j.state = .waiting
        j.failedCount = last == "failed" ? 1 : 0
        j.detail = [next.map { "next \($0)" }, "last " + (last == "failed" ? "FAILED" : "OK")].compactMap { $0 }.joined(separator: " · ")
    }
default:
    print(usage)
}
exit(0)
