// Generated from design/tokens.json by scripts/tokens.ts. Do not edit.
import SwiftUI

public enum Tokens {
    public static let ink = Color(light: 0x141414, dark: 0xF5F5F5)
    public static let inkStrong = Color(light: 0x141414, dark: 0xF5F5F5).opacity(0.74)
    public static let inkSoft = Color(light: 0x141414, dark: 0xF5F5F5).opacity(0.6)
    public static let inkFaint = Color(light: 0x141414, dark: 0xF5F5F5).opacity(0.36)
    public static let line = Color(light: 0x141414, dark: 0xF5F5F5).opacity(0.12)
    public static let lineSoft = Color(light: 0x141414, dark: 0xF5F5F5).opacity(0.08)
    public static let chosen = Color(light: 0x141414, dark: 0xF5F5F5).opacity(0.1)
    public static let quiet = Color(light: 0x141414, dark: 0xF5F5F5).opacity(0.06)
    public static let window = Color(light: 0xF7F7F7, dark: 0x191919)
    public static let raised = Color(light: 0xFCFCFC, dark: 0x212121)
    public static let marked = Color(light: 0xFFEFA6, dark: 0x5C4B14)
    public static let code = Color(light: 0xEDEDED, dark: 0x262626)
    public static let ok = Color(light: 0x248A5C, dark: 0x4CC38A)
    public static let danger = Color(light: 0xB93A2C, dark: 0xF0776A)

    public static let column: CGFloat = 680
    public static let boxRadius: CGFloat = 8
    public static let fieldRadius: CGFloat = 22
    public static let exchangeGap: CGFloat = 22
    public static let thumbnail: CGFloat = 160

    public enum Duration {
        public static let press: Double = 0.12
        public static let swap: Double = 0.18
        public static let presence: Double = 0.24
        public static let expand: Double = 0.26
        public static let panel: Double = 0.3
        public static let slide: Double = 0.22
    }
}

// So a view says .foregroundStyle(.inkSoft) as it says .secondary.
public extension ShapeStyle where Self == Color {
    static var ink: Color { Tokens.ink }
    static var inkStrong: Color { Tokens.inkStrong }
    static var inkSoft: Color { Tokens.inkSoft }
    static var inkFaint: Color { Tokens.inkFaint }
    static var line: Color { Tokens.line }
    static var lineSoft: Color { Tokens.lineSoft }
    static var chosen: Color { Tokens.chosen }
    static var quiet: Color { Tokens.quiet }
    static var window: Color { Tokens.window }
    static var raised: Color { Tokens.raised }
    static var marked: Color { Tokens.marked }
    static var code: Color { Tokens.code }
    static var ok: Color { Tokens.ok }
    static var danger: Color { Tokens.danger }
}
