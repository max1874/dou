import DouKit
import SwiftUI

/// A note, whole, scrolled to the line an answer drew on, which carries the same highlighter mark as in the conversation.
struct NoteInspector: View {
    @Environment(Model.self) private var model
    let path: String
    let line: Int?
    @State private var lines: [String]?
    @State private var error: String?
    @State private var target: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let lines {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, text in
                            NoteLine(number: index + 1, text: text, isCited: index + 1 == line).id(index + 1)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                    .textSelection(.enabled)
                }
                .scrollPosition(id: $target, anchor: .center)
            } else if let error {
                ContentUnavailableView("打不开这条笔记", systemImage: "doc.questionmark", description: Text(error))
            } else if model.conversation.connection != .online {
                ContentUnavailableView("还没连上 Dou", systemImage: "wifi.slash", description: Text("连上就会打开。"))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .motion(.presence, value: [lines != nil, error != nil])
        // Opened while Dou is out of reach, it opens by itself once the connection is back.
        .task(id: model.conversation.connection == .online) {
            guard lines == nil, model.conversation.connection == .online, let client = model.conversation.client else { return }
            do {
                var text = try await client.note(path).text
                if text.hasSuffix("\n") { text.removeLast() }
                lines = text.components(separatedBy: "\n")
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            target = line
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
