
import DouKit
import SwiftUI

/// A task: what was asked, where it stands, and what it read, cited and changed.
struct TaskInspector: View {
    @Environment(Model.self) private var model
    let item: Item

    var body: some View {
        Form {
            Section("Dou #\(item.task ?? 0)") {
                Text(item.prompt).textSelection(.enabled)
            }
            Section {
                LabeledContent("状态", value: item.status == .running && item.background ? "后台进行中" : item.status.rawValue)
                if item.status == .unfinished { LabeledContent("原因", value: item.text) }
                LabeledContent("来自", value: item.entrance.label)
                LabeledContent("时间", value: item.at.full)
            }
            if !item.steps.isEmpty {
                Section("步骤") {
                    ForEach(Array(item.steps.enumerated()), id: \.offset) { index, step in
                        LabeledContent("\(index + 1)", value: step.line)
                    }
                }
            }
            if !item.citations.isEmpty {
                Section("引用") {
                    ForEach(item.citations) { citation in
                        Button { model.inspect(.note(path: citation.path, line: citation.line)) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(citation.path):\(citation.line)").foregroundStyle(.tint)
                                Text(citation.quote).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if !item.changes.isEmpty {
                Section("改动") {
                    ForEach(item.changes, id: \.self) { path in
                        LabeledContent(path) {
                            Button("查看") { model.inspect(.note(path: path, line: nil)) }
                        }
                    }
                    if !item.commit.isEmpty { LabeledContent("提交", value: item.commit) }
                }
            }
        }
        .formStyle(.grouped)
    }
}
