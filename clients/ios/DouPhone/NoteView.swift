import DouKit
import SwiftUI

/// A whole note with line numbers, scrolled to the line an answer drew on, which carries the same highlighter mark as in
/// the conversation. Lines show as they read, not as they are typed.
struct NoteView: View {
    let reference: NoteReference
    @Environment(Conversation.self) private var conversation
    @State private var lines: [Substring]?
    @State private var error: String?
    @State private var position: Int?
    @ScaledMetric(relativeTo: .caption) private var numberWidth = 24

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(zip(1..., lines ?? [])), id: \.0) { number, line in
                    row(number: number, line: line)
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 8)
            .textSelection(.enabled)
        }
        .scrollPosition(id: $position, anchor: .center)
        .overlay {
            Group {
                switch placeholder {
                case .offline:
                    ContentUnavailableView("还没连上 Dou", systemImage: "wifi.slash", description: Text("连上就会打开。"))
                case .loading: ProgressView()
                case .failed(let error):
                    ContentUnavailableView("打不开这条笔记", systemImage: "doc.questionmark", description: Text(error))
                case nil: EmptyView()
                }
            }
            .motion(.presence, value: placeholder)
        }
        .navigationTitle(reference.path.noteName)
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        // Opened while Dou is out of reach, the note loads by itself once the connection is back.
        .task(id: conversation.connection == .online) { await load() }
    }

    private enum Placeholder: Equatable { case offline, loading, failed(String) }

    private var placeholder: Placeholder? {
        if lines != nil { return nil }
        if let error { return .failed(error) }
        return conversation.connection == .online ? .loading : .offline
    }

    /// The note's folder, if it is not at the top of `~/AI`, and the cited line.
    private var subtitle: String {
        let folder = (reference.path as NSString).deletingLastPathComponent
        return [folder.isEmpty ? nil : folder, reference.line.map { "第 \($0) 行" }].compactMap { $0 }.joined(separator: " · ")
    }

    private func row(number: Int, line: Substring) -> some View {
        let cited = number == reference.line
        let shown = Markdown.noteLine(String(line))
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

    private func load() async {
        guard lines == nil, conversation.connection == .online, let client = conversation.client else { return }
        do {
            lines = try await client.note(reference.path).text.split(separator: "\n", omittingEmptySubsequences: false)
            error = nil
            position = reference.line
        } catch {
            self.error = error.localizedDescription
        }
    }
}
