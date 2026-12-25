import SwiftUI

/// The official marks of the services Dou connects to, bare, at the size of the icons beside them.
public struct ServiceIcon: View {
    public enum Service: Sendable {
        case gmail, feishu
    }

    private let service: Service
    private let size: CGFloat

    public init(_ service: Service, size: CGFloat = 26) {
        self.service = service
        self.size = size
    }

    public var body: some View {
        Group {
            switch service {
            case .gmail: GmailGlyph()
            case .feishu: FeishuGlyph()
            }
        }
        // Each mark is drawn with a margin of 3 in 24, which hangs outside the row's edge.
        .frame(width: size * 24 / 18, height: size * 24 / 18)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct GmailGlyph: View {
    var body: some View {
        Canvas { context, size in
            let sx = size.width / 24
            let sy = size.height / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * sx, y: y * sy) }

            // Left blue vertical stem
            var left = Path()
            left.move(to: p(3, 7.5))
            left.addLine(to: p(3, 18))
            left.addQuadCurve(to: p(4.5, 19.5), control: p(3, 19.5))
            left.addLine(to: p(6.5, 19.5))
            left.addLine(to: p(6.5, 11.2))
            left.addLine(to: p(3, 8.6))
            left.closeSubpath()
            context.fill(left, with: .color(Color(red: 0.259, green: 0.522, blue: 0.957)))

            // Right green vertical stem
            var right = Path()
            right.move(to: p(21, 7.5))
            right.addLine(to: p(21, 18))
            right.addQuadCurve(to: p(19.5, 19.5), control: p(21, 19.5))
            right.addLine(to: p(17.5, 19.5))
            right.addLine(to: p(17.5, 11.2))
            right.addLine(to: p(21, 8.6))
            right.closeSubpath()
            context.fill(right, with: .color(Color(red: 0.204, green: 0.659, blue: 0.325)))

            // Right yellow top shoulder
            var yellow = Path()
            yellow.move(to: p(17.5, 11.2))
            yellow.addLine(to: p(17.5, 6.3))
            yellow.addQuadCurve(to: p(20.38, 4.86), control: p(18.8, 3.9))
            yellow.addLine(to: p(21, 5.33))
            yellow.addLine(to: p(21, 8.6))
            yellow.closeSubpath()
            context.fill(yellow, with: .color(Color(red: 0.984, green: 0.737, blue: 0.016)))

            // Left deep-red top shoulder
            var deepRed = Path()
            deepRed.move(to: p(6.5, 11.2))
            deepRed.addLine(to: p(6.5, 6.3))
            deepRed.addQuadCurve(to: p(3.62, 4.86), control: p(5.2, 3.9))
            deepRed.addLine(to: p(3, 5.33))
            deepRed.addLine(to: p(3, 8.6))
            deepRed.closeSubpath()
            context.fill(deepRed, with: .color(Color(red: 0.773, green: 0.133, blue: 0.122)))

            // Center red V
            var center = Path()
            center.move(to: p(6.5, 6.3))
            center.addLine(to: p(12, 10.4))
            center.addLine(to: p(17.5, 6.3))
            center.addLine(to: p(17.5, 11.2))
            center.addLine(to: p(12, 15.3))
            center.addLine(to: p(6.5, 11.2))
            center.closeSubpath()
            context.fill(center, with: .color(Color(red: 0.918, green: 0.263, blue: 0.208)))
        }
    }
}

private struct FeishuGlyph: View {
    var body: some View {
        Canvas { context, size in
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: (3 + x * 18 / 331) * size.width / 24, y: (3 + y * 18 / 331) * size.height / 24) }

            // The teal leaf behind, folded over at its top edge
            var teal = Path()
            teal.move(to: p(56, 34.5))
            teal.addLine(to: p(199, 34.5))
            teal.addCurve(to: p(213, 41), control1: p(205, 34.5), control2: p(209, 36.5))
            teal.addCurve(to: p(248, 114), control1: p(228, 60), control2: p(241, 86))
            teal.addCurve(to: p(202, 141), control1: p(230, 119), control2: p(215, 128))
            teal.addLine(to: p(171, 172))
            teal.addCurve(to: p(54.5, 39.5), control1: p(143, 120), control2: p(105, 75))
            teal.addCurve(to: p(56, 34.5), control1: p(52, 37.5), control2: p(53, 34.5))
            teal.closeSubpath()
            context.fill(teal, with: .color(Color(red: 0, green: 0.839, blue: 0.725)))

            // The blue body
            var blue = Path()
            blue.move(to: p(1, 114.5))
            blue.addCurve(to: p(6, 113), control1: p(1, 111.5), control2: p(4, 111))
            blue.addCurve(to: p(129.5, 202.5), control1: p(43, 150), control2: p(85, 181))
            blue.addLine(to: p(282, 201))
            blue.addCurve(to: p(115, 296), control1: p(252, 259), control2: p(189, 296))
            blue.addCurve(to: p(7, 263), control1: p(74, 296), control2: p(37, 284))
            blue.addCurve(to: p(1, 251), control1: p(3, 260), control2: p(1, 256))
            blue.closeSubpath()
            context.fill(blue, with: .color(Color(red: 0.2, green: 0.439, blue: 1)))

            // The navy wing in front
            var navy = Path()
            navy.move(to: p(129.5, 202.5))
            navy.addCurve(to: p(171, 172), control1: p(146, 194), control2: p(159, 184))
            navy.addLine(to: p(202, 141))
            navy.addCurve(to: p(283, 108.5), control1: p(224, 119), control2: p(252, 108.5))
            navy.addCurve(to: p(330.5, 120), control1: p(300, 108.5), control2: p(316, 113))
            navy.addCurve(to: p(307, 150), control1: p(320, 128), control2: p(313, 138))
            navy.addLine(to: p(289, 186))
            navy.addCurve(to: p(209, 230.5), control1: p(274, 217), control2: p(244, 234.5))
            navy.addCurve(to: p(129.5, 202.5), control1: p(182, 225), control2: p(155, 215))
            navy.closeSubpath()
            context.fill(navy, with: .color(Color(red: 0.075, green: 0.235, blue: 0.604)))
        }
    }
}
