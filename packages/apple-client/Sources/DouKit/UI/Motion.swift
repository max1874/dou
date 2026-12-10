import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Dou's motion: six kinds, named for what changes. Springs never bounce; Reduce Motion turns movement into a short fade.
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
    /// A selection moving to another option.
    case slide

    @MainActor public var animation: Animation {
        switch self {
        case .press: .easeOut(duration: Tokens.Duration.press)
        case .swap: .smooth(duration: Tokens.Duration.swap)
        case .presence: Self.reduced ? .easeOut(duration: 0.12) : .smooth(duration: Tokens.Duration.presence)
        case .expand: Self.reduced ? .easeOut(duration: 0.12) : .smooth(duration: Tokens.Duration.expand)
        case .panel: Self.reduced ? .easeOut(duration: 0.12) : .smooth(duration: Tokens.Duration.panel)
        case .slide: Self.reduced ? .easeOut(duration: 0.12) : .smooth(duration: Tokens.Duration.slide)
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

    /// A dot breathing while a background task works; the conversation's own loop is the typing dots.
    func breathing() -> some View { modifier(Breathing()) }
}

public extension AnyTransition {
    /// What a fold reveals: it fades in a little under its header.
    @MainActor static var reveal: AnyTransition {
        Motion.reduced ? .opacity : .opacity.combined(with: .offset(y: -4))
    }
}

private struct Breathing: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(reduced ? 0.75 : dim ? 0.3 : 0.9)
            .onAppear {
                guard !reduced else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

/// The highlighter: a soft band behind each line of a quoted note line. The one colour in the conversation.
public struct Marker: TextRenderer {
    public init() {}

    public func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            let band = line.typographicBounds.rect.insetBy(dx: -3, dy: 1)
            context.fill(Path(roundedRect: band, cornerRadius: 3), with: .color(Tokens.marked))
            context.draw(line)
        }
    }
}
