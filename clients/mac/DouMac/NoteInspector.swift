import DouKit
import SwiftUI

/// A note, whole, scrolled to the line an answer drew on, which carries the same highlighter mark as in the conversation.
struct NoteInspector: View {
    @Environment(Model.self) private var model
    let reference: NoteReference

    var body: some View {
        NoteReader(reference, conversation: model.conversation) { number, text, cited in
            NoteLine(number: number, text: text, isCited: cited)
        }
    }
}

private struct NoteLine: View {
    let number: Int
    let text: String
    let isCited: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(number)")
                .douFont(12, weight: isCited ? .semibold : .regular)
                .monospacedDigit()
                .foregroundStyle(isCited ? .ink : .faint.opacity(0.6))
                .frame(width: 30, alignment: .trailing)
            // The line as it reads, not as it is typed; its number is still its line in the file.
            let shown = Markdown.noteLine(text)
            Group {
                if isCited {
                    // Selectable text is drawn by the system and would leave the mark out.
                    Text(shown.text).textRenderer(Marker(color: .marked)).textSelection(.disabled)
                } else {
                    Text(shown.text)
                }
            }
            .douFont(13.5, weight: shown.isHeading ? .semibold : .regular)
            .lineSpacing(5)
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 6)
        .padding(.trailing, 22)
        .padding(.vertical, 3.5)
    }
}
