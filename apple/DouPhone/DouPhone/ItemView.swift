import DouKit
import SwiftUI

/// One entry of the conversation: Max's message in a bubble and Dou's reply beneath it without one, or a centred event line.
struct ItemView: View {
    let item: Item
    let open: (NoteReference) -> Void

    var body: some View {
        if item.kind == .notice {
            EventLine(symbol: "bell", text: item.text, at: item.at)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                // Only Max's own messages sit in a bubble; a scheduled job's message came from the program.
                if item.entrance == .schedule {
                    EventLine(symbol: "clock", text: item.prompt, at: item.at)
                } else {
                    PromptBubble(item: item)
                }
                ReplyView(item: item, open: open)
            }
        }
    }
}

private struct PromptBubble: View {
    let item: Item

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(item.prompt)
                .foregroundStyle(Color(.systemBackground))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(.label), in: .rect(cornerRadius: 20))
                .textSelection(.enabled)
            if let place = item.entrance.place {
                Text("\(place) · \(item.at.short)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 40)
    }
}

private struct ReplyView: View {
    let item: Item
    let open: (NoteReference) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if item.status == .running || !item.steps.isEmpty { StepsView(item: item) }
            if let state { Label(state.0, systemImage: state.1).font(.footnote).foregroundStyle(.secondary) }
            if !item.text.isEmpty {
                MarkdownText(item.text)
                    .foregroundStyle(item.status == .unfinished ? .secondary : .primary)
                    .textSelection(.enabled)
            }
            if !item.citations.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(item.citations) { citation in
                        CitationCapsule(citation: citation) { open(NoteReference(path: citation.path, line: citation.line)) }
                    }
                }
            }
            if !item.changes.isEmpty { ChangeCard(item: item, open: open) }
        }
    }

    /// Statuses that need words; a running task shows its progress in its steps instead.
    private var state: (String, String)? {
        switch item.status {
        case .queued: ("排队中", "clock")
        case .stopped: ("已停止", "stop.circle")
        case .unfinished: ("未完成", "exclamationmark.circle")
        case .running, .done: nil
        }
    }
}

/// The tool steps: listed while Dou works, then folded into one line that opens them again.
private struct StepsView: View {
    let item: Item
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if item.status == .running {
                Label {
                    Text(item.background ? "在后台进行" : "进行中")
                } icon: {
                    ProgressView().controlSize(.small)
                }
                lines(item.steps.suffix(4))
            } else {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    Label("\(item.steps.count) 步", systemImage: "chevron.right")
                        .labelStyle(TrailingIcon(rotated: expanded))
                }
                .buttonStyle(.plain)
                if expanded { lines(item.steps[...]) }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private func lines(_ steps: ArraySlice<Step>) -> some View {
        ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
            Text(step.label).lineLimit(2)
        }
    }
}

private struct TrailingIcon: LabelStyle {
    var rotated: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon.imageScale(.small).rotationEffect(.degrees(rotated ? 90 : 0))
        }
        .contentShape(.rect)
    }
}

private struct CitationCapsule: View {
    let citation: Citation
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: "\(citation.path.fileName):\(citation.line)")
                .font(.footnote)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .overlay(Capsule().strokeBorder(.tertiary))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(citation.path) 第 \(citation.line) 行")
        .accessibilityHint(citation.quote)
    }
}

/// The notes a task changed and what became of them in git.
private struct ChangeCard: View {
    let item: Item
    let open: (NoteReference) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(item.changes, id: \.self) { path in
                HStack(spacing: 10) {
                    Image(systemName: "pencil.line").foregroundStyle(.secondary)
                    Text(path).font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    Button("查看") { open(NoteReference(path: path)) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }
            }
            if !item.commit.isEmpty {
                Text(item.commit).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.fill.quaternary, in: .rect(cornerRadius: 14))
    }
}

/// Something that happened without Max asking: a scheduled message sent, or a scheduled job starting.
private struct EventLine: View {
    let symbol: String
    let text: String
    let at: Date

    var body: some View {
        Text("\(Image(systemName: symbol)) \(text) · \(at.short)")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

extension NoteReference {
    init(path: String) { self.init(path: path, line: nil) }
}
