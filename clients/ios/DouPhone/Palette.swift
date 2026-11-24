import DouKit
import SwiftUI

/// The same neutral surfaces as the Mac app (direction C, `DESIGN.md`): white in light mode, #161616 in dark mode.
extension Color {
    static let canvas = Color(light: 0xffffff, dark: 0x161616)
    static let line = Color(light: 0xe5e5e5, dark: 0x2e2e2e)
    static let ink = Color(light: 0x0d0d0d, dark: 0xececec)
    static let onInk = Color(light: 0xffffff, dark: 0x0d0d0d)
    static let sub = Color(light: 0x5d5d5d, dark: 0xb4b4b4)
    static let faint = Color(light: 0x8f8f8f, dark: 0x8e8e8e)
    static let bubble = Color(light: 0xf4f4f4, dark: 0x262626)
    static let composer = Color(light: 0xffffff, dark: 0x1e1e1e)
    static let card = Color(light: 0xf9f9f9, dark: 0x1c1c1c)
    static let field = Color(light: 0xffffff, dark: 0x2a2a2a)
    static let ok = Color(light: 0x34c759, dark: 0x30d158)

    private init(light: UInt32, dark: UInt32) {
        func color(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        }
        self.init(UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) })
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

/// Dou's logo in a circle, with a green dot while Dou is online.
struct Logo: View {
    var size: CGFloat
    var online = false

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
                if online {
                    Circle()
                        .fill(Color.ok)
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
