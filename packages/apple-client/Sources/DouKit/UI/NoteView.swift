import SwiftUI

/// What can be opened beside the conversation: the timetable, one of its jobs, or a note at a line.
public enum Opened: Hashable, Sendable {
    case schedule
    case job(Schedule.Job.ID)
    case note(NoteReference)
    /// A background task's thread, by its task number.
    case thread(Int)
}

/// A note, whole, as it reads rather than as it is typed, scrolled to the line an answer drew on, which carries the same
/// highlighter mark as in the conversation. When the line can no longer be found, the words quoted at the time stand
/// first, with why.
public struct NoteView: View {
    @Environment(Conversation.self) private var conversation
    private let reference: NoteReference
    @State private var reading: NoteReading?
    @State private var movedPath: String?

    public init(_ reference: NoteReference) { self.reference = reference }

    private var online: Bool { conversation.connection == .online }

    public var body: some View {
        Group {
            switch reading {
            case .current(let lines, let line, let explanation):
                document(lines, line: line, explanation: explanation)
            case .unavailable(let reason):
                if let quote = reference.quote {
                    ScrollView { excerpt(quote, reason: reason) }
                } else {
                    ContentUnavailableView { Label("打不开这条笔记", icon: .doc, size: 44) } description: { Text(reason) }
                }
            case nil:
                if let quote = reference.quote {
                    ScrollView { excerpt(quote, reason: online ? "正在核对现在的笔记…" : "还没连上 Dou，暂时无法核对现在的笔记。") }
                } else if online {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView { Label("还没连上 Dou", icon: .offline, size: 44) } description: { Text("连上就会打开。") }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let movedPath {
                Text(verbatim: "现在的位置：" + movedPath)
                    .text(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .readingColumn()
            }
        }
        .task(id: online) {
            guard online, let client = conversation.client else { return }
            do {
                let note = try await client.note(reference.path, source: reference.source)
                try Task.checkCancellation()
                movedPath = note.path == reference.path || note.unavailable != nil ? nil : note.path
                reading = note.unavailable.map(NoteReading.unavailable) ?? reference.resolve(note.text)
            } catch {
                if !Task.isCancelled {
                    movedPath = nil
                    reading = .unavailable(reference.quote == nil ? error.localizedDescription : "暂时打不开这条笔记。")
                }
            }
        }
    }

    private enum Position: Hashable {
        case line(Int), explanation
    }

    private func document(_ lines: [String], line: Int?, explanation: String?) -> some View {
        let target = explanation != nil ? Position.explanation : line.map(Position.line)
        return ScrollViewReader { scroll in
            ScrollView {
                if let explanation, let quote = reference.quote {
                    excerpt(quote, reason: explanation).id(Position.explanation)
                    Divider()
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.indices, id: \.self) { index in
                        NoteLine(number: index + 1, text: lines[index], cited: line == index + 1).placed(Position.line(index + 1)).id(Position.line(index + 1))
                    }
                }
                .padding(.vertical, 10)
                .readingColumn()
            }
            .keepsPlace()
            .onChange(of: target, initial: true) { _, target in
                if let target { scroll.scrollTo(target, anchor: explanation == nil ? .center : .top) }
            }
        }
    }

    private func excerpt(_ quote: String, reason: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("当时引用的原文").text(.footnote, weight: .medium).foregroundStyle(.secondary)
            Text(verbatim: quote).text(.body).lineSpacing(5).textSelection(.enabled)
            Text(reason).text(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .readingColumn()
    }
}

private struct NoteLine: View {
    let number: Int
    let text: String
    let cited: Bool

    var body: some View {
        let shown = Markdown.noteLine(text)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .text(.caption)
                .monospacedDigit()
                .foregroundStyle(cited ? .secondary : .tertiary)
                .frame(width: 30, alignment: .trailing)
            Group {
                // Selectable text is drawn by the system and would leave the mark out.
                if cited { Text(shown.text).textRenderer(Marker()) } else { Text(shown.text).textSelection(.enabled) }
            }
            .text(.callout, weight: shown.isHeading ? .semibold : .regular)
            .lineSpacing(4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 4)
        .padding(.trailing, 16)
        .padding(.vertical, 3)
    }
}
