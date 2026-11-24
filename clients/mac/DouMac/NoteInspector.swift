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
            let folder = (path as NSString).deletingLastPathComponent
            let caption = [folder, line.map { "第 \($0) 行" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            if !caption.isEmpty {
                Text(caption).font(.system(size: 12)).foregroundStyle(.sub).padding(.horizontal, 20).padding(.bottom, 8)
            }
            Rectangle().fill(.line).frame(height: 1)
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
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.faint)
                .frame(minWidth: 24, alignment: .trailing)
            Text(text.isEmpty ? " " : text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .background(isCited ? .marked : .clear)
    }
}
