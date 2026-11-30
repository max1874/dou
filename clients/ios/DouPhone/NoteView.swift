import DouKit
import SwiftUI

/// A whole note with line numbers, scrolled to the line an answer drew on, which carries the same highlighter mark as in
/// the conversation. Lines show as they read, not as they are typed.
struct NoteView: View {
    let reference: NoteReference
    @Environment(Conversation.self) private var conversation
    @ScaledMetric(relativeTo: .caption) private var numberWidth = 24

    var body: some View {
        NoteReader(reference, conversation: conversation, row: row)
            .id(reference)
            .navigationTitle(reference.path.noteName)
            .navigationBarTitleDisplayMode(.inline)
    }

    private func row(number: Int, line: String, cited: Bool) -> some View {
        let shown = Markdown.noteLine(line)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.caption.monospacedDigit())
                .fontWeight(cited ? .semibold : .regular)
                .foregroundStyle(cited ? .primary : .tertiary)
                .frame(minWidth: numberWidth, alignment: .trailing)
            Group {
                if cited {
                    // Selectable text is drawn by the system and would leave the mark out.
                    Text(shown.text).textRenderer(Marker(color: .marked)).textSelection(.disabled)
                } else {
                    Text(shown.text)
                }
            }
            .font(.callout)
            .fontWeight(shown.isHeading ? .semibold : .regular)
            .lineSpacing(5)
            .foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(cited ? "引用的第 \(number) 行：\(line)" : "第 \(number) 行：\(line)")
    }
}
