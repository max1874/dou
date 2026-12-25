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
            let sx = size.width / 24
            let sy = size.height / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * sx, y: y * sy) }

            // Upper-left teal wing
            var teal = Path()
            teal.move(to: p(4.2, 5.4))
            teal.addCurve(to: p(14.8, 11.8), control1: p(7.6, 6.5), control2: p(12.0, 9.0))
            teal.addLine(to: p(10.6, 14.9))
            teal.addCurve(to: p(4.2, 5.4), control1: p(7.4, 12.1), control2: p(5.4, 8.7))
            teal.closeSubpath()
            context.fill(teal, with: .color(Color(red: 0.0, green: 0.839, blue: 0.725)))

            // Right deep-blue wing
            var deepBlue = Path()
            deepBlue.move(to: p(19.6, 17.4))
            deepBlue.addCurve(to: p(13.2, 9.5), control1: p(18.1, 14.8), control2: p(15.7, 11.6))
            deepBlue.addLine(to: p(18.0, 6.3))
            deepBlue.addCurve(to: p(19.6, 17.4), control1: p(19.2, 9.7), control2: p(19.8, 13.9))
            deepBlue.closeSubpath()
            context.fill(deepBlue, with: .color(Color(red: 0.078, green: 0.337, blue: 0.941)))

            // Lower vibrant-blue fold
            var blue = Path()
            blue.move(to: p(10.6, 14.9))
            blue.addLine(to: p(14.8, 11.8))
            blue.addCurve(to: p(19.6, 17.4), control1: p(16.6, 13.6), control2: p(18.3, 15.6))
            blue.addCurve(to: p(8.4, 15.6), control1: p(15.9, 18.5), control2: p(11.8, 17.8))
            blue.closeSubpath()
            context.fill(blue, with: .color(Color(red: 0.2, green: 0.439, blue: 1.0)))
        }
    }
}
