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

/// A body's outline: a square with large soft corners, drawn on the line's centre.
private func soft(_ rect: CGRect, radius: CGFloat = 5.5) -> Path {
    Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
}

private func block(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: min(width, height) / 2)
}

private struct Lines: Shape {
    let kind: Icon.Kind

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch kind {
        case .talk:
            // A bubble with its tail at the foot; the eyes inside are in Solids: someone is there to talk to.
            path.move(to: point(14, 17.5))
            path.addLine(to: point(15, 17.5))
            path.addArc(tangent1End: point(20.5, 17.5), tangent2End: point(20.5, 12), radius: 5.5)
            path.addLine(to: point(20.5, 9))
            path.addArc(tangent1End: point(20.5, 3.5), tangent2End: point(15, 3.5), radius: 5.5)
            path.addLine(to: point(9, 3.5))
            path.addArc(tangent1End: point(3.5, 3.5), tangent2End: point(3.5, 9), radius: 5.5)
            path.addLine(to: point(3.5, 12))
            path.addArc(tangent1End: point(3.5, 17.5), tangent2End: point(9, 17.5), radius: 5.5)
            path.addLine(to: point(11.5, 20.5))
            path.closeSubpath()
        case .clock:
            path.addPath(soft(CGRect(x: 3.5, y: 3.5, width: 17, height: 17), radius: 6.5))
        case .search:
            path.addEllipse(in: CGRect(x: 2.75, y: 2.75, width: 16, height: 16))
            path.move(to: point(16.4, 16.4))
            path.addLine(to: point(21.5, 21.5))
        case .settings:
            path.addPath(soft(CGRect(x: 3.5, y: 3.5, width: 17, height: 17), radius: 6.5))
        }
        return scaled(path, to: rect)
    }
}

private struct Solids: Shape {
    let kind: Icon.Kind

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch kind {
        case .talk:
            path.addPath(block(8, 8.25, 2.5, 4.5))
            path.addPath(block(13.5, 8.25, 2.5, 4.5))
        case .clock:
            // The hands as one solid elbow, the hour pointing at three.
            path.addPath(Path(CGRect(x: 11, y: 7.5, width: 2.25, height: 6.5)))
            path.addPath(Path(CGRect(x: 11, y: 11.75, width: 5.5, height: 2.25)))
        case .search:
            break
        case .settings:
            // Two switches set opposite ways.
            path.addPath(block(7.5, 7.75, 3, 3))
            path.addPath(block(11.5, 8.25, 5.5, 2))
            path.addPath(block(7, 13.75, 5.5, 2))
            path.addPath(block(13.5, 13.25, 3, 3))
        }
        return scaled(path, to: rect)
    }
}
