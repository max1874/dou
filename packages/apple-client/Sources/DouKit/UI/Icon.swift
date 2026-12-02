import SwiftUI

/// Dou's own icons. The system's symbols serve every app, which is why they say nothing about this one (Max, 2026-12-02:
/// "系统图标是给所有 app 通用的 所以才无聊；这也是我们 app 的设计规范的一部分"). Every icon is drawn on one 24-unit grid with one
/// round-ended line, so any two of them sit together; the filled form is the same outline closed up.
public struct Icon: View {
    public enum Kind: Sendable { case talk, clock, search, settings }

    private let kind: Kind
    private let filled: Bool
    private let size: CGFloat

    public init(_ kind: Kind, filled: Bool = false, size: CGFloat = 22) {
        (self.kind, self.filled, self.size) = (kind, filled, size)
    }

    public var body: some View {
        let line = StrokeStyle(lineWidth: size / 12, lineCap: .round, lineJoin: .round)
        ZStack {
            switch (kind, filled) {
            case (.talk, true), (.clock, true):
                // Cut from one block of the foreground so the outline and its filling are a single tone.
                Rectangle().mask {
                    ZStack {
                        Outline(kind: kind).fill(.black)
                        Outline(kind: kind).stroke(.black, style: line)
                        if kind == .clock { Hands().stroke(.black, style: line).blendMode(.destinationOut) }
                    }
                    .frame(width: size, height: size)
                    .compositingGroup()
                }
            case (_, true):
                // Nothing to fill in a lens or a pair of sliders: the chosen form is the same line, heavier.
                Outline(kind: kind).stroke(style: StrokeStyle(lineWidth: size / 9, lineCap: .round, lineJoin: .round))
            case (_, false):
                Outline(kind: kind).stroke(style: line)
                if kind == .clock { Hands().stroke(style: line) }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

private struct Outline: Shape {
    let kind: Icon.Kind

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch kind {
        case .talk:
            path.move(to: point(12, 17.5))
            path.addLine(to: point(16, 17.5))
            path.addArc(tangent1End: point(21, 17.5), tangent2End: point(21, 12.5), radius: 5)
            path.addLine(to: point(21, 9))
            path.addArc(tangent1End: point(21, 4), tangent2End: point(16, 4), radius: 5)
            path.addLine(to: point(8, 4))
            path.addArc(tangent1End: point(3, 4), tangent2End: point(3, 9), radius: 5)
            path.addLine(to: point(3, 12.5))
            path.addArc(tangent1End: point(3, 17.5), tangent2End: point(7.5, 17.5), radius: 5)
            path.addLine(to: point(7.5, 21))
            path.closeSubpath()
        case .clock:
            path.addEllipse(in: CGRect(x: 3, y: 3, width: 18, height: 18))
        case .search:
            path.addEllipse(in: CGRect(x: 3.5, y: 3.5, width: 14, height: 14))
            path.move(to: point(15.6, 15.6))
            path.addLine(to: point(20.5, 20.5))
        case .settings:
            for (y, knob) in [(8.0, 6.0), (16.0, 12.4)] {
                path.move(to: point(3.5, y))
                path.addLine(to: point(knob, y))
                path.addEllipse(in: CGRect(x: knob, y: y - 2.8, width: 5.6, height: 5.6))
                path.move(to: point(knob + 5.6, y))
                path.addLine(to: point(20.5, y))
            }
        }
        return path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
    }
}

private struct Hands: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: point(12, 7.5))
        path.addLine(to: point(12, 12))
        path.addLine(to: point(15.2, 13.8))
        return path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
    }
}
