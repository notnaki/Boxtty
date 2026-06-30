import SwiftUI
import AppKit

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha)
    }
}

private func nsHex(_ hex: UInt32, _ a: Double) -> NSColor {
    NSColor(srgbRed: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255, alpha: a)
}
private func dynNS(_ light: UInt32, _ dark: UInt32, la: Double = 1, da: Double = 1) -> NSColor {
    NSColor(name: nil) { ap in
        let isDark = ap.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark ? nsHex(dark, da) : nsHex(light, la)
    }
}
private func dyn(_ light: UInt32, _ dark: UInt32, la: Double = 1, da: Double = 1) -> Color {
    Color(nsColor: dynNS(light, dark, la: la, da: da))
}

enum Theme {
    static let backdrop = dyn(0xE7ECF2, 0x13161C)
    static let canvas   = dyn(0xFBFCFE, 0x191C22)
    static let surface  = dyn(0xEDF1F6, 0x202329)
    static let surface2 = dyn(0x000000, 0xFFFFFF, la: 0.05, da: 0.06)
    static let surface3 = dyn(0x000000, 0xFFFFFF, la: 0.09, da: 0.095)
    static let elevated = dyn(0xFFFFFF, 0x272A31)

    static let text  = dyn(0x1A1E24, 0xEBEFF4)
    static let body  = dyn(0x3A3F47, 0xB9BEC6)
    static let muted = dyn(0x646A73, 0x858991)
    static let faint = dyn(0x9098A1, 0x606369)

    static let line     = dyn(0x000000, 0xFFFFFF, la: 0.10, da: 0.08)
    static let lineSoft = dyn(0x000000, 0xFFFFFF, la: 0.05, da: 0.045)

    static let backdropNS = dynNS(0xE7ECF2, 0x13161C)

    static let accent      = Color(hex: 0x2F5BF1)
    static let accentQuiet = Color(hex: 0x2F5BF1, alpha: 0.16)
    static let accentLine  = Color(hex: 0x2F5BF1, alpha: 0.40)
    static let onAccent    = Color.white

    /// UI font design, picked in Settings. Config sets this on load/change; views observing
    /// Config re-render and pick up the new value through the Theme.mono/label helpers below.
    static var fontDesign: Font.Design = .monospaced
    static func applyFontDesign(_ s: String) {
        switch s {
        case "sans":    fontDesign = .default
        case "rounded": fontDesign = .rounded
        case "serif":   fontDesign = .serif
        default:        fontDesign = .monospaced
        }
    }
    static var wordmark: Font { .system(size: 13, weight: .semibold, design: fontDesign) }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: fontDesign)
    }
    static func label(_ size: CGFloat = 9.5) -> Font {
        .system(size: size, weight: .semibold, design: fontDesign)
    }

    static let accountTints: [Color] = [
        Color(hex: 0x6FA8FF), Color(hex: 0x74C386), Color(hex: 0xC79CFF), Color(hex: 0xE0A86B),
    ]
    static func accountTint(_ id: Int) -> Color { accountTints[abs(id) % accountTints.count] }
}

extension View {
    func kbdChip() -> some View {
        self.font(Theme.mono(11))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Theme.lineSoft, lineWidth: 1))
            .foregroundStyle(Theme.faint)
    }

    func cornerTicks(_ active: Bool, color: Color = Theme.accentLine, inset: CGFloat = 0) -> some View {
        overlay(
            CornerTicks().stroke(color, lineWidth: 1.5)
                .padding(inset)
                .opacity(active ? 1 : 0)
                .animation(.easeOut(duration: 0.14), value: active)
                .allowsHitTesting(false)
        )
    }
}

struct CornerTicks: Shape {
    var len: CGFloat = 9
    func path(in r: CGRect) -> Path {
        var p = Path()
        let l = len
        p.move(to: CGPoint(x: r.minX, y: r.minY + l)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - l)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))
        p.move(to: CGPoint(x: r.minX + l, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))
        return p
    }
}
