import SwiftUI

/// The highlighter (`DESIGN.md`, "划线"): a soft band behind each line of a text, the way a marker goes over a line in a
/// note. It marks the line of Max's notes an answer drew on, in the conversation and in the note itself, and nothing else.
public struct Marker: TextRenderer {
    public var color: Color

    public init(color: Color) { self.color = color }

    public var displayPadding: EdgeInsets { EdgeInsets(top: 3, leading: 5, bottom: 3, trailing: 5) }

    public func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            let band = line.typographicBounds.rect.insetBy(dx: -5, dy: -2.5)
            context.fill(Path(roundedRect: band, cornerRadius: 4, style: .continuous), with: .color(color))
        }
        for line in layout { context.draw(line) }
    }
}
