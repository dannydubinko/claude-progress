import SwiftUI
import ProgressCore

/// One line in the "Claude sessions" list.
struct SessionLine: Identifiable, Equatable {
    /// waiting = stopped until you answer. ready = finished its turn. open = seen on the Mac, but no report yet.
    enum State: Int { case waiting, working, ready, open }
    var id: String
    var name: String
    var project: String
    var state: State
    var since: Double? = nil
    var detail: String? = nil
    var count = 1
    /// The session's name in the Claude app, when it has one.
    var title: String? = nil
    /// Finished, and you have not opened it since.
    var unread = false
}

/// A Claude session process seen on this Mac. It says a session is open, not whether it is working.
struct OpenSession: Equatable { var name: String; var project: String }

enum SessionScan {
    /// "my-app" + "design-logos-a57d34" -> "my-app · design logos"
    static func name(project: String, folder: String) -> String {
        if folder == project || folder.isEmpty { return project }
        let short = folder.replacingOccurrences(of: "-[0-9a-f]{6}$", with: "", options: .regularExpression)
        return "\(project) · \(short.replacingOccurrences(of: "-", with: " "))"
    }

    /// Read only. nil when the process list could not be read.
    static func scan() -> [OpenSession]? {
        let out = ProcessWatcher.run("/bin/ps", ["-axo", "pid=,comm="])
        if out.isEmpty { return nil }
        let pids = out.split(separator: "\n").compactMap { line -> String? in
            let f = line.split(separator: " ", maxSplits: 1)
            guard f.count == 2, f[1] == "claude" || f[1].hasSuffix("/claude") else { return nil }
            return String(f[0])
        }
        if pids.isEmpty { return [] }
        var projects: [String: String] = [:]
        return ProcessWatcher.run("/usr/sbin/lsof", ["-a", "-p", pids.joined(separator: ","), "-d", "cwd", "-Fn"])
            .split(separator: "\n").filter { $0.hasPrefix("n/") }.map { line in
                let cwd = String(line.dropFirst())
                let project = projects[cwd] ?? detectProject(cwd: cwd)
                projects[cwd] = project
                return OpenSession(name: name(project: project, folder: URL(fileURLWithPath: cwd).lastPathComponent), project: project)
            }
    }
}

extension Store {
    /// Only sessions that are running: what the hooks report, then the ones only seen as processes.
    var sessions: [SessionLine] {
        let now = Date().timeIntervalSince1970
        var left = Dictionary(grouping: openSessions, by: { $0.name }).mapValues { (count: $0.count, project: $0[0].project) }
        var out: [SessionLine] = []
        let reports = jobs.filter { $0.kind == .claude && now - $0.updated < 12 * 3600 }
        // Busy ones first, then the newest finished ones, so an old report cannot take a newer one's place.
        for j in reports.sorted(by: { ($0.isActive ? 1 : 0, $0.updated) > ($1.isActive ? 1 : 0, $1.updated) }) {
            let name = SessionScan.name(project: j.project, folder: j.title)
            let state: SessionLine.State = j.state == .waiting ? .waiting : (j.isActive ? .working : .ready)
            // A finished session is only listed while its process is still open.
            if state == .ready && (left[name]?.count ?? 0) <= 0 { continue }
            left[name]?.count -= 1
            out.append(SessionLine(id: j.id, name: name, project: j.project, state: state,
                                   since: state == .ready ? (j.ended ?? j.updated) : (state == .waiting ? j.updated : j.started),
                                   detail: j.detail, title: sessionTitles[j.id],
                                   unread: state == .ready && unread.contains(j.id)))
        }
        for (name, o) in left where o.count > 0 {
            out.append(SessionLine(id: "open-\(name)", name: name, project: o.project, state: .open, count: o.count))
        }
        if show != "All" { out = out.filter { $0.project == show } }
        return out.sorted {
            if $0.state != $1.state { return $0.state.rawValue < $1.state.rawValue }
            if $0.state == .ready && $0.unread != $1.unread { return $0.unread }
            if $0.state == .ready { return ($0.since ?? 0) > ($1.since ?? 0) }
            return $0.name < $1.name
        }
    }

    func updateSessions(_ new: [OpenSession]) {
        let sorted = new.sorted { $0.name < $1.name }
        if sorted != openSessions { openSessions = sorted }
    }
}

/// Three lists that open and close: Needs you, Working, Done. Which ones are open is remembered.
struct SessionsView: View {
    let t: Theme
    let lines: [SessionLine]
    let now: Double
    var lit: String? = nil
    var onOpen: (String) -> Void = { _ in }
    @AppStorage("openNeedsYou") private var openNeeds = true
    @AppStorage("openWorking") private var openWorking = true
    @AppStorage("openReady") private var openReady = false

    var body: some View {
        let unknown = lines.filter { $0.state == .open }.reduce(0) { $0 + $1.count }
        VStack(alignment: .leading, spacing: 6) {
            group("Needs you", .waiting, t.paused, $openNeeds)
            group("Working", .working, t.color(.claude), $openWorking)
            group("Done", .ready, t.dark ? Color(red: 0.37, green: 0.83, blue: 0.55) : Color(red: 0.11, green: 0.55, blue: 0.30), $openReady)
            if unknown > 0 {
                Text("\(unknown) \(lines.contains { $0.state != .open } ? "more " : "Claude sessions ")open, not reporting yet")
                    .font(t.font(10)).foregroundColor(t.dim).padding(.horizontal, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder func group(_ title: String, _ state: SessionLine.State, _ color: Color, _ isOpen: Binding<Bool>) -> some View {
        let rows = lines.filter { $0.state == state }
        if !rows.isEmpty {
            HStack(spacing: 7) {
                Image(systemName: isOpen.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .bold)).foregroundColor(t.dim).frame(width: 12)
                Text(title).font(t.font(12, .bold)).foregroundColor(color)
                // Seen even while the list is closed.
                if rows.contains(where: { $0.unread }) { unreadDot }
                Spacer()
                Text("\(rows.count)").font(t.font(11, .bold)).foregroundColor(color)
                    .padding(.horizontal, 8).padding(.vertical, 1).background(Capsule().fill(t.track))
            }
            .padding(.horizontal, 4).padding(.vertical, 4)
            .contentShape(Rectangle())
            .onTapGesture { isOpen.wrappedValue.toggle() }
            if isOpen.wrappedValue {
                ForEach(Array(rows.prefix(8))) { row($0, color) }
                if rows.count > 8 { Text("+ \(rows.count - 8) more").font(t.font(11)).foregroundColor(t.dim).padding(.horizontal, 4) }
            }
        }
    }

    var unreadDot: some View { Circle().fill(Color(red: 0.25, green: 0.56, blue: 1)).frame(width: 8, height: 8) }

    func row(_ s: SessionLine, _ color: Color) -> some View {
        let busy = s.state != .ready
        let clicked = lit == s.id
        return HStack(spacing: 9) {
            if busy {
                Circle().fill(color).frame(width: 9, height: 9).padding(3).background(Circle().fill(color.opacity(0.22)))
            } else {
                Circle().strokeBorder(color, lineWidth: 2).frame(width: 9, height: 9).padding(3)
            }
            VStack(alignment: .leading, spacing: 1) {
                // Folder on top, which session under it. The toggle already says working or ready,
                // so only a session without a name, or one that needs you, gets the status words.
                Text(s.name).font(t.font(12, busy ? .semibold : .regular)).foregroundColor(busy ? t.fg : t.dim).lineLimit(1)
                if let title = s.title { Text(title).font(t.font(11)).foregroundColor(busy ? t.fg.opacity(0.75) : t.dim).lineLimit(1) }
                if s.title == nil || s.state == .waiting {
                    Text(what(s)).font(t.font(10)).foregroundColor(s.state == .waiting ? color : t.dim).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if s.unread { unreadDot }
            Text(right(s)).font(t.font(11)).foregroundColor(t.dim)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: t.cardRadius).fill(clicked ? color.opacity(0.30) : (busy ? t.card : Color.clear)))
        .overlay(RoundedRectangle(cornerRadius: t.cardRadius).stroke(clicked || s.state == .waiting ? color : t.cardBorder, lineWidth: clicked ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture { onOpen(s.id) }
        .help(s.state == .open ? "" : "Open this session in Claude")
    }

    func what(_ s: SessionLine) -> String {
        switch s.state {
        case .waiting: return s.detail ?? "Needs approval or an answer"
        case .working: return "Working"
        case .ready: return "Done"
        case .open: return "Open"
        }
    }
    func right(_ s: SessionLine) -> String {
        guard let since = s.since else { return "" }
        let d = max(0, now - since)
        if s.state != .ready { return fmtDuration(d) }
        return d < 90 ? "just now" : (d < 3600 ? "\(Int(d / 60)) min" : "\(Int(d / 3600)) h")
    }
}
