import SwiftUI
import Combine

extension Notification.Name {
    static let progressResize = Notification.Name("progress.resize")
    static let progressClosePanel = Notification.Name("progress.closePanel")
}

/// The pop-up's skin: big round corners, and on macOS 26 or later the theme colour over real glass.
struct PanelSkin: ViewModifier {
    static let radius: CGFloat = 26
    let t: Theme
    let live: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        #if compiler(>=6.2)   // older developer tools do not have the glass effect
        if #available(macOS 26, *), live {
            content
                .background(t.bg.opacity(t.family == "glass" ? 0.6 : 0.82), in: shape)
                .glassEffect(.regular, in: shape)
                .overlay(shape.strokeBorder(t.border.opacity(0.6), lineWidth: 1))
        } else { solid(content, shape) }
        #else
        solid(content, shape)
        #endif
    }
    private func solid(_ content: Content, _ shape: RoundedRectangle) -> some View {
        content.background(t.bg, in: shape).clipShape(shape)
            .overlay(shape.strokeBorder(t.border.opacity(0.6), lineWidth: 1))
    }
}

/// A borderless see-through window, so the corners can be as round as we like (the system's own cannot).
final class GlassPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    private var item: NSStatusItem!
    private var panel: GlassPanel!
    private var outside: Any?
    private var closedOutside = 0.0
    private var bag: Set<AnyCancellable> = []
    private var barLook: NSKeyValueObservation?
    private var drawnDark = false
    private var drawnImage: Data?

    private var barIsDark: Bool { item.button?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])

        panel = GlassPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = NSHostingView(rootView: PopupView(store: store).padding(8))
        panel.onEscape = { [weak self] in self?.closePanel() }

        store.start()
        store.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.drawBar() }
        }.store(in: &bag)
        // Redraw when the menu bar itself turns light or dark (wallpaper or system setting).
        barLook = item.button?.observe(\.effectiveAppearance) { [weak self] _, _ in
            // Setting the icon's picture also reports a change here. Redraw only when light/dark really flipped,
            // or drawing and reporting chase each other forever and the app stops answering clicks.
            DispatchQueue.main.async { if let self, self.barIsDark != self.drawnDark { self.drawBar() } }
        }
        NotificationCenter.default.publisher(for: .progressResize).sink { [weak self] _ in
            DispatchQueue.main.async { if self?.panel.isVisible == true { self?.placePanel() } }
        }.store(in: &bag)
        NotificationCenter.default.publisher(for: .progressClosePanel).sink { [weak self] _ in
            self?.closePanel()
        }.store(in: &bag)
        drawBar()
        if ProcessInfo.processInfo.environment["PROGRESS_OPEN_SETTINGS"] != nil { SettingsWindow.show(store) }   // for testing
        if ProcessInfo.processInfo.environment["PROGRESS_OPEN_POPUP"] != nil {   // for testing
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.openPanel() }
        }
    }

    private func drawBar() {
        guard let button = item.button else { return }
        let dark = barIsDark
        drawnDark = dark
        let r = ImageRenderer(content: BarContent(store: store, fg: dark ? .white : .black))
        r.scale = 2
        let img = r.nsImage ?? NSImage(size: NSSize(width: 16, height: 22))
        img.isTemplate = false
        let data = img.tiffRepresentation
        if data != drawnImage { drawnImage = data; button.image = img }
        button.setAccessibilityLabel("Progress, \(store.active.count) running, \(store.problems.count) failed")
    }

    @objc private func clicked() {
        // The click that just closed the pop-up must not open it again.
        if ProcessInfo.processInfo.systemUptime - closedOutside < 0.3 { closedOutside = 0; return }
        if panel.isVisible { closePanel() } else { openPanel() }
    }

    private func openPanel() {
        guard placePanel() else { return }
        panel.makeKeyAndOrderFront(nil)
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closedOutside = ProcessInfo.processInfo.systemUptime
                self?.closePanel()
            }
        }
    }

    private func closePanel() {
        if let o = outside { NSEvent.removeMonitor(o); outside = nil }
        panel.orderOut(nil)
    }

    /// Under the menu bar item, exactly as big as its content.
    @discardableResult private func placePanel() -> Bool {
        guard let b = item.button, let bw = b.window, let v = panel.contentView else { return false }
        panel.appearance = NSAppearance(named: store.theme.dark ? .darkAqua : .aqua)
        v.layoutSubtreeIfNeeded()
        let size = v.fittingSize, bar = bw.convertToScreen(b.convert(b.bounds, to: nil))
        let area = (bw.screen ?? NSScreen.main)?.visibleFrame ?? bar
        let x = max(area.minX, min(area.maxX - size.width, bar.midX - size.width / 2))
        panel.setFrame(NSRect(x: x, y: bar.minY - size.height, width: size.width, height: size.height), display: true)
        return true
    }
}
