import DouKit
import SwiftUI

/// A note, whole, scrolled to and marking the cited line.
struct NoteInspector: View {
    @Environment(Model.self) private var model
    let path: String
    let line: Int?
    @State private var lines: [String]?
    @State private var error: String?
    @State private var target: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text((path as NSString).lastPathComponent).font(.headline)
                let folder = (path as NSString).deletingLastPathComponent
                let caption = [folder, line.map { "第 \($0) 行" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                if !caption.isEmpty { Text(caption).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            if let lines {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, text in
                            NoteLine(number: index + 1, text: text, isCited: index + 1 == line).id(index + 1)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, 8)
                    .textSelection(.enabled)
                }
                .scrollPosition(id: $target, anchor: .center)
            } else if let error {
                ContentUnavailableView("打不开这个笔记", systemImage: "doc.questionmark", description: Text(error))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            guard let client = model.conversation.client else { return }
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
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 24, alignment: .trailing)
            Text(text.isEmpty ? " " : text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .background(isCited ? Color.accentColor.opacity(0.18) : .clear)
        .overlay(alignment: .leading) {
            if isCited { Rectangle().fill(Color.accentColor).frame(width: 3) }
        }
    }
}

