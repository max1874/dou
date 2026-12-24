import SwiftUI
#if os(macOS)
import AppKit
public typealias PlatformImage = NSImage
typealias PlatformView = NSView
#else
import UIKit
public typealias PlatformImage = UIImage
typealias PlatformView = UIView
#endif

// The look in one place. Text and backgrounds are the system's semantic colours, so dark mode, contrast settings and
// materials follow the platform; `Tokens` holds only what is Dou's own.

public extension Color {
    init(light: UInt32, dark: UInt32) {
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .hex(dark) : .hex(light) })
        #else
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .hex(dark) : .hex(light) })
        #endif
    }
}

#if os(macOS)
private extension NSColor {
    static func hex(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16 & 0xff) / 255, green: CGFloat(value >> 8 & 0xff) / 255, blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }
}
#else
private extension UIColor {
    static func hex(_ value: UInt32) -> UIColor {
        UIColor(red: CGFloat(value >> 16 & 0xff) / 255, green: CGFloat(value >> 8 & 0xff) / 255, blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }
}
#endif

public extension Image {
    init(platformImage: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platformImage)
        #else
        self.init(uiImage: platformImage)
        #endif
    }
}

/// The few sizes of text Dou uses. The iPhone takes the system's text styles, so Dynamic Type applies; the Mac has no such
/// setting, so its sizes follow the window's own scale (⌘+ and ⌘-).
public enum TextRole: Sendable {
    case title, headline, body, callout, footnote, caption

    #if os(macOS)
    var size: CGFloat {
        switch self {
        case .title: 20
        case .headline, .body: 15
        case .callout: 14
        case .footnote: 13
        case .caption: 12
        }
    }
    #else
    var style: Font.TextStyle {
        switch self {
        case .title: .title3
        case .headline: .headline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption
        }
    }
    #endif

    func font(scale: CGFloat, weight: Font.Weight?, design: Font.Design) -> Font {
        let weight = weight ?? (self == .title || self == .headline ? .semibold : .regular)
        #if os(macOS)
        return .system(size: (size * scale * 2).rounded() / 2, weight: weight, design: design)
        #else
        return .system(style, design: design, weight: weight)
        #endif
    }
}

public extension EnvironmentValues {
    /// The Mac window's text scale.
    @Entry var textScale: CGFloat = 1
}

private struct RoleFont: ViewModifier {
    @Environment(\.textScale) private var scale
    let role: TextRole
    let weight: Font.Weight?
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(role.font(scale: scale, weight: weight, design: design))
    }
}

public extension View {
    func text(_ role: TextRole, weight: Font.Weight? = nil, design: Font.Design = .default) -> some View {
        modifier(RoleFont(role: role, weight: weight, design: design))
    }
}

public enum Pasteboard {
    @MainActor public static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// Dou's face: the line-art portrait on white in a circle, with a dot where his state shows.
public struct Face: View {
    let size: CGFloat
    var online: Bool?

    public init(size: CGFloat, online: Bool? = nil) {
        self.size = size
        self.online = online
    }

    public var body: some View {
        Image("Logo")
            .resizable()
            .scaledToFill()
            .scaleEffect(1.12)
            .frame(width: size, height: size)
            .background(.white)
            .clipShape(.circle)
            .overlay(Circle().strokeBorder(.separator, lineWidth: 0.5))
            .overlay(alignment: .bottomTrailing) {
                if let online {
                    Circle()
                        .fill(online ? AnyShapeStyle(Tokens.ok) : AnyShapeStyle(Tokens.danger))
                        .strokeBorder(.background, lineWidth: 2)
                        .frame(width: max(size * 0.3, 11), height: max(size * 0.3, 11))
                        .offset(x: 1, y: 1)
                }
            }
            .accessibilityHidden(true)
    }
}

/// Lays chips and thumbnails out in rows, wrapping where the width ends.
public struct Flow: Layout {
    var spacing: CGFloat
    var rowSpacing: CGFloat

    public init(spacing: CGFloat = 8, rowSpacing: CGFloat? = nil) { self.spacing = spacing; self.rowSpacing = rowSpacing ?? spacing }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = place(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: rows.map(\.maxX).max() ?? 0, height: rows.map(\.maxY).max() ?? 0)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, place(subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var origin = CGPoint.zero
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + rowHeight + rowSpacing)
                rowHeight = 0
            }
            frames.append(CGRect(origin: origin, size: size))
            origin.x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return frames
    }
}
