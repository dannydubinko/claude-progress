import SwiftUI
import ProgressCore

struct RingView: View {
    var fraction: Double?
    var color: Color
    var size: CGFloat = 14
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.28), lineWidth: size * 0.2)
            Circle().trim(from: 0, to: max(fraction ?? 0.28, 0.04))
                .stroke(color, style: StrokeStyle(lineWidth: size * 0.2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size - size * 0.2, height: size - size * 0.2)
        .frame(width: size, height: size)
    }
}

struct StripeBar: View {
    let t: Theme
    var color: Color
    var animated: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !animated)) { ctx in
            Canvas { g, size in
                let phase = animated ? CGFloat(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)) * 12 : 0
                let shape = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: t.barRadius)
                g.fill(shape, with: .color(color.opacity(0.25)))
                g.clip(to: shape)
                var x: CGFloat = -12 + phase
                while x < size.width + 12 {
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + 6, y: size.height))
                    p.addLine(to: CGPoint(x: x + 6 + size.height, y: 0)); p.addLine(to: CGPoint(x: x + size.height, y: 0)); p.closeSubpath()
                    g.fill(p, with: .color(color)); x += 12
                }
            }
        }
        .frame(height: t.flat ? 9 : 6)
    }
}

struct JobBar: View {
    let t: Theme
    let job: Job
    let animated: Bool
    var h: CGFloat { t.flat ? 9 : 6 }
    func fill(_ c: Color) -> some View {
        RoundedRectangle(cornerRadius: t.barRadius).fill(c).shadow(color: t.glow ? c.opacity(0.9) : .clear, radius: 4)
    }
    var body: some View {
        let c = t.accent(job)
        if let n = job.steps, n > 1, job.state != .failed, job.state != .lost {
            HStack(spacing: 3) {
                ForEach(1...n, id: \.self) { i in
                    let done = job.step.map { i < $0 } ?? false
                    let cur = job.step == i
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: t.barRadius).fill(t.track)
                            fill(c).frame(width: done ? g.size.width : (cur ? g.size.width * 0.5 : 0))
                        }
                    }.frame(height: h)
                }
            }
        } else if let f = job.fraction ?? (job.state == .failed || job.state == .lost ? 1.0 : nil) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: t.barRadius).fill(t.track)
                    fill(c).frame(width: g.size.width * f)
                }
            }.frame(height: h)
        } else {
            StripeBar(t: t, color: c, animated: animated && job.state == .running)
        }
    }
}

struct JobRow: View {
    let t: Theme
    let job: Job
    let now: Date
    let animated: Bool
    var from: String? = nil
    var onFrom: (() -> Void)? = nil
    var lit = false
    var onTap: (() -> Void)?

    var elapsed: Double { (job.ended ?? now.timeIntervalSince1970) - job.started }

    var rightMain: String {
        switch job.state {
        case .failed:
            if let f = job.failedCount, f > 0, let n = job.total ?? job.count { return "\(f) of \(n) failed" }
            return "failed"
        case .lost: return "stopped"
        case .done: return "done"
        default:
            if job.kind == .claude { return job.needsYou ? "needs you" : "working" }
            if job.state == .waiting { return "waiting \(fmtDuration(elapsed))" }
            if let s = job.step, let n = job.steps { return "Step \(s) of \(n)" }
            if let f = job.fraction { return "\(Int(f * 100))%" }
            return "running \(fmtDuration(elapsed))"
        }
    }
    /// The coloured word beside it already says build or test, so the title is only what is being built.
    var shortTitle: String {
        if job.title == "swift build" || job.title == "swift test" { return job.project }
        guard [.build, .test, .release].contains(job.kind) else { return job.title }
        let name = job.title.replacingOccurrences(of: "^(Build|Tests|Release) · ", with: "", options: .regularExpression)
        return name.replacingOccurrences(of: "-(Mac|macOS|iOS)$", with: "", options: .regularExpression)
    }
    var left: String {
        switch job.state {
        case .failed: return job.detail ?? "tap to copy the first error"
        case .lost: return "\(job.stepName.map { "last step \($0)" } ?? "process went away") · tap to dismiss"
        case .paused: return "paused by Warmth"
        default:
            if job.needsYou { return job.detail ?? "needs approval or an answer" }
            if let s = job.stepName { return s }
            if let c = job.count, let n = job.total { return "\(c) of \(n) \(job.kind.unit)" }
            if let c = job.count { return "\(c) \(job.kind.unit) so far" }
            if job.kind == .notarize { return "Apple is checking" }
            if job.kind == .claude { return job.detail ?? "" }
            return job.steps == nil ? "first run, time unknown" : ""
        }
    }
    var right: String {
        if job.state == .failed || job.state == .lost || job.state == .done { return "took \(fmtDuration(elapsed))" }
        if job.state == .paused { return "stopped at \(fmtDuration(elapsed))" }
        if let u = job.usual { return "\(fmtDuration(elapsed)) · usually \(fmtDuration(u))" }
        if let f = job.fraction, f >= 0.1, elapsed > 5 {
            let rem = elapsed / f - elapsed
            return rem >= 90 ? "about \(Int((rem / 60).rounded())) min left" : "about \(Int(rem)) s left"
        }
        if job.kind == .claude || job.kind == .notarize { return fmtDuration(elapsed) }
        return job.fraction == nil ? "no guess" : fmtDuration(elapsed)
    }

    var body: some View {
        let c = t.accent(job)
        let bad = job.state == .failed || job.state == .lost
        VStack(spacing: 6) {
            HStack {
                Circle().fill(c).frame(width: 8, height: 8)
                Text(job.kind.label.uppercased()).font(t.font(9, .bold)).foregroundColor(c)
                Text(shortTitle).font(t.font(t.flat ? 15 : 13, t.flat ? .heavy : .semibold)).lineLimit(1)
                Spacer()
                Text(rightMain).font(t.font(12, .medium)).foregroundColor(job.state == .paused ? c : t.fg)
            }
            if let from = from {
                Text(from).font(t.font(11)).foregroundColor(t.dim).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { onFrom?() }
                    .help("Open this session in Claude")
            }
            JobBar(t: t, job: job, animated: animated)
            HStack {
                Text(left).lineLimit(1)
                Spacer()
                Text(right).lineLimit(1)
            }.font(t.font(11)).foregroundColor(t.dim)
        }
        .padding(t.flat ? EdgeInsets(top: 10, leading: bad ? 8 : 0, bottom: bad ? 8 : 4, trailing: bad ? 8 : 0) : EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
        .background(RoundedRectangle(cornerRadius: t.cardRadius).fill(lit ? c.opacity(0.30) : (bad ? c.opacity(0.10) : t.card)))
        .overlay(RoundedRectangle(cornerRadius: t.cardRadius).stroke(lit || bad ? c : t.cardBorder, lineWidth: lit ? 2 : (bad ? 1.5 : 1)))
        .overlay(alignment: .top) { if t.flat && !bad { Rectangle().fill(t.fg).frame(height: 2).offset(y: -2) } }
        .shadow(color: t.shadow ? Color.black.opacity(0.10) : .clear, radius: 2, y: 1)
        .contentShape(Rectangle())
        .onTapGesture { onTap?() }
    }
}

/// A small row for things that are on rather than making progress.
struct AlwaysRow: View {
    let t: Theme
    let job: Job
    let now: Date
    var body: some View {
        let c = (job.failedCount ?? 0) > 0 ? t.bad : t.color(job.kind)
        HStack(spacing: 8) {
            if job.kind == .usage, let f = job.fraction {
                RingView(fraction: f, color: c, size: 14)
            } else { Circle().fill(c).frame(width: 8, height: 8) }
            Text(job.title).font(t.font(12, .medium)).lineLimit(1)
            Spacer()
            Text(detail).font(t.font(11)).foregroundColor(t.dim).lineLimit(1)
        }
    }
    var detail: String {
        switch job.kind {
        case .usage: return "\(job.count ?? 0)% used" + (job.stepName.map { " · \($0)" } ?? "")
        case .scheduled: return job.detail ?? "waiting for next run"
        default: return "on \(fmtDuration(now.timeIntervalSince1970 - job.started))"
        }
    }
}

struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct PopupView: View {
    @ObservedObject var store: Store
    @AppStorage("alertRelease") var alertRelease = true
    @AppStorage("alertClaude") var alertClaude = true
    @AppStorage("sessions") var sessionsMode = "all"
    var t: Theme { store.theme }
    private var connectedState = State<Bool>(initialValue: ClaudeHooks.isConnected)
    private var connected: Bool { get { connectedState.wrappedValue } nonmutating set { connectedState.wrappedValue = newValue } }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            content(now: store.isStatic ? Date() : ctx.date)
        }
        .frame(width: 340)
        .background(GeometryReader { g in Color.clear.preference(key: HeightKey.self, value: g.size.height) })
        .modifier(PanelSkin(t: t, live: !store.isStatic))
        .onPreferenceChange(HeightKey.self) { _ in
            if !store.isStatic { NotificationCenter.default.post(name: .progressResize, object: nil) }
        }
        .preferredColorScheme(t.dark ? .dark : .light)
        .onReceive(NotificationCenter.default.publisher(for: .claudeConnection)) { _ in connected = ClaudeHooks.isConnected }
    }

    func pill(_ s: String, primary: Bool, _ action: @escaping () -> Void) -> some View {
        Text(s).padding(.horizontal, 12).padding(.vertical, 6)
            .foregroundColor(primary ? (t.dark ? .black : .white) : t.fg)
            .background(RoundedRectangle(cornerRadius: min(t.cardRadius, 14)).fill(primary ? t.build : t.track))
            .onTapGesture(perform: action)
    }

    var claudeCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Connect Claude Code").font(t.font(13, .semibold))
            Text("So Progress can show which sessions are working, need you or are done.")
                .font(t.font(12)).foregroundColor(t.dim).fixedSize(horizontal: false, vertical: true)
            pill("Connect…", primary: true) {
                NotificationCenter.default.post(name: .progressClosePanel, object: nil)
                DispatchQueue.main.async { ClaudeConnect.ask(connect: true) }
            }.font(t.font(12, .semibold))
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: t.cardRadius).fill(t.card))
        .overlay(RoundedRectangle(cornerRadius: t.cardRadius).stroke(t.cardBorder))
    }

    var warmthCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Connect Warmth? (optional)").font(t.font(13, .semibold))
            Text("Warmth is the Mac heat and speed app. Connect it and Progress can show \"paused by Warmth\" and the chip temperature. Progress only reads it, it never changes Warmth.")
                .font(t.font(12)).foregroundColor(t.dim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                pill("Connect", primary: true) { store.warmthChoice = "connected" }
                pill("Not now", primary: false) { store.warmthChoice = "declined" }
            }.font(t.font(12, .semibold))
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: t.cardRadius).fill(t.card))
        .overlay(RoundedRectangle(cornerRadius: t.cardRadius).stroke(t.cardBorder))
    }

    @ViewBuilder func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Progress").font(t.head(t.flat ? 26 : 17))
                Spacer()
                Image(systemName: "gearshape.fill").font(.system(size: 11)).padding(7)
                    .background(Circle().fill(t.track))
                    .onTapGesture { if !store.isStatic { SettingsWindow.show(store) } }
            }
            if store.warmthChoice.isEmpty && store.warmthFound { warmthCard }
            if sessionsMode != "off" && !connected && !store.isStatic { claudeCard }
            HStack {
                Text("Show").foregroundColor(t.dim)
                Spacer()
                if store.isStatic {
                    Text(store.show + " ▾")
                } else {
                    Menu {
                        Button("All") { store.show = "All" }
                        ForEach(store.projects, id: \.self) { p in Button(p) { store.show = p } }
                    } label: { Text(store.show + " ▾") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
            }
            .font(t.font(13)).padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: t.cardRadius).fill(t.flat ? t.track : t.card))
            .overlay(RoundedRectangle(cornerRadius: t.cardRadius).stroke(t.cardBorder))

            // Claude chats have their own list below, so they are not repeated as job rows.
            let rows = (store.problems + store.active + store.recentDone).filter { $0.kind != .claude }
            let lines = sessionsMode == "off" ? [] : store.sessions
            if rows.isEmpty && lines.isEmpty {
                VStack(spacing: 6) {
                    Text("Nothing running").font(t.font(13, .medium))
                    ForEach(store.lastFinished.filter { $0.kind != .claude }) { j in
                        Text("\(j.title) ✓ \(ago(j, now))").font(t.font(11)).foregroundColor(t.dim)
                    }
                }.frame(maxWidth: .infinity).padding(.vertical, 18)
            } else {
                ForEach(rows) { j in
                    JobRow(t: t, job: j, now: now, animated: !store.isStatic, from: store.startedBy(j), onFrom: { store.openStarter(j) }, lit: store.lit == j.id) { store.acknowledge(j) }
                }
                if let l = store.lastFinished.first(where: { $0.kind != .claude }), !rows.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark").foregroundColor(.green).font(.system(size: 10, weight: .bold))
                        Text("Last finished: \(l.title), \(clock(l.ended ?? l.updated))")
                    }.font(t.font(11)).foregroundColor(t.dim)
                }
            }
            if !lines.isEmpty { SessionsView(t: t, lines: lines, now: now.timeIntervalSince1970, lit: store.lit) { store.open(session: $0) } }
            if !store.always.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Running").font(t.font(11, .semibold)).foregroundColor(t.dim)
                    ForEach(store.always) { j in AlwaysRow(t: t, job: j, now: now) }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: t.cardRadius).fill(t.flat ? Color.clear : t.card))
                .overlay(RoundedRectangle(cornerRadius: t.cardRadius).stroke(t.cardBorder))
            }
            HStack {
                Text("Settings…").onTapGesture { if !store.isStatic { SettingsWindow.show(store) } }
                Spacer()
                Text("Quit").onTapGesture { if !store.isStatic { NSApplication.shared.terminate(nil) } }
            }.font(t.font(11)).foregroundColor(t.dim)
            if store.warmthChoice == "connected", let w = store.warmth {
                Divider().opacity(0.5)
                HStack { Text(w.line); Spacer(); Text("\(store.active.count) jobs") }
                    .font(t.font(11)).foregroundColor(t.dim)
            }
        }
        .padding(14)
        .foregroundColor(t.fg)
        .overlay(alignment: .center) { EmptyView() }
    }

    func clock(_ s: Double) -> String {
        let f = DateFormatter(); f.dateFormat = "h:mm a"; return f.string(from: Date(timeIntervalSince1970: s))
    }
    func ago(_ j: Job, _ now: Date) -> String {
        let s = now.timeIntervalSince1970 - (j.ended ?? j.updated)
        if s < 90 { return "just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        return clock(j.ended ?? j.updated)
    }
}
