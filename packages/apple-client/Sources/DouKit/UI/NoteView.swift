import SwiftUI

/// What can be opened over the conversation on the iPhone, or beside it on the Mac.
public enum Opened: Hashable, Sendable {
    case schedule
    case job(Schedule.Job.ID)
    case note(NoteReference)
    /// A background task's thread, by its task number.
    case thread(Int)
    /// Dou himself: what he is doing, what he is connected to, and the few settings there are.
    case dou
    case gmail
    /// The Mac's code for another device to scan.
    case pairing
    /// How this iPhone reaches Dou, and typing his address by hand.
    case phone, address
}

/// A note, whole, as it reads rather than as it is typed, scrolled to the line an answer drew on, which carries the
/// highlighter. When the line can no longer be found, the words quoted at the time stand first, with why.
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
                unread(reason)
            case nil:
                if online, reference.quote == nil {
                    Typing().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    unread(online ? "正在核对现在的笔记…" : "还没连上 Dou")
                }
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
                    reading = .unavailable(reference.quote == nil ? error.localizedDescription : "暂时打不开这条笔记")
                }
            }
        }
    }

    private enum Position: Hashable {
        case line(Int), explanation
    }

    /// A note's own title is its first line, or else its file's name.
    private func title(_ lines: [String]) -> (text: String, line: Int?) {
        if let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }), lines[first].hasPrefix("# ") {
            return (Markdown.noteLine(lines[first]).text, first)
        }
        return (reference.path.noteName, nil)
    }

    private func document(_ lines: [String], line: Int?, explanation: String?) -> some View {
        let target = explanation != nil ? Position.explanation : line.map(Position.line)
        let title = title(lines)
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    PageTitle(title.text).padding(.bottom, 8).id(Position.line((title.line ?? -1) + 1))
                    if let movedPath {
                        Text(verbatim: "现在的位置：" + movedPath).text(.footnote).foregroundStyle(.secondary).textSelection(.enabled).padding(.bottom, 8)
                    }
                    if let explanation, let quote = reference.quote {
                        excerpt(quote, reason: explanation).padding(.vertical, 12).id(Position.explanation)
                    }
                    ForEach(lines.indices, id: \.self) { index in
                        if index != title.line {
                            NoteLine(text: lines[index], cited: line == index + 1).placed(Position.line(index + 1)).id(Position.line(index + 1))
                        }
                    }
                }
                .pageMargins()
            }
            .keepsPlace()
            .onChange(of: target, initial: true) { _, target in
                if let target { scroll.scrollTo(target, anchor: explanation == nil ? .center : .top) }
            }
        }
    }

    private func unread(_ reason: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageTitle(reference.path.noteName)
                if let quote = reference.quote { excerpt(quote, reason: reason) } else { Trouble(reason) }
            }
            .pageMargins()
        }
    }

    private func excerpt(_ quote: String, reason: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: quote).textRenderer(Marker()).text(.body).lineSpacing(8)
            Trouble(reason.trimmingCharacters(in: ["。"]))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct NoteLine: View {
    let text: String
    let cited: Bool

    var body: some View {
        let shown = Markdown.noteLine(text)
        if shown.text.trimmingCharacters(in: .whitespaces).isEmpty {
            Color.clear.frame(height: 6)
        } else if shown.isHeading {
            words(shown.text).text(.headline).padding(.top, 22).padding(.bottom, 5)
        } else if let item = text.wholeMatch(of: /([ \t]*)([-*+]|\d+[.)])[ \t]+(.+)/) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(item.2.first!.isNumber ? String(item.2.dropLast()) : "•").monospacedDigit().foregroundStyle(.tertiary)
                    .frame(minWidth: 13, alignment: .leading)
                words(Markdown.inlinePlain(String(item.3)))
            }
            .text(.body)
            .padding(.leading, CGFloat(min(item.1.count / 2, 4)) * 20)
            .padding(.vertical, 5)
        } else {
            words(shown.text).text(.body).padding(.vertical, 5)
        }
    }

    private func words(_ text: String) -> some View {
        Group {
            // Selectable text is drawn by the system and would leave the mark out.
            if cited { Text(text).textRenderer(Marker()) } else { Text(text).textSelection(.enabled) }
        }
        .lineSpacing(8)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
