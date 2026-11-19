import DouKit
import SwiftUI

/// The tasks sent to the background, running or finished.
struct TasksView: View {
    @Environment(Conversation.self) private var conversation

    var body: some View {
        List(conversation.tasks) { item in
            NavigationLink(value: item.id) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.prompt).lineLimit(2)
                    HStack(spacing: 6) {
                        if item.status == .running { ProgressView().controlSize(.mini) }
                        Text("\(item.status.rawValue) · \(item.at.short)")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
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
                        Text(step.label).font(.callout)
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
                } footer: {
                    if !item.commit.isEmpty { Text(item.commit) }
                }
            }
            if !item.citations.isEmpty {
                Section("引用") {
                    ForEach(item.citations) { citation in
                        NavigationLink(value: NoteReference(path: citation.path, line: citation.line)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: "\(citation.path):\(citation.line)").font(.subheadline)
                                Text(citation.quote).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("任务 #\(item.task ?? 0)")
        .navigationBarTitleDisplayMode(.inline)
    }
}
