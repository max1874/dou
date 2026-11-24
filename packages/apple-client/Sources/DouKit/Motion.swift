import SwiftUI
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// Dou's one motion language (`DESIGN.md`, "Motion"): every animated state change names the kind of change it is, so the
/// same kind moves the same way on every screen. Springs never bounce, so a change that is interrupted carries on from where
/// it is. With Reduce Motion on, anything that travels becomes a short fade.
public enum Motion: Sendable {
    /// Hover, press and enabled: colour and opacity only, fast enough for things done again and again.
    case press
    /// Something replaced where it stands: an icon, a word, a number, a status.
    case swap
    /// A small part arriving or leaving: the status line, an error, a loaded image.
    case presence
    /// A fold opening or closing and pushing what is below it.
    case expand
    /// A pane sliding in or out at the window's edge.
    case panel
    /// A selection moving to another option.
    case slide

    public var duration: TimeInterval {
        let duration = switch self {
        case .press: 0.12
        case .swap: 0.18
        case .presence: 0.24
        case .expand: 0.26
        case .panel: 0.3
        case .slide: 0.22
        }
        return duration * Self.slow
    }

    #if DEBUG
    /// `DOU_MOTION_SLOW=10` slows every motion down tenfold, so a development capture can photograph it midway.
    private static let slow = Double(ProcessInfo.processInfo.environment["DOU_MOTION_SLOW"] ?? "") ?? 1
    #else
    private static let slow = 1.0
    #endif

    public func animation(reduced: Bool) -> Animation {
        switch self {
        case .press: .easeOut(duration: duration)
        case .swap: .spring(duration: duration, bounce: 0)
        case .presence, .expand, .panel, .slide: reduced ? Self.fade : .spring(duration: duration, bounce: 0)
        }
    }

    @MainActor public var animation: Animation { animation(reduced: Self.reduced) }

    private static let fade = Animation.easeOut(duration: 0.12 * slow)

    /// For code outside a view, which cannot read the environment.
    @MainActor public static var reduced: Bool {
        #if canImport(AppKit)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        UIAccessibility.isReduceMotionEnabled
        #endif
    }
}

@MainActor public func withMotion<Result>(_ motion: Motion, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(motion.animation, body)
}

public extension AnyTransition {
    /// A small part arriving from the side it belongs to (the status line rises from the composer), or only fading when
    /// motion is reduced.
    @MainActor static func presence(from edge: VerticalEdge) -> AnyTransition {
        Motion.reduced ? .opacity : .opacity.combined(with: .offset(y: edge == .bottom ? 6 : -6))
    }

    /// What a fold reveals: it fades in just under its header while the fold's height opens.
    @MainActor static var reveal: AnyTransition {
        Motion.reduced ? .opacity : .opacity.combined(with: .offset(y: -4))
    }

    /// A pane coming in from the window's edge and going back there, or only fading when motion is reduced. Animate it from
    /// a container that is always there, so the layout around it settles at once instead of being animated frame by frame.
    @MainActor static func panel(from edge: Edge) -> AnyTransition {
        Motion.reduced ? .opacity : .move(edge: edge)
    }
}

public extension View {
    /// Animates this view's changes of `value` as `motion`, honouring Reduce Motion.
    func motion(_ motion: Motion, value: some Equatable) -> some View {
        modifier(MotionModifier(motion: motion, value: value))
    }

    /// The one looping animation in Dou: a dot breathing while Dou works. It stands still when motion is reduced.
    func breathing() -> some View { modifier(Breathing()) }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduced
    let motion: Motion
    let value: Value

    func body(content: Content) -> some View {
        content.animation(motion.animation(reduced: reduced), value: value)
    }
}

private struct Breathing: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(reduced ? 0.75 : (dim ? 0.3 : 0.9))
            .animation(reduced ? nil : .easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: dim)
            .onAppear { dim = true }
    }
}
