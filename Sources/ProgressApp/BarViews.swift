import SwiftUI
import ProgressCore

/// The 12 menu bar designs. Same data, different ways of squeezing it into a few points of width.
enum BarStyle {
    static let all: [(id: String, name: String)] = [
        ("ring", "Ring + number"), ("rings3", "Activity rings"), ("perKindRing", "Ring per kind"),
        ("perKindNumber", "Number per kind"), ("twoLines", "Two lines"), ("bars", "Bars"),
        ("project", "Project first"), ("counts", "Counts"), ("dots", "One dot per job"),
        ("redWins", "Red wins"), ("rotating", "Rotating label"), ("claude", "With Claude chats"),
    ]
    /// The line under each name in Settings: what it shows and why you might pick it.
    static let why: [String: String] = [
        "ring": "Smallest. The main job, and how many more are running.",
        "rings3": "Up to three kinds of job in one icon.",
        "perKindRing": "Which kinds are running, by first letter.",
        "perKindNumber": "Exact numbers for up to three kinds.",
        "twoLines": "Main job with time left, next job below.",
        "bars": "How far along, at a glance, and the job count.",
        "project": "Which project it is, progress and time left.",
        "counts": "Tally: running, failed and held up.",
        "dots": "One colour per job, so you see how busy it is.",
        "redWins": "Failures shout. Good if you mostly care what broke.",
        "rotating": "Names each kind in turn.",
        "claude": "Jobs, plus Claude sessions working or needing you.",
    ]
}

/// Plain ring with a number of rings stacked inside each other (build outside, then test, then the rest).
struct Ring2: View {
    var f: Double?
    var color: Color
    var d: CGFloat
    var lw: CGFloat = 2.2
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.28), lineWidth: lw)
            Circle().trim(from: 0, to: max(f ?? 0.28, 0.04))
                .stroke(color, style: StrokeStyle(lineWidth: lw, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: d - lw, height: d - lw).frame(width: d, height: d)
    }
}

struct MiniBar: View {
    var f: Double?
    var color: Color
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(color.opacity(0.28))
            Capsule().fill(color).frame(width: 26 * CGFloat(max(f ?? 0.25, 0.08)))
        }.frame(width: 26, height: 4)
    }
}

struct BarContent: View {
    @ObservedObject var store: Store
    var fg: Color
    var t: Theme { store.theme }
    var dim: Color { fg.opacity(0.6) }
    /// The settings window shows every style side by side, so a style can be forced here.
    var styleOverride: String? = nil
    var style: String { styleOverride ?? store.barStyle }
    var active: [Job] { store.active }
    var lanes: [Job] { store.lanes }
    /// The job the single ring/number talks about. Claude chats only lead when nothing else runs.
    var primary: Job? { lanes.first(where: { $0.kind != .claude }) ?? lanes.first }
    var font: Font { t.bar(13, .medium) }

    func now() -> Double { Date().timeIntervalSince1970 }
    func text(_ j: Job) -> String {
        if j.state == .paused { return "paused" }
        if j.needsYou { return "needs you" }
        if let st = j.step, let n = j.steps { return "\(st)/\(n)" }
        if j.kind == .test || j.kind == .pr, let c = j.count, let n = j.total { return "\(c)/\(n)" }
        if let f = j.fraction { return "\(Int(f * 100))%" }
        if let c = j.count { return "\(c)" }
        return fmtDuration(now() - j.started)
    }
    func eta(_ j: Job) -> String? {
        guard j.state == .running, let f = j.fraction, f >= 0.1 else { return nil }
        let el = now() - j.started
        guard el > 5 else { return nil }
        let rem = el / f - el
        return rem >= 90 ? "\(Int((rem / 60).rounded()))m" : "\(Int(rem))s"
    }
    func ring(_ j: Job, _ size: CGFloat = 15) -> some View {
        Group {
            if j.state == .paused {
                Circle().strokeBorder(t.paused, style: StrokeStyle(lineWidth: 2, dash: [2.5, 2])).frame(width: size - 2, height: size - 2).frame(width: size, height: size)
            } else { RingView(fraction: j.fraction, color: t.accent(j), size: size) }
        }
    }
    var more: String { active.count > 1 ? " +\(active.count - 1)" : "" }
    func divider() -> some View { Rectangle().fill(fg.opacity(0.25)).frame(width: 1, height: 12) }
    func pill(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 11, weight: .bold)).foregroundColor(.white)
            .padding(.horizontal, 6).padding(.vertical, 1.5).background(Capsule().fill(c))
    }

    /// A red mark that is always there when something failed, so a failure can never hide behind a running job.
    @ViewBuilder var failBadge: some View {
        if !store.problems.isEmpty && style != "redWins" {
            Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundColor(t.bad)
        }
    }
    @ViewBuilder var waitBadge: some View {
        if store.claudeWaiting > 0 && style != "claude" { pill("\(store.claudeWaiting)", t.paused) }
    }

    var body: some View {
        HStack(spacing: 5) {
            failBadge
            main
            waitBadge
        }
        .font(font).foregroundColor(fg)
        .frame(height: 22).fixedSize()
    }

    @ViewBuilder var main: some View {
        if active.isEmpty {
            if !store.problems.isEmpty {
                if style == "redWins" { pill("✕ \(store.problems.count) failed", t.bad) }
                else { Text("\(store.problems.count) failed").foregroundColor(t.bad) }
            } else {
                Circle().fill(Color.gray.opacity(0.85)).frame(width: 7, height: 7).frame(width: 15, height: 15)
            }
        } else if let p = primary {
            switch style {
            case "rings3":
                let items = Array(lanes.prefix(3))
                ZStack {
                    ForEach(Array(items.enumerated()), id: \.offset) { i, j in
                        Ring2(f: j.fraction, color: t.accent(j), d: 22 - CGFloat(i) * 6.4, lw: 2.1)
                    }
                }.frame(width: 22, height: 22)
                Text(text(p) + more)
            case "perKindRing":
                HStack(spacing: 4) {
                    ForEach(Array(lanes.prefix(4)), id: \.id) { j in
                        ring(j, 17).overlay(Text(j.kind.letter).font(.system(size: 7, weight: .bold)))
                    }
                }
            case "perKindNumber":
                HStack(spacing: 6) {
                    ForEach(Array(lanes.prefix(3).enumerated()), id: \.offset) { i, j in
                        if i > 0 { divider() }
                        ring(j, 12)
                        Text(text(j)).foregroundColor(t.accent(j)).fontWeight(.semibold)
                    }
                }
            case "twoLines":
                ring(p, 17)
                VStack(alignment: .leading, spacing: -1) {
                    Text("\(p.kind.label) \(text(p))" + (eta(p).map { " · \($0)" } ?? "")).font(t.bar(9.5, .semibold))
                    if lanes.count > 1 {
                        Text("\(lanes[1].kind.label) \(text(lanes[1]))").font(t.bar(9.5, .regular)).foregroundColor(dim)
                    }
                }
            case "bars":
                VStack(spacing: 3) {
                    ForEach(Array(lanes.prefix(3)), id: \.id) { j in MiniBar(f: j.fraction, color: t.accent(j)) }
                }
                Text(active.count == 1 ? "1 job" : "\(active.count) jobs")
            case "project":
                Text(String(p.project.prefix(11))).fontWeight(.bold)
                ring(p, 14)
                Text(text(p))
                if let e = eta(p) { Text(e).foregroundColor(dim) }
                if active.count > 1 { Text("+\(active.count - 1)").foregroundColor(dim) }
            case "counts":
                let running = active.filter { $0.state == .running }.count
                let held = active.filter { $0.state == .paused || $0.needsYou }.count
                HStack(spacing: 8) {
                    if running > 0 { HStack(spacing: 3) { Circle().fill(t.color(p.kind)).frame(width: 7, height: 7); Text("\(running)") } }
                    if !store.problems.isEmpty { HStack(spacing: 3) { Circle().fill(t.bad).frame(width: 7, height: 7); Text("\(store.problems.count)") } }
                    if held > 0 { HStack(spacing: 3) { Circle().fill(t.paused).frame(width: 7, height: 7); Text("\(held)") } }
                }
            case "dots":
                HStack(spacing: 3) {
                    ForEach(Array((active + store.problems).prefix(8)), id: \.id) { j in
                        Circle().fill(t.accent(j)).frame(width: 7, height: 7)
                    }
                }
                Text(text(p))
            case "redWins":
                if !store.problems.isEmpty { pill("✕ \(store.problems.count) failed", t.bad) }
                HStack(spacing: 3) { ForEach(Array(lanes.prefix(3)), id: \.id) { j in ring(j, 13) } }
                if store.problems.isEmpty { Text(text(p) + more) }
            case "rotating":
                let j = lanes[store.rot % lanes.count]
                ring(j, 15)
                Text("\(j.kind.label) \(text(j))")
            case "claude":
                if let w = lanes.first(where: { $0.kind != .claude }) {
                    ring(w, 15); Text(text(w))
                    divider()
                }
                if store.claudeWorking + store.claudeWaiting > 0 {
                    Text("✦ \(store.claudeWorking)").foregroundColor(t.color(.claude)).fontWeight(.semibold)
                }
                if store.claudeWaiting > 0 { pill("\(store.claudeWaiting) needs you", t.paused) }
            default:
                ring(p, 15)
                Text(text(p) + more)
            }
        }
    }
}

/// What sits in the menu bar. MenuBarExtra can only draw a picture and plain text, so the whole design is drawn
/// as one picture. (Text colour follows the Mac's light/dark setting, not the theme.)
struct MenuLabel: View {
    @ObservedObject var store: Store

    var body: some View {
        if store.isStatic {
            BarContent(store: store, fg: store.theme.dark ? .white : .black)
        } else {
            Image(nsImage: render())
        }
    }

    @MainActor func render() -> NSImage {
        let r = ImageRenderer(content: BarContent(store: store, fg: store.systemDark ? .white : .black))
        r.scale = 2
        let img = r.nsImage ?? NSImage(size: NSSize(width: 16, height: 22))
        img.isTemplate = false
        return img
    }
}
