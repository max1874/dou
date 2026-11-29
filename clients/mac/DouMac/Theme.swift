import AppKit
import DouKit
import SwiftUI

/// Dou's colours (`DESIGN.md`, "大刀阔斧"): neutral greys as Grok Bot and Muse use them, one grey for secondary text, a bubble
/// for each side, and one mark: the highlighter over a line quoted from the notes. Nothing else carries colour except the
/// states that need it.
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

    // Surfaces
    static let surface = pair(0xffffff, 0x161616)
    static let sidePanel = pair(0xf6f6f7, 0x1c1c1c)
    static let card = pair(0xf9f9fa, 0x1f1f1f)
    static let frameBg = pair(0x1d1d1f, 0xffffff, lightAlpha: 0.05, darkAlpha: 0.06)
    static let selected = pair(0x1d1d1f, 0xffffff, lightAlpha: 0.085, darkAlpha: 0.10)
    /// Dou's side of the conversation.
    static let bubble = pair(0xf0f0f2, 0x262626)
    /// Max's side.
    static let mine = pair(0xe3e3e8, 0x3a3a3c)
    static let composer = pair(0xffffff, 0x1f1f1f)
    static let field = pair(0xffffff, 0x1f1f1f)

    // Text
    static let ink = pair(0x1d1d1f, 0xf2f2f2)
    static let onInk = pair(0xfafafa, 0x1d1d1f)
    static let sub = pair(0x6e6e73, 0x9b9b9b)
    static let faint = pair(0x6e6e73, 0x9b9b9b)

    // Hairlines
    static let line = pair(0x1c1b1a, 0xffffff, lightAlpha: 0.09, darkAlpha: 0.08)
    static let inputLine = pair(0x1c1b1a, 0xffffff, lightAlpha: 0.14, darkAlpha: 0.14)

    // The highlighter, at rest and under the pointer
    static let marked = pair(0xffefa6, 0x524417)
    static let markedHover = pair(0xffe57a, 0x66551c)

    // States
    static let ok = pair(0x2f9e6b, 0x4cc38a)
    static let okFg = pair(0x1f7a50, 0x4cc38a)
    static let danger = pair(0xd4483a, 0xf0776a)
    static let dangerFg = pair(0xb93a2c, 0xf0776a)
    static let warning = pair(0xf59e0b, 0xfbbf24)
    static let warningFg = pair(0xb45309, 0xfbbf24)
    static let info = pair(0x3b82f6, 0x60a5fa)
}

extension ShapeStyle where Self == Color {
    static var surface: Color { CossPalette.surface }
    static var sidePanel: Color { CossPalette.sidePanel }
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

/// The 52-point bar at the top of the inspector, which also drags the window.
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
