import SwiftUI

/// Dou's own icons. The system's symbols serve every app, which is why they say nothing about this one (Max, 2026-12-02:
/// "系统图标是给所有 app 通用的 所以才无聊；这也是我们 app 的设计规范的一部分"). One hand draws them all, after the set Max pointed
/// at on 2026-12-03 (grok.com/product/build): a 24-unit grid filled almost to its edge, one 2-unit line that ends square
/// and turns sharp, a soft outline where a thing has a body, and whatever sits inside or on it solid.
public struct Icon: View {
    public enum Kind: Sendable { case talk, clock, search, settings }

    private let kind: Kind
    private let size: CGFloat

    public init(_ kind: Kind, size: CGFloat = 22) {
        (self.kind, self.size) = (kind, size)
    }

    public var body: some View {
        ZStack {
            Lines(kind: kind).stroke(style: StrokeStyle(lineWidth: size / 12, lineCap: .butt, lineJoin: .miter))
            Solids(kind: kind).fill()
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

private func scaled(_ path: Path, to rect: CGRect) -> Path {
    path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
}

private struct Lines: Shape {
    let kind: Icon.Kind

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch kind {
        case .talk:
            path.move(to: point(14, 17))
            path.addLine(to: point(16, 17))
            path.addArc(tangent1End: point(20.5, 17), tangent2End: point(20.5, 12.5), radius: 4.5)
            path.addLine(to: point(20.5, 8))
            path.addArc(tangent1End: point(20.5, 3.5), tangent2End: point(16, 3.5), radius: 4.5)
            path.addLine(to: point(8, 3.5))
            path.addArc(tangent1End: point(3.5, 3.5), tangent2End: point(3.5, 8), radius: 4.5)
            path.addLine(to: point(3.5, 12.5))
            path.addArc(tangent1End: point(3.5, 17), tangent2End: point(8, 17), radius: 4.5)
            path.addLine(to: point(11, 20))
            path.closeSubpath()
        case .clock:
            path.addEllipse(in: CGRect(x: 3.5, y: 3.5, width: 17, height: 17))
            path.move(to: point(12, 7.5))
            path.addLine(to: point(12, 13))
            path.addLine(to: point(16, 13))
        case .search:
            path.addEllipse(in: CGRect(x: 2.75, y: 2.75, width: 16, height: 16))
            path.move(to: point(16.4, 16.4))
            path.addLine(to: point(21.5, 21.5))
        case .settings:
            for y in [7.5, 16.5] {
                path.move(to: point(3, y))
                path.addLine(to: point(21, y))
            }
        }
        return scaled(path, to: rect)
    }
}

private struct Solids: Shape {
    let kind: Icon.Kind

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if kind == .settings {
            path.addEllipse(in: CGRect(x: 5.5, y: 4.25, width: 6.5, height: 6.5))
            path.addEllipse(in: CGRect(x: 12, y: 13.25, width: 6.5, height: 6.5))
        }
        return scaled(path, to: rect)
    }
}
