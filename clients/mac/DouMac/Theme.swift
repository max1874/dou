import AppKit
import DouKit
import SwiftUI

/// Restrained `coss.com/ui` semantic palette (coss.com/ui/docs/styling):
/// neutral ink (`#262626` / `#F5F5F5`), clean surfaces, and translucent alpha hairlines.
enum CossPalette {
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xff) / 255,
            green: CGFloat((value >> 8) & 0xff) / 255,
            blue: CGFloat(value & 0xff) / 255,
            alpha: alpha
        )
    }

    static func pair(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        dynamic(light: hex(light, alpha: lightAlpha), dark: hex(dark, alpha: darkAlpha))
    }

    // Core surfaces (`--background`, `--sidebar`, `--card`, `--muted`)
    static let surface = pair(0xffffff, 0x161616)
    static let sidePanel = pair(0xfafafa, 0x111111)
    static let card = pair(0xfbfbfb, 0x1c1c1c)
    static let frameBg = pair(0x000000, 0xffffff, lightAlpha: 0.04, darkAlpha: 0.045)
    static let selected = pair(0x000000, 0xffffff, lightAlpha: 0.055, darkAlpha: 0.075)
    static let bubble = pair(0x000000, 0xffffff, lightAlpha: 0.048, darkAlpha: 0.075)
    static let composer = pair(0xffffff, 0x1e1e1e)
    static let field = pair(0xffffff, 0x1c1c1c)

    // Foregrounds (`--foreground`, `--primary-foreground`, `--muted-foreground`)
    static let ink = pair(0x262626, 0xf2f2f2)
    static let onInk = pair(0xfafafa, 0x1e1e1e)
    static let sub = pair(0x666666, 0x949494)
    static let faint = pair(0x8e8e8e, 0x6c6c6c)

    // Translucent hairlines (`--border`, `--input`, `--sidebar-border`)
    static let line = pair(0x000000, 0xffffff, lightAlpha: 0.075, darkAlpha: 0.07)
    static let inputLine = pair(0x000000, 0xffffff, lightAlpha: 0.105, darkAlpha: 0.10)
    static let sidebarLine = pair(0x000000, 0xffffff, lightAlpha: 0.06, darkAlpha: 0.055)

    // Semantic status (`--success`, `--destructive`, `--warning`, `--info`)
    static let ok = pair(0x10b981, 0x34d399)
    static let okFg = pair(0x047857, 0x34d399)
    static let danger = pair(0xef4444, 0xf87171)
    static let dangerFg = pair(0xb91c1c, 0xf87171)
    static let warning = pair(0xf59e0b, 0xfbbf24)
    static let warningFg = pair(0xb45309, 0xfbbf24)
    static let info = pair(0x3b82f6, 0x60a5fa)
    static let marked = pair(0xfef3c7, 0x423615)
}

extension ShapeStyle where Self == Color {
    static var surface: Color { CossPalette.surface }
    static var sidePanel: Color { CossPalette.sidePanel }
    static var line: Color { CossPalette.line }
    static var inputLine: Color { CossPalette.inputLine }
    static var sidebarLine: Color { CossPalette.sidebarLine }
    static var frameBg: Color { CossPalette.frameBg }
    static var ink: Color { CossPalette.ink }
    static var onInk: Color { CossPalette.onInk }
    static var sub: Color { CossPalette.sub }
    static var faint: Color { CossPalette.faint }
    static var bubble: Color { CossPalette.bubble }
    static var composer: Color { CossPalette.composer }
    static var selected: Color { CossPalette.selected }
    static var card: Color { CossPalette.card }
    static var field: Color { CossPalette.field }
    static var marked: Color { CossPalette.marked }
    static var ok: Color { CossPalette.ok }
    static var okFg: Color { CossPalette.okFg }
    static var danger: Color { CossPalette.danger }
    static var dangerFg: Color { CossPalette.dangerFg }
    static var warning: Color { CossPalette.warning }
    static var warningFg: Color { CossPalette.warningFg }
    static var info: Color { CossPalette.info }
}

/// Dou's logo, the Feishu avatar: black line art on white in a circle, with an online dot where Dou's state shows.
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
            .overlay(Circle().strokeBorder(.line, lineWidth: 0.75))
            .overlay(alignment: .bottomTrailing) {
                if let online {
                    Circle()
                        .fill(online ? .ok : .faint)
                        .padding(2)
                        .background(.sidePanel, in: .circle)
                        .frame(width: size * 0.28, height: size * 0.28)
                        .offset(x: 1, y: 1)
                        .motion(.swap, value: online)
                }
            }
            .accessibilityHidden(true)
    }
}

/// A Topic's face (e.g. Mail): an ink line glyph on a white circle with a hairline, the same weight as Dou's line-art portrait.
struct TopicBadge: View {
    var icon: String
    var size: CGFloat

    var body: some View {
        Image(systemName: icon.isEmpty ? "folder" : icon)
            .contentTransition(.symbolEffect(.replace))
            .font(.system(size: size * 0.4, weight: .regular))
            .foregroundStyle(Color(nsColor: .black).opacity(0.82))
            .frame(width: size, height: size)
            .background(.white, in: .circle)
            .overlay(Circle().strokeBorder(.line, lineWidth: 0.75))
            .motion(.swap, value: icon)
            .accessibilityHidden(true)
    }
}

/// The 52-point bar at the top of the center pane and the inspector, which also drags the window.
struct Bar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) { content }
            .padding(.horizontal, 20)
            .frame(height: 52)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
    }
}

// MARK: - Window Text Scale (`⌘+` / `⌘-` / `⌘0`)

private struct DouScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1.0
}

extension EnvironmentValues {
    var douScale: CGFloat {
        get { self[DouScaleKey.self] }
        set { self[DouScaleKey.self] = newValue }
    }
}

private struct DouFontModifier: ViewModifier {
    @Environment(\.douScale) private var scale
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(.system(size: round(size * scale * 2) / 2, weight: weight, design: design))
    }
}

extension View {
    /// Applies a font size scaled by the user's `⌘+` / `⌘-` preference.
    func douFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(DouFontModifier(size: size, weight: weight, design: design))
    }
}
