import DouKit
import SwiftUI

/// A whole note with line numbers, scrolled to the cited line and marking it.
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
            if let error {
                ContentUnavailableView("打不开这条笔记", systemImage: "doc.questionmark", description: Text(error))
            } else if lines == nil {
                ProgressView()
            }
        }
        .navigationTitle(reference.path.fileName)
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    /// The note's folder, if it is not at the top of `~/AI`, and the cited line.
    private var subtitle: String {
        let folder = (reference.path as NSString).deletingLastPathComponent
        return [folder.isEmpty ? nil : folder, reference.line.map { "第 \($0) 行" }].compactMap { $0 }.joined(separator: " · ")
    }

    private func row(number: Int, line: Substring) -> some View {
        let cited = number == reference.line
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(cited ? .primary : .tertiary)
                .frame(minWidth: numberWidth, alignment: .trailing)
            Text(line.isEmpty ? " " : line)
                .font(.callout)
                .fontWeight(cited ? .semibold : .regular)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal)
        .padding(.vertical, 3)
        .background(cited ? Color.yellow.opacity(0.3) : .clear)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(cited ? "引用的第 \(number) 行：\(line)" : "第 \(number) 行：\(line)")
    }

    private func load() async {
        guard let client = conversation.client else { return }
        do {
            lines = try await client.note(reference.path).text.split(separator: "\n", omittingEmptySubsequences: false)
            position = reference.line
        } catch {
            self.error = error.localizedDescription
        }
    }
}
