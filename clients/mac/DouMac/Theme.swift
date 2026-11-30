import AppKit
import DouKit
import SwiftUI

/// Dou's colours, copied from Grok Bot's window as xAI's design article draws it (`DESIGN.md`, 2026-11-30; the measured
/// tokens are `~/AI/Artifacts/Dou/UI/v14-像素复刻/Reference/grokbot-window-spec.json`): a near-white panel, a greyer
/// sidebar, ink at four strengths, a black bubble for Max and a grey one for Dou. The highlighter over a quoted line and the
/// states are Dou's own. Dark is the same scale turned over.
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

    // Surfaces: --fig-panel, --fig-sidebar, --fig-card
    static let surface = pair(0xfcfcfc, 0x161616)
    static let sidebar = pair(0xf7f7f7, 0x1c1c1c)
    static let sidePanel = surface
    static let card = pair(0xeeeeee, 0x262626)
    /// A field or a quiet button: rgba(119, 119, 119, .09); a selected row: .17.
    static let frameBg = pair(0x777777, 0xffffff, lightAlpha: 0.09, darkAlpha: 0.07)
    static let selected = pair(0x777777, 0xffffff, lightAlpha: 0.17, darkAlpha: 0.12)
    /// Dou's side of the conversation: --fig-bubble-bot.
    static let bubble = card
    /// Max's side: --fig-bubble-user, with --fig-on-bubble on it.
    static let mine = pair(0x070707, 0xf2f2f2)
    static let onMine = pair(0xfcfcfc, 0x141414)
    static let composer = surface
    static let field = surface

    // Text: --fig-ink and its 60 and 40 per cent
    static let ink = pair(0x141414, 0xf2f2f2)
    static let onInk = pair(0xffffff, 0x141414)
    static let sub = pair(0x141414, 0xf2f2f2, lightAlpha: 0.6, darkAlpha: 0.6)
    static let faint = pair(0x141414, 0xf2f2f2, lightAlpha: 0.4, darkAlpha: 0.4)
    /// A status in a pill: --fig-neutral-text.
    static let neutral = pair(0x3d3d3d, 0xc2c2c2)

    // Hairlines: --fig-ink-10 between and around things, --fig-ink-15 for the inspector's edge and inner cards
    static let line = pair(0x141414, 0xffffff, lightAlpha: 0.1, darkAlpha: 0.1)
    static let inputLine = pair(0x141414, 0xffffff, lightAlpha: 0.15, darkAlpha: 0.15)

    // The highlighter, at rest and under the pointer
    static let marked = pair(0xffefa6, 0x524417)
    static let markedHover = pair(0xffe57a, 0x66551c)

    // States
    static let ok = pair(0x009957, 0x4cc38a)
    static let okFg = pair(0x009957, 0x4cc38a)
    static let danger = pair(0xd4483a, 0xf0776a)
    static let dangerFg = pair(0xb93a2c, 0xf0776a)
    static let warning = pair(0xf59e0b, 0xfbbf24)
    static let warningFg = pair(0xb45309, 0xfbbf24)
    static let info = pair(0x3b82f6, 0x60a5fa)
}

extension ShapeStyle where Self == Color {
    static var surface: Color { CossPalette.surface }
    static var sidePanel: Color { CossPalette.sidePanel }
    static var sidebar: Color { CossPalette.sidebar }
    static var onMine: Color { CossPalette.onMine }
    static var neutral: Color { CossPalette.neutral }
    static var line: Color { CossPalette.line }
    static var inputLine: Color { CossPalette.inputLine }
    static var frameBg: Color { CossPalette.frameBg }
    static var ink: Color { CossPalette.ink }
    static var onInk: Color { CossPalette.onInk }
    static var sub: Color { CossPalette.sub }
    static var faint: Color { CossPalette.faint }
    static var bubble: Color { CossPalette.bubble }
    static var mine: Color { CossPalette.mine }
    static var composer: Color { CossPalette.composer }
    static var selected: Color { CossPalette.selected }
    static var card: Color { CossPalette.card }
    static var field: Color { CossPalette.field }
    static var marked: Color { CossPalette.marked }
    static var markedHover: Color { CossPalette.markedHover }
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
                        .padding(1.5)
                        .background(.surface, in: .circle)
                        // On the small face in the bar the dot keeps a size that still reads.
                        .frame(width: max(size * 0.28, 10), height: max(size * 0.28, 10))
                        .offset(x: 2, y: 2)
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

/// A page's name at the head of its column, a quiet detail after it, and room for one control at the far end.
struct PageTitle<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).douFont(22, weight: .semibold)
            if let detail {
                Text(detail).douFont(13).foregroundStyle(.faint).monospacedDigit().contentTransition(.numericText())
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

extension PageTitle where Trailing == EmptyView {
    init(title: String, detail: String? = nil) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}

/// The 44-point bar at the top of a column, which also drags the window.
struct Bar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) { content }
            .padding(.horizontal, 14)
            .frame(height: 44)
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
