import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
public typealias PlatformImage = NSImage
typealias PlatformView = NSView
#else
import UIKit
public typealias PlatformImage = UIImage
typealias PlatformView = UIView
#endif

// The look in one place: one ink on one paper, a quiet field, Max's words in the reverse of the page, one blue. `Tokens`
// holds the colours; everything lighter is that ink thinned.

public extension Tokens {
    static let soft = ink.opacity(0.57)
    static let faint = ink.opacity(0.42)
    static let line = ink.opacity(0.1)
}

public extension View {
    /// Dou's ink for everything inside, with its two lighter shades as `.secondary` and `.tertiary`. A sheet or another
    /// window starts over from the system's colours, so each needs its own.
    func inked() -> some View {
        foregroundStyle(Tokens.ink, Tokens.soft, Tokens.faint).tint(Tokens.ink)
    }
}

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

/// A size outside the roles, for a title or a clock, which still grows with the reader's own text size.
private struct Sized: ViewModifier {
    #if os(macOS)
    @Environment(\.textScale) private var scale
    let size: CGFloat
    #else
    @ScaledMetric private var size: CGFloat
    #endif
    let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight) {
        #if os(macOS)
        self.size = size
        #else
        _size = ScaledMetric(wrappedValue: size, relativeTo: size > 40 ? .largeTitle : .body)
        #endif
        self.weight = weight
    }

    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: size * scale, weight: weight))
        #else
        content.font(.system(size: size, weight: weight))
        #endif
    }
}

public extension View {
    func sized(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View { modifier(Sized(size: size, weight: weight)) }

    /// A page's words within its margins: the iPhone's page under its bar, the Mac's side panel under the window's.
    func pageMargins() -> some View {
        #if os(macOS)
        padding(.horizontal, 34).padding(.top, 12).padding(.bottom, 30)
        #else
        padding(.horizontal, 28).padding(.top, 14).padding(.bottom, 40).readingColumn()
        #endif
    }
}

#if os(macOS)
extension NSPasteboard.PasteboardType {
    static let gif = Self(UTType.gif.identifier)
}
#endif

public enum Pasteboard {
    @MainActor public static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    #if os(macOS)
    /// A GIF goes as itself and as a file, which is how chat apps and Finder take one that moves.
    @MainActor @discardableResult public static func copy(_ photos: [ConversationPhoto]) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.writeObjects(photos.map { photo -> NSPasteboardWriting in
            guard photo.moves else { return photo.image }
            let item = NSPasteboardItem()
            item.setData(photo.data, forType: .gif)
            let file = FileManager.default.temporaryDirectory.appending(path: "图片 \(photo.name.prefix(8)).gif")
            if (try? photo.data.write(to: file)) != nil { item.setString(file.absoluteString, forType: .fileURL) }
            return item
        })
    }
    #else
    @MainActor public static func copy(_ photo: ConversationPhoto) {
        UIPasteboard.general.setData(photo.data, forPasteboardType: (photo.moves ? UTType.gif : .jpeg).identifier)
    }
    #endif
}

/// Dou's own mark, from each app's `Logo` asset.
public struct Face: View {
    let size: CGFloat

    public init(size: CGFloat) { self.size = size }

    public var body: some View {
        Image("Logo")
            .resizable()
            .scaledToFill()
            .scaleEffect(1.12)
            .frame(width: size, height: size)
            .background(.white)
            .clipShape(.circle)
            .overlay(Circle().strokeBorder(Tokens.line, lineWidth: 0.5))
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
