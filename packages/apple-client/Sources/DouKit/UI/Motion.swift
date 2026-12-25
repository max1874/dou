import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Dou's motion: five kinds, named for what changes. Springs never bounce; Reduce Motion turns movement into a short fade.
public enum Motion: Sendable {
    /// Hover, press, enabled.
    case press
    /// An icon, word or number replaced in place.
    case swap
    /// A line, an error or a loaded picture arriving or leaving.
    case presence
    /// A fold opening and pushing what is below.
    case expand
    /// A pane at the window's edge.
    case panel

    @MainActor public var animation: Animation {
        switch self {
        case .press: .easeOut(duration: Tokens.Duration.press)
        case .swap: .smooth(duration: Tokens.Duration.swap)
        case .presence: Self.reduced ? .easeOut(duration: 0.12) : .smooth(duration: Tokens.Duration.presence)
        case .expand: Self.reduced ? .easeOut(duration: 0.12) : .smooth(duration: Tokens.Duration.expand)
        case .panel: Self.reduced ? .easeOut(duration: 0.12) : .smooth(duration: Tokens.Duration.panel)
        }
    }

    @MainActor static var reduced: Bool {
        #if os(macOS)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        UIAccessibility.isReduceMotionEnabled
        #endif
    }
}

@MainActor public func withMotion<Result>(_ motion: Motion, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(motion.animation, body)
}

public extension View {
    func motion(_ motion: Motion, value: some Equatable) -> some View {
        animation(motion.animation, value: value)
    }
}

public extension AnyTransition {
    /// What a fold reveals: it fades in a little under its header.
    @MainActor static var reveal: AnyTransition {
        Motion.reduced ? .opacity : .opacity.combined(with: .offset(y: -4))
    }
}

/// The highlighter: a soft band behind each line of a quoted note line, and behind each word a search found, which on Max's
/// own bubble is the blue itself.
public struct Marker: TextRenderer {
    private let color: Color

    public init(_ color: Color = Tokens.marked) { self.color = color }

    public func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            context.fill(Path(roundedRect: line.typographicBounds.rect.insetBy(dx: -3, dy: 0), cornerRadius: 3), with: .color(color))
            context.draw(line)
        }
    }
}
