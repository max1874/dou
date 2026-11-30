import DouKit
import SwiftUI

/// The same colours as the Mac app (`DESIGN.md`, "大刀阔斧"): neutral greys as Grok Bot and Muse use them, a bubble for each
/// side, and one mark, the highlighter over a line quoted from the notes. Tints that sit on more than one surface (hairlines,
/// chips, a quote's card) are translucent, so they read the same on the page and inside a bubble.
extension Color {
    static let canvas = Color(light: 0xffffff, dark: 0x161616)
    static let line = Color(light: 0x1c1b1a, dark: 0xffffff, alpha: (0.09, 0.08))
    static let ink = Color(light: 0x1d1d1f, dark: 0xf2f2f2)
    static let onInk = Color(light: 0xfafafa, dark: 0x1d1d1f)
    static let sub = Color(light: 0x6e6e73, dark: 0x9b9b9b)
    static let faint = sub
    /// Dou's side of the conversation.
    static let bubble = Color(light: 0xf0f0f2, dark: 0x262626)
    /// Max's side.
    static let mine = Color(light: 0xe3e3e8, dark: 0x3a3a3c)
    static let composer = Color(light: 0xffffff, dark: 0x1f1f1f)
    static let card = Color(light: 0x1d1d1f, dark: 0xffffff, alpha: (0.05, 0.06))
    static let selected = Color(light: 0x1d1d1f, dark: 0xffffff, alpha: (0.085, 0.10))
    static let field = composer
    static let marked = Color(light: 0xffefa6, dark: 0x524417)
    static let ok = Color(light: 0x2f9e6b, dark: 0x4cc38a)
    static let danger = Color(light: 0xb93a2c, dark: 0xf0776a)

    private init(light: UInt32, dark: UInt32, alpha: (light: CGFloat, dark: CGFloat) = (1, 1)) {
        // SwiftUI resolves colours off the main thread, so the provider must not inherit the main actor.
        self.init(UIColor { @Sendable traits in
            let (hex, alpha) = traits.userInterfaceStyle == .dark ? (dark, alpha.dark) : (light, alpha.light)
            return UIColor(red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
        })
    }
}

extension Font {
    /// Native SwiftUI system font (SF Pro + PingFang SC optical metrics).
    static func dou(_ size: CGFloat, _ weight: Font.Weight = .regular, monospaced: Bool = false) -> Font {
        .system(size: size, weight: weight, design: monospaced ? .monospaced : .default)
    }
}

/// Small pill button: outlined on the background, or filled with ink for the primary action.
struct PillButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.dou(12.5, .medium))
            .foregroundStyle(primary ? Color.onInk : .ink)
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .background(primary ? Color.ink : .canvas, in: .capsule)
            .overlay { if !primary { Capsule().strokeBorder(Color.line) } }
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.6 : 1)
            .motion(.press, value: [configuration.isPressed, enabled])
            .contentShape(.capsule)
    }
}

/// A surface that opens something (a quoted line, the web sources): it darkens slightly and gives a little under the finger.
struct SurfaceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.04 : 0)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .motion(.press, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var primaryPill: PillButtonStyle { PillButtonStyle(primary: true) }
}

extension ButtonStyle where Self == SurfaceButtonStyle {
    static var surface: SurfaceButtonStyle { SurfaceButtonStyle() }
}

extension View {
    /// A copy button's answer: its icon swaps to a check and turns green, and the phone taps once.
    func copyFeedback(_ copied: Bool) -> some View {
        contentTransition(.symbolEffect(.replace))
            .foregroundStyle(copied ? Color.ok : .sub)
            .motion(.swap, value: copied)
            .sensoryFeedback(.success, trigger: copied) { $1 }
    }
}

/// Dou's logo in a circle, with a dot where his state shows: green while online, grey while out of reach.
struct Logo: View {
    var size: CGFloat
    var online: Bool?

    var body: some View {
        Image("Logo")
            .resizable()
            .scaledToFill()
            .scaleEffect(1.12)
            .frame(width: size, height: size)
            .background(.white)
            .clipShape(.circle)
            .overlay { Circle().strokeBorder(Color.line) }
            .overlay(alignment: .bottomTrailing) {
                if let online {
                    Circle()
                        .fill(online ? Color.ok : .faint)
                        .padding(2)
                        .background(Color.canvas, in: .circle)
                        .frame(width: size * 0.28 + 2, height: size * 0.28 + 2)
                        .offset(x: 1, y: 1)
                }
            }
            .motion(.swap, value: online)
            .accessibilityHidden(true)
    }
}
