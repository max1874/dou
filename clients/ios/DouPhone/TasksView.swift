import DouKit
import SwiftUI

/// The tasks sent to the background, running or finished; one still running or queued can be stopped from its row.
struct TasksView: View {
    @Environment(Conversation.self) private var conversation
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
            }
            ForEach(conversation.tasks) { item in
                NavigationLink(value: item.id) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.prompt).lineLimit(2)
                            HStack(spacing: 6) {
                                if item.status == .running { ProgressView().controlSize(.mini) }
                                Text("\(item.status.rawValue) · \(item.at.short)")
                            }
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if item.isActive {
                            StopButton(item: item, failed: { error = $0 }) { stopping in
                                Text(stopping ? "正在停止" : "\(Image(systemName: "stop.fill")) 停止")
                            }
                            .buttonStyle(.pill)
                        }
                    }
                }
            }
        }
        .overlay {
            if conversation.tasks.isEmpty {
                ContentUnavailableView("后台没有任务", systemImage: "square.stack")
            }
        }
        .navigationTitle("后台任务")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: Item.ID.self) { id in
            if let item = conversation.items.first(where: { $0.id == id }) { TaskView(item: item) }
        }
        .navigationDestination(for: NoteReference.self) { NoteView(reference: $0) }
    }
}

/// One task in full: its steps, status, reply and changes. Notes open in place, since this already sits in a sheet.
private struct TaskView: View {
    let item: Item

    var body: some View {
        List {
            Section("问的") {
                Text(item.prompt).textSelection(.enabled)
            }
            Section {
                LabeledContent("状态", value: item.status.rawValue)
                LabeledContent("开始", value: item.at.short)
            }
            if !item.steps.isEmpty {
                Section("步骤") {
                    ForEach(Array(item.steps.enumerated()), id: \.offset) { _, step in
                        Text(step.line).font(.callout)
                    }
                }
            }
            if !item.text.isEmpty {
                Section("回复") {
                    MarkdownText(item.text).textSelection(.enabled)
                }
            }
            if !item.changes.isEmpty {
                Section {
                    ForEach(item.changes, id: \.self) { path in
                        NavigationLink(path, value: NoteReference(path: path))
                    }
                } header: {
                    Text("改了的笔记")
                }
            }
            if !item.citations.isEmpty {
                Section("出处") {
                    ForEach(item.citations) { citation in
                        NavigationLink(value: NoteReference(path: citation.path, line: citation.line)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Markdown.plainSummary(citation.quote)).font(.subheadline).lineLimit(3)
                                Text("来自你的笔记 · \(citation.path.noteName) · 第 \(citation.line) 行").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(item.prompt.split(separator: "\n").first.map(String.init) ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }
}
