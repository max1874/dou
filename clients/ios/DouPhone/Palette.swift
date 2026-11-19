import SwiftUI

/// Mockup v2's colours (`~/AI/Artifacts/Dou/UI/Mockups/dou-v2.html`): monochrome ink on white, and in dark mode a lifted grey
/// rather than pure black, which Max asked to avoid.
extension Color {
    static let canvas = Color(light: 0xffffff, dark: 0x1e1e1e)
    static let line = Color(light: 0xececee, dark: 0x3a3a3c)
    static let ink = Color(light: 0x111111, dark: 0xf4f4f5)
    static let onInk = Color(light: 0xffffff, dark: 0x111111)
    static let sub = Color(light: 0x77777c, dark: 0x98989d)
    static let faint = Color(light: 0xa8a8ad, dark: 0x68686d)
    static let card = Color(light: 0xfafafa, dark: 0x29292b)
    static let field = Color(light: 0xffffff, dark: 0x29292b)
    static let ok = Color(light: 0x34c759, dark: 0x30d158)

    private init(light: UInt32, dark: UInt32) {
        func color(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        }
        self.init(UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) })
    }
}

extension Font {
    /// The mockup's size in points at the default text size, scaled with Dynamic Type.
    static func dou(_ size: CGFloat, _ weight: UIFont.Weight = .regular, monospaced: Bool = false) -> Font {
        let font = monospaced ? UIFont.monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        return Font(UIFontMetrics.default.scaledFont(for: font))
    }
}

/// The mockup's pill button: outlined on the background, or filled with ink for the primary action.
struct PillButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.dou(12, .medium))
            .foregroundStyle(primary ? Color.onInk : .ink)
            .padding(.horizontal, 13)
            .padding(.vertical, 5)
            .background(primary ? Color.ink : .canvas, in: .capsule)
            .overlay { if !primary { Capsule().strokeBorder(Color.line) } }
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.capsule)
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var primaryPill: PillButtonStyle { PillButtonStyle(primary: true) }
}

/// Dou's logo in a circle, with a green dot while Dou is online. It appears only in the title bar and as the thinking indicator.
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
            .accessibilityHidden(true)
    }
}
