import SwiftUI

/// Dou's own icons. The system's symbols serve every app, which is why they say nothing about this one (Max, 2026-12-02:
/// "系统图标是给所有 app 通用的 所以才无聊；这也是我们 app 的设计规范的一部分"). One hand draws them all, after the set Max pointed
/// at on 2026-12-03 (grok.com/product/build): a 24-unit grid filled almost to its edge, a thing drawn as a soft body in
/// one 2-unit line, and whatever sits inside it solid.
public struct Icon: View {
    public enum Kind: Sendable { case talk, clock, search, settings }

    private let kind: Kind
    private let size: CGFloat

    public init(_ kind: Kind, size: CGFloat = 22) {
        (self.kind, self.size) = (kind, size)
    }

    public var body: some View {
        // Every part is a stroke, the solid ones a thick round-ended one: an iPhone's glass bar dims a filled shape.
        let unit = size / 24
        ZStack {
            Lines(kind: kind).stroke(style: StrokeStyle(lineWidth: 2 * unit, lineCap: .butt, lineJoin: .miter))
            Solids(kind: kind, dots: false).stroke(style: StrokeStyle(lineWidth: 2.3 * unit, lineCap: .round))
            Solids(kind: kind, dots: true).stroke(style: StrokeStyle(lineWidth: 3.2 * unit, lineCap: .round))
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
private let soft = Path(roundedRect: CGRect(x: 3.5, y: 3.5, width: 17, height: 17), cornerRadius: 6.5, style: .continuous)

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
            path.addPath(soft)
            // The hands as one elbow, the hour pointing at three.
            path.move(to: point(12, 7.5))
            path.addLine(to: point(12, 13))
            path.addLine(to: point(16.5, 13))
        case .search:
            path.addEllipse(in: CGRect(x: 2.75, y: 2.75, width: 16, height: 16))
            path.move(to: point(16.4, 16.4))
            path.addLine(to: point(21.5, 21.5))
        case .settings:
            path.addPath(soft)
        }
        return scaled(path, to: rect)
    }
}

/// The solid parts as centre lines: bars and eyes, or (`dots`) the round ones, each a point.
private struct Solids: Shape {
    let kind: Icon.Kind
    let dots: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        func line(_ x: CGFloat, _ y: CGFloat, _ toX: CGFloat, _ toY: CGFloat) {
            path.move(to: point(x, y))
            path.addLine(to: point(toX, toY))
        }
        switch (kind, dots) {
        case (.talk, false):
            line(9.25, 9.5, 9.25, 11.5)
            line(14.75, 9.5, 14.75, 11.5)
        case (.settings, false):
            // Two switches set opposite ways.
            line(12.75, 9.25, 16, 9.25)
            line(8, 14.75, 11.25, 14.75)
        case (.settings, true):
            line(9, 9.25, 9.01, 9.25)
            line(15, 14.75, 15.01, 14.75)
        default:
            break
        }
        return scaled(path, to: rect)
    }
}
