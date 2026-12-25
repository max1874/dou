import SwiftUI

/// Dou at work: three blue dots rising and brightening in turn, sized by the text.
/// Core Animation moves them, so the app does nothing per frame: a SwiftUI timeline here redrew the whole window at the
/// display's 120 Hz and held a core for as long as a task ran (Max, 2026-12-15: Dou at 94% CPU during a 3-minute task).
struct Typing: View {
    @Environment(\.textScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ScaledMetric private var dot: CGFloat

    init(dot: CGFloat = 5, relativeTo style: Font.TextStyle = .body) { _dot = ScaledMetric(wrappedValue: dot, relativeTo: style) }

    var body: some View {
        let dot = dot * scale, gap = dot * 0.8, lift = reduced ? 0 : dot * 0.4
        TypingDots(dot: dot, gap: gap, lift: lift)
            .frame(width: dot * 3 + gap * 2, height: dot + lift)
            .accessibilityLabel("Dou 在做")
    }
}

/// The dots as layers, each repeating a 1.2 s rise and fall that lags the one before by 0.18 of a turn.
private struct TypingDots {
    let dot, gap, lift: CGFloat

    @MainActor func update(_ view: TypingDotsView, in environment: EnvironmentValues) {
        view.show(dot: dot, gap: gap, lift: lift, ink: Tokens.accent.resolve(in: environment).cgColor)
    }
}

#if os(macOS)
extension TypingDots: NSViewRepresentable {
    func makeNSView(context: Context) -> TypingDotsView { TypingDotsView() }
    func updateNSView(_ view: TypingDotsView, context: Context) { update(view, in: context.environment) }
}
#else
extension TypingDots: UIViewRepresentable {
    func makeUIView(context: Context) -> TypingDotsView { TypingDotsView() }
    func updateUIView(_ view: TypingDotsView, context: Context) { update(view, in: context.environment) }
}
#endif

private final class TypingDotsView: PlatformView {
    private let dots = (0..<3).map { _ in CALayer() }
    private var shape: [CGFloat] = []

    init() {
        super.init(frame: .zero)
        #if os(macOS)
        wantsLayer = true
        dots.forEach { layer?.addSublayer($0) }
        #else
        isUserInteractionEnabled = false
        dots.forEach { layer.addSublayer($0) }
        #endif
    }

    required init?(coder: NSCoder) { nil }

    #if os(macOS)
    override var isFlipped: Bool { true }
    #endif

    func show(dot: CGFloat, gap: CGFloat, lift: CGFloat, ink: CGColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        dots.forEach { $0.backgroundColor = ink }
        guard shape != [dot, gap, lift] else { return }
        shape = [dot, gap, lift]
        for (index, layer) in dots.enumerated() {
            layer.frame = CGRect(x: CGFloat(index) * (dot + gap), y: lift, width: dot, height: dot)
            layer.cornerRadius = dot / 2
            layer.opacity = 0.3
            let brighten = CABasicAnimation(keyPath: "opacity")
            brighten.toValue = 1
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.toValue = -lift
            let turn = CAAnimationGroup()
            turn.animations = [brighten, rise]
            turn.duration = 0.6
            turn.autoreverses = true
            turn.repeatCount = .infinity
            turn.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            turn.timeOffset = 1.2 - Double(index) * 0.18 * 1.2
            // Kept when an iPhone app goes to the background, which otherwise strips running animations for good.
            turn.isRemovedOnCompletion = false
            layer.add(turn, forKey: "typing")
        }
    }
}
