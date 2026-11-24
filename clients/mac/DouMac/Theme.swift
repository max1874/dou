import AppKit
import SwiftUI

/// Exact `coss.com/ui` light & dark semantic tokens (coss.com/ui/docs/styling),
/// using neutral ink tones and translucent alpha borders for crisp depth on every surface.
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
    static let surface = pair(0xffffff, 0x141414)          // white / 95% neutral-950 + 5% white
    static let sidePanel = pair(0xfafafa, 0x101010)        // neutral-50 / 97% neutral-950 + 3% white
    static let card = pair(0xffffff, 0x191919)             // white / 98% bg + 2% white
    static let frameBg = pair(0x000000, 0xffffff, lightAlpha: 0.035, darkAlpha: 0.04)
    static let selected = pair(0x000000, 0xffffff, lightAlpha: 0.05, darkAlpha: 0.07)
    static let bubble = pair(0x000000, 0xffffff, lightAlpha: 0.045, darkAlpha: 0.065)
    static let composer = pair(0xffffff, 0x1b1b1b)
    static let field = pair(0xffffff, 0x191919)

    // Foregrounds (`--foreground`, `--primary-foreground`, `--muted-foreground`)
    static let ink = pair(0x262626, 0xf5f5f5)              // neutral-800 / neutral-100
    static let onInk = pair(0xfafafa, 0x262626)            // neutral-50 / neutral-800
    static let sub = pair(0x686868, 0x8f8f8f)              // coss muted-foreground
    static let faint = pair(0x8a8a8a, 0x6b6b6b)

    // Translucent crisp borders (`--border`, `--input`, `--sidebar-border`)
    static let line = pair(0x000000, 0xffffff, lightAlpha: 0.08, darkAlpha: 0.07)
    static let inputLine = pair(0x000000, 0xffffff, lightAlpha: 0.11, darkAlpha: 0.10)
    static let sidebarLine = pair(0x000000, 0xffffff, lightAlpha: 0.06, darkAlpha: 0.055)
    static let topHighlight = pair(0xffffff, 0xffffff, lightAlpha: 0.5, darkAlpha: 0.06)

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
            .overlay(Circle().strokeBorder(.inputLine, lineWidth: 0.75))
            .overlay(alignment: .bottomTrailing) {
                if let online {
                    Circle()
                        .fill(online ? .ok : .faint)
                        .padding(2)
                        .background(.sidePanel, in: .circle)
                        .frame(width: size * 0.28, height: size * 0.28)
                        .offset(x: 1, y: 1)
                }
            }
            .accessibilityHidden(true)
    }
}

/// A crisp monochrome rounded-square icon tile for a Topic (coss.com/ui aesthetic).
struct TopicBadge: View {
    var icon: String
    var size: CGFloat

    var body: some View {
        Image(systemName: icon.isEmpty ? "folder" : icon)
            .font(.system(size: size * 0.43, weight: .medium))
            .foregroundStyle(.ink)
            .frame(width: size, height: size)
            .background(.card, in: .rect(cornerRadius: size * 0.28))
            .overlay(RoundedRectangle(cornerRadius: size * 0.28).strokeBorder(.inputLine, lineWidth: 0.75))
            .shadow(color: .black.opacity(0.05), radius: 1.5, y: 1)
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
