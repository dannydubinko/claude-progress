import SwiftUI
import ProgressCore

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// One look: colours, font, corner shapes. The layout never changes.
/// Every family has a light and a dark version.
struct Theme: Identifiable {
    let family: String
    let name: String
    let dark: Bool
    let bg, card, fg, dim, build, test, paused, bad, track, border, cardBorder: Color
    var design: Font.Design = .default
    var headDesign: Font.Design? = nil
    var headWeight: Font.Weight = .bold
    var popRadius: CGFloat = 16
    var cardRadius: CGFloat = 10
    var barRadius: CGFloat = 3
    var glow = false
    var flat = false      // no cards, just rules (Swiss)
    var shadow = false    // soft shadow under cards
    /// The user's own font choice. nil means "the theme's own look".
    var fontName: String? = nil
    var fontDesign: Font.Design? = nil
    var scale: CGFloat = 1

    var id: String { family + (dark ? "-dark" : "-light") }

    func font(_ size: CGFloat, _ w: Font.Weight = .regular) -> Font {
        let sz = size * scale
        if let n = fontName { return .custom(n, size: sz).weight(w) }
        return .system(size: sz, weight: w, design: fontDesign ?? design)
    }
    func head(_ size: CGFloat) -> Font {
        let sz = size * scale
        if let n = fontName { return .custom(n, size: sz).weight(headWeight) }
        return .system(size: sz, weight: headWeight, design: fontDesign ?? headDesign ?? design)
    }
    /// Menu bar text: your font, but never scaled (the bar has a fixed height).
    func bar(_ size: CGFloat, _ w: Font.Weight = .medium) -> Font {
        if let n = fontName { return .custom(n, size: size).weight(w) }
        return .system(size: size, weight: w, design: fontDesign ?? .default)
    }

    static let fonts: [(id: String, name: String)] = [
        ("theme", "Theme's own"), ("system", "System"), ("rounded", "Rounded"), ("serif", "Serif"),
        ("mono", "Mono"), ("avenir", "Avenir Next"), ("helvetica", "Helvetica Neue"), ("georgia", "Georgia"),
    ]

    /// One colour per kind. Build and test follow the theme; the rest keep a steady hue so a kind always looks the same.
    func color(_ k: JobKind) -> Color {
        switch k {
        case .build: return build
        case .test: return test
        case .release, .notarize: return Color(hex: dark ? 0x7FBF7B : 0x3F8A4A)
        case .claude: return Color(hex: dark ? 0xA98BE0 : 0x7A52C2)
        case .pr: return Color(hex: dark ? 0x45B3C2 : 0x1F7F8D)
        case .deploy: return Color(hex: dark ? 0xE07FB4 : 0xB24F88)
        case .install: return Color(hex: dark ? 0x9CA3AF : 0x6B7280)
        case .lint: return Color(hex: dark ? 0xCDA24A : 0x9A7324)
        case .devserver: return Color(hex: dark ? 0x7B9BEA : 0x4663C0)
        case .scheduled: return Color(hex: dark ? 0x9C8DD8 : 0x6A5BAA)
        case .usage: return Color(hex: dark ? 0xEBA04F : 0xC4701F)
        }
    }

    func accent(_ j: Job) -> Color {
        switch j.state {
        case .failed, .lost: return bad
        case .paused: return paused
        case .waiting: return j.kind == .claude ? paused : color(j.kind)
        default: return color(j.kind)
        }
    }

    static let families = ["glass", "claude", "mac", "paper", "terminal", "soft", "swiss", "midnight"]
    static func named(_ family: String, dark: Bool) -> Theme {
        let f = families.contains(family) ? family : "glass"
        return make(f, dark)
    }
    static func familyName(_ f: String) -> String {
        ["glass": "Glass", "claude": "Claude", "mac": "Mac", "paper": "Paper", "terminal": "Terminal",
         "soft": "Soft rounded", "swiss": "Bold Swiss", "midnight": "Neon midnight"][f] ?? f
    }

    private static func make(_ f: String, _ d: Bool) -> Theme {
        let n = familyName(f)
        func w(_ o: Double) -> Color { Color.white.opacity(o) }
        func k(_ o: Double) -> Color { Color.black.opacity(o) }
        func x(_ h: UInt32, _ o: Double = 1) -> Color { Color(hex: h, opacity: o) }
        switch (f, d) {
        case ("glass", true):
            return Theme(family: f, name: n, dark: true, bg: x(0x17171D), card: w(0.06), fg: .white, dim: x(0x9A9AA5),
                build: x(0x4D84FF), test: x(0xA866FA), paused: x(0xFAC733), bad: x(0xFF555C),
                track: w(0.14), border: w(0.12), cardBorder: .clear)
        case ("glass", false):
            return Theme(family: f, name: n, dark: false, bg: x(0xEBEDF7), card: w(0.75), fg: x(0x1B1D2E), dim: x(0x6C7088),
                build: x(0x3B6FE8), test: x(0x9345E0), paused: x(0xD99A00), bad: x(0xE5383B),
                track: x(0x1B1D2E, 0.10), border: w(0.9), cardBorder: w(0.9), shadow: true)

        case ("claude", false):
            return Theme(family: f, name: n, dark: false, bg: x(0xFAF9F5), card: .white, fg: x(0x141413), dim: x(0x83827D),
                build: x(0xD97757), test: x(0x6A9BCC), paused: x(0xD4A017), bad: x(0xB3261E),
                track: x(0xE8E6DC), border: x(0xE3DACC), cardBorder: x(0xE8E6DC),
                headDesign: .serif, headWeight: .semibold, cardRadius: 12, barRadius: 4, shadow: true)
        case ("claude", true):
            return Theme(family: f, name: n, dark: true, bg: x(0x1F1E1D), card: x(0x2B2A27), fg: x(0xFAF9F5), dim: x(0xB1ADA1),
                build: x(0xD97757), test: x(0x6A9BCC), paused: x(0xE0B040), bad: x(0xF0625A),
                track: x(0xFAF9F5, 0.12), border: x(0xFAF9F5, 0.14), cardBorder: x(0xFAF9F5, 0.08),
                headDesign: .serif, headWeight: .semibold, cardRadius: 12, barRadius: 4)

        case ("mac", false):
            return Theme(family: f, name: n, dark: false, bg: x(0xF6F6F8), card: .white, fg: x(0x1C1C1E), dim: x(0x707078),
                build: x(0x0A7AFF), test: x(0x8E44D6), paused: x(0xE0A100), bad: x(0xE5383B),
                track: k(0.10), border: k(0.10), cardBorder: k(0.05), shadow: true)
        case ("mac", true):
            return Theme(family: f, name: n, dark: true, bg: x(0x1E1E20), card: x(0x2C2C2E), fg: .white, dim: x(0x98989F),
                build: x(0x0A84FF), test: x(0xBF5AF2), paused: x(0xFFD60A), bad: x(0xFF453A),
                track: w(0.14), border: w(0.12), cardBorder: .clear)

        case ("paper", false):
            return Theme(family: f, name: n, dark: false, bg: x(0xF3ECDF), card: x(0xFBF6EA), fg: x(0x2B2118), dim: x(0x8A7A66),
                build: x(0xC2562B), test: x(0x7A5A2E), paused: x(0xC99A1E), bad: x(0xC0392B),
                track: x(0x2B2118, 0.12), border: x(0x2B2118, 0.17), cardBorder: x(0x2B2118, 0.13),
                design: .serif, popRadius: 10, cardRadius: 6, barRadius: 1)
        case ("paper", true):
            return Theme(family: f, name: n, dark: true, bg: x(0x211B15), card: x(0x2B231B), fg: x(0xEADFCB), dim: x(0xA08F78),
                build: x(0xE07A4A), test: x(0xC9A063), paused: x(0xE0B040), bad: x(0xE8604F),
                track: x(0xEADFCB, 0.12), border: x(0xEADFCB, 0.16), cardBorder: x(0xEADFCB, 0.10),
                design: .serif, popRadius: 10, cardRadius: 6, barRadius: 1)

        case ("terminal", true):
            return Theme(family: f, name: n, dark: true, bg: x(0x07090A), card: x(0x0D1214), fg: x(0xC8F7D2), dim: x(0x5F8A6B),
                build: x(0x3DFF7E), test: x(0xFFB42E), paused: x(0xFFE14D), bad: x(0xFF5A5A),
                track: x(0x3DFF7E, 0.14), border: x(0x3DFF7E, 0.27), cardBorder: x(0x3DFF7E, 0.19),
                design: .monospaced, headWeight: .semibold, popRadius: 4, cardRadius: 2, barRadius: 0)
        case ("terminal", false):
            return Theme(family: f, name: n, dark: false, bg: x(0xF4F7F2), card: x(0xE8EFE5), fg: x(0x1A3322), dim: x(0x5E7A66),
                build: x(0x0E8F3E), test: x(0xC27800), paused: x(0xA88B00), bad: x(0xC62828),
                track: x(0x1A3322, 0.12), border: x(0x1A3322, 0.30), cardBorder: x(0x1A3322, 0.18),
                design: .monospaced, headWeight: .semibold, popRadius: 4, cardRadius: 2, barRadius: 0)

        case ("soft", false):
            return Theme(family: f, name: n, dark: false, bg: x(0xFBEEF3), card: .white, fg: x(0x4A2C3D), dim: x(0xA07B8C),
                build: x(0xFF7AA8), test: x(0x9B8CFF), paused: x(0xF2B230), bad: x(0xE8445A),
                track: x(0x4A2C3D, 0.09), border: x(0x4A2C3D, 0.10), cardBorder: .white,
                design: .rounded, popRadius: 28, cardRadius: 20, barRadius: 99, shadow: true)
        case ("soft", true):
            return Theme(family: f, name: n, dark: true, bg: x(0x2A1B25), card: x(0x38242F), fg: x(0xFBE6EF), dim: x(0xB88EA3),
                build: x(0xFF7AA8), test: x(0x9B8CFF), paused: x(0xF2B230), bad: x(0xFF5C74),
                track: x(0xFBE6EF, 0.12), border: x(0xFBE6EF, 0.12), cardBorder: x(0xFBE6EF, 0.06),
                design: .rounded, popRadius: 28, cardRadius: 20, barRadius: 99)

        case ("swiss", false):
            return Theme(family: f, name: n, dark: false, bg: .white, card: .clear, fg: .black, dim: x(0x555555),
                build: x(0xFF4400), test: .black, paused: x(0xD99A00), bad: x(0xE00020),
                track: k(0.08), border: .black, cardBorder: .clear,
                headWeight: .black, popRadius: 0, cardRadius: 0, barRadius: 0, flat: true)
        case ("swiss", true):
            return Theme(family: f, name: n, dark: true, bg: .black, card: .clear, fg: .white, dim: x(0xA0A0A0),
                build: x(0xFF5A1F), test: .white, paused: x(0xF5B800), bad: x(0xFF3355),
                track: w(0.16), border: .white, cardBorder: .clear,
                headWeight: .black, popRadius: 0, cardRadius: 0, barRadius: 0, flat: true)

        case ("midnight", true):
            return Theme(family: f, name: n, dark: true, bg: x(0x0B1020), card: x(0x121A33), fg: x(0xE8EEFF), dim: x(0x7D8BB5),
                build: x(0x2BD4FF), test: x(0xFF4FD8), paused: x(0xFFD84D), bad: x(0xFF5570),
                track: w(0.10), border: x(0x2BD4FF, 0.27), cardBorder: x(0x2BD4FF, 0.13),
                popRadius: 20, cardRadius: 14, glow: true)
        default: // midnight light ("Daylight")
            return Theme(family: f, name: n, dark: false, bg: x(0xEEF4FF), card: .white, fg: x(0x0B1020), dim: x(0x5A6C99),
                build: x(0x0094C6), test: x(0xC21CA0), paused: x(0xB88700), bad: x(0xD6204A),
                track: x(0x0B1020, 0.08), border: x(0x0094C6, 0.30), cardBorder: x(0x0094C6, 0.15),
                popRadius: 20, cardRadius: 14, shadow: true)
        }
    }
}
