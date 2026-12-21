import SwiftUI

/// Dou's own icons. The system's symbols serve every app, which is why they say nothing about this one (Max, 2026-12-02:
/// "系统图标是给所有 app 通用的 所以才无聊；这也是我们 app 的设计规范的一部分"). They are drawn in `design/icons`, after the
/// measure of the set Max pointed at (Grok Build's): one round line 1.25 units of a 16-unit grid, sized like the text
/// beside it, plain shapes, and a filled twin for what is chosen or done. `scripts/tokens.ts` writes them out.
public struct Icon: View {
    private let kind: Kind
    private let size: CGFloat
    private let filled: Bool

    public init(_ kind: Kind, size: CGFloat = 16, filled: Bool = false) {
        (self.kind, self.size, self.filled) = (kind, size, filled)
    }

    public var body: some View {
        let drawing = Self.drawings[kind]!
        // The line thickens more slowly than the icon grows: 1.25 points at 16, 1.5 at 24, as the reference does.
        let weight = size <= 16 ? 1.25 * size / 16 : 1.25 + (size - 16) / 32
        let line = StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round)
        Group {
            if filled {
                // Bodies fill and cuts are taken out of them; an icon with nothing to fill draws its line heavier.
                ZStack {
                    Drawn(path: drawing.body).fill()
                    Drawn(path: drawing.body).stroke(style: line)
                    Drawn(path: drawing.line).stroke(style: drawing.body.isEmpty ? line.heavier : line)
                    Drawn(path: drawing.cut).stroke(style: line).blendMode(.destinationOut)
                }
                .compositingGroup()
            } else {
                Drawn(path: drawing.all).stroke(style: line)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// One icon's parts as paths on the 16-unit grid.
    struct Drawing {
        let body: Path, cut: Path, line: Path, all: Path

        init(body: String, cut: String, line: String) {
            (self.body, self.cut, self.line) = (Path(drawn: body), Path(drawn: cut), Path(drawn: line))
            all = Path(drawn: [body, cut, line].joined(separator: " "))
        }
    }
}

private extension StrokeStyle {
    var heavier: StrokeStyle {
        var style = self
        style.lineWidth *= 1.4
        return style
    }
}

private struct Drawn: Shape {
    let path: Path

    func path(in rect: CGRect) -> Path {
        path.applying(CGAffineTransform(scaleX: rect.width / 16, y: rect.height / 16))
    }
}

private extension Path {
    /// The generated paths' language: absolute M, L, C and Z, every token apart.
    init(drawn: String) {
        self.init()
        var tokens = drawn.split(separator: " ")[...]
        func point() -> CGPoint {
            let x = Double(tokens.popFirst()!)!, y = Double(tokens.popFirst()!)!
            return CGPoint(x: x, y: y)
        }
        while let command = tokens.popFirst() {
            switch command {
            case "M": move(to: point())
            case "L": addLine(to: point())
            case "C": let (a, b, end) = (point(), point(), point()); addCurve(to: end, control1: a, control2: b)
            default: closeSubpath()
            }
        }
    }
}

public extension Label where Title == Text, Icon == DouKit.Icon {
    /// A label with one of Dou's icons, sized for the footnote text it usually sits beside.
    @MainActor init(_ title: String, icon: DouKit.Icon.Kind, size: CGFloat = 13) {
        self.init { Text(title) } icon: { DouKit.Icon(icon, size: size) }
    }
}
