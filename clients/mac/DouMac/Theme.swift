import AppKit
import SwiftUI

/// The colours of mockup v2 (`~/AI/Artifacts/Dou/UI/Mockups/dou-v2.html`), light and dark. Dark is dark grey, never black.
private enum Palette {
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }

    static let surface = pair(0xffffff, 0x212121)
    static let sidePanel = pair(0xf7f7f8, 0x181818)
    static let line = pair(0xe5e5e5, 0x383838)
    static let ink = pair(0x0d0d0d, 0xececec)
    static let onInk = pair(0xffffff, 0x0d0d0d)
    static let sub = pair(0x5d5d5d, 0xb4b4b4)
    static let faint = pair(0x8f8f8f, 0x8e8e8e)
    static let bubble = pair(0xf4f4f4, 0x2f2f2f)
    static let composer = pair(0xffffff, 0x303030)
    static let selected = pair(0xececee, 0x2e2e30)
    static let card = pair(0xf9f9f9, 0x2a2a2a)
    static let field = pair(0xffffff, 0x2a2a2a)
    static let marked = pair(0xfff1b8, 0x4a4020)
    static let ok = pair(0x34c759, 0x30d158)
}

extension ShapeStyle where Self == Color {
    /// The window and the composer.
    static var surface: Color { Palette.surface }
    static var sidePanel: Color { Palette.sidePanel }
    static var line: Color { Palette.line }
    /// Text and primary buttons.
    static var ink: Color { Palette.ink }
    static var onInk: Color { Palette.onInk }
    static var sub: Color { Palette.sub }
    static var faint: Color { Palette.faint }
    static var bubble: Color { Palette.bubble }
    static var composer: Color { Palette.composer }
    static var selected: Color { Palette.selected }
    static var card: Color { Palette.card }
    static var field: Color { Palette.field }
    /// A cited line in a note.
    static var marked: Color { Palette.marked }
    static var ok: Color { Palette.ok }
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
            .overlay(Circle().strokeBorder(.line))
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

/// A monochrome circular SF Symbol badge for a Topic (e.g. Mail), matching Dou's quiet ink palette in both light and dark.
struct TopicBadge: View {
    var icon: String
    var size: CGFloat

    var body: some View {
        Image(systemName: icon.isEmpty ? "folder" : icon)
            .font(.system(size: size * 0.44, weight: .medium))
            .foregroundStyle(.onInk)
            .frame(width: size, height: size)
            .background(.ink, in: .circle)
            .accessibilityHidden(true)
    }
}

/// The mockup's small capsule buttons: outlined, or filled with ink for the one to press.
struct PillButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        Pill(label: configuration.label, primary: primary, pressed: configuration.isPressed)
    }

    private struct Pill<Label: View>: View {
        @Environment(\.isEnabled) private var isEnabled
        let label: Label
        let primary: Bool
        let pressed: Bool

        var body: some View {
            label
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .foregroundStyle(primary ? .onInk : .ink)
                .background(primary ? .ink : .surface, in: .capsule)
                .overlay { if !primary { Capsule().strokeBorder(.line) } }
                .contentShape(.capsule)
                .opacity(pressed ? 0.6 : isEnabled ? 1 : 0.4)
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: Self { PillButtonStyle() }
    static var primaryPill: Self { PillButtonStyle(primary: true) }
}

/// The 56-point bar at the top of the conversation and the inspector, which also moves the window.
struct Bar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) { content }
            .padding(.horizontal, 20)
            .frame(height: 56)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
    }
}
