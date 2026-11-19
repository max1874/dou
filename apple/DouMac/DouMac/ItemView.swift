import DouKit
import SwiftUI

/// One entry of the conversation: Max's message in a bubble, Dou's reply as plain text beneath it, or a notice.
/// A scheduled job's message was not Max's, so it is an event line, not a bubble.
struct ItemView: View {
    let item: Item

    var body: some View {
        if item.kind == .notice {
            EventLine(text: item.text, at: item.at, symbol: "bell")
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if item.entrance == .schedule {
                    EventLine(text: item.prompt, at: item.at, symbol: "clock")
                } else {
                    Prompt(item: item)
                }
                Reply(item: item)
            }
        }
    }
}

/// Something that happened rather than something said: a scheduled message sent, or a scheduled job starting.
private struct EventLine: View {
    let text: String
    let at: Date
    let symbol: String

    var body: some View {
        Label("\(text) · \(at.short)", systemImage: symbol)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

private struct Prompt: View {
    let item: Item

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(item.entrance == .app ? item.at.short : "\(item.entrance.label) · \(item.at.short)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(item.prompt)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(.background)
                .background(.primary, in: .rect(cornerRadius: 18))
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 96)
    }
}

private struct Reply: View {
    @Environment(Model.self) private var model
    let item: Item

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch item.status {
            case .queued:
                Label("排队中", systemImage: "clock").foregroundStyle(.secondary)
            case .running:
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(item.steps.enumerated()), id: \.offset) { _, step in Text(step.line) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if !item.text.isEmpty { ReplyText(text: item.text) }
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(item.background ? "已转到后台" : item.text.isEmpty ? "正在想…" : "正在写…")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            case .done, .stopped:
                if !item.steps.isEmpty { StepsDisclosure(steps: item.steps) }
                if !item.text.isEmpty { ReplyText(text: item.text) }
                if item.status == .stopped { Label("已停止", systemImage: "stop.circle").foregroundStyle(.secondary) }
            case .unfinished:
                if !item.steps.isEmpty { StepsDisclosure(steps: item.steps) }
                Label("未完成：\(item.text)", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            if !item.citations.isEmpty { Citations(citations: item.citations) }
            if !item.changes.isEmpty { ChangeCard(item: item) }
        }
    }
}

/// A finished task's tool steps, folded away.
private struct StepsDisclosure: View {
    let steps: [Step]
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in Text(step.line) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text("用了 \(steps.count) 步")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// The quoted sources, as outlined capsules that open the note at the line. A citation from the same note as the one
/// before it shows only its line.
private struct Citations: View {
    @Environment(Model.self) private var model
    let citations: [Citation]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(citations.enumerated()), id: \.offset) { index, citation in
                let samePath = index > 0 && citations[index - 1].path == citation.path
                Button {
                    model.inspect(.note(path: citation.path, line: citation.line))
                } label: {
                    Text(samePath ? ":\(citation.line)" : "\(citation.path):\(citation.line)")
                        .font(.caption)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .overlay(Capsule().strokeBorder(.tertiary))
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help(citation.quote)
                .accessibilityLabel("引用 \(citation.path) 第 \(citation.line) 行：\(citation.quote)")
            }
        }
    }
}

/// The notes a task changed and what became of them in git.
private struct ChangeCard: View {
    @Environment(Model.self) private var model
    let item: Item

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(item.changes, id: \.self) { path in
                HStack(spacing: 10) {
                    Image(systemName: "doc.text").foregroundStyle(.secondary)
                    Text(path).fontWeight(.medium)
                    Spacer(minLength: 16)
                    Button("查看") { model.inspect(.note(path: path, line: nil)) }
                        .accessibilityLabel(item.commit.isEmpty ? "查看 \(path)" : "查看 \(path)，\(item.commit)")
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }
            }
            if !item.commit.isEmpty {
                Text(item.commit).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: 420, alignment: .leading)
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
    }
}
