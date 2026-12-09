import SwiftUI

/// The bubble of Max's message whose task went to the background, drawn as Lark draws a message with 话题回复: his words,
/// and under a rule how the thread stands, which opens it. What the task says later is said in the conversation where and
/// when it happens (`Later`), so the card does not repeat it.
struct ThreadCard: View {
    @Environment(\.conversationActions) private var actions
    let item: Item

    var body: some View {
        Button { item.task.map { actions.open(.thread($0)) } } label: {
            VStack(alignment: .leading, spacing: 10) {
                if !item.words.isEmpty {
                    Text(item.words).text(.body).lineSpacing(4).foregroundStyle(.primary)
                    Rectangle().fill(.separator).frame(height: 1)
                }
                HStack(spacing: 7) {
                    Standing(item: item)
                    Icon(.forward, size: 10).foregroundStyle(.tertiary)
                }
                .text(.footnote)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Tokens.bubble, in: .rect(cornerRadius: Tokens.bubbleRadius))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("打开话题")
    }
}

/// How a background task stands: a filled dot while it waits for Max, a breathing one while it works.
private struct Standing: View {
    let item: Item

    private var words: String {
        let state = switch item.status {
        case _ where item.asking != nil: "在等你回答"
        case .running: item.events.last ?? item.steps.last?.line ?? "在做"
        case .queued: "排队中"
        case .done: "做完了"
        case .stopped: "已停止"
        case .unfinished: "没做完"
        }
        return item.thread.isEmpty ? state : "\(item.thread.count) 条回复 · \(state)"
    }

    var body: some View {
        HStack(spacing: 7) {
            if item.asking != nil {
                Circle().fill(Color.primary).frame(width: 7, height: 7)
            } else if item.isActive {
                Circle().fill(.secondary).frame(width: 7, height: 7).breathing()
            }
            Text(words).lineLimit(1).contentTransition(.opacity).motion(.swap, value: words)
        }
        .foregroundStyle(item.asking != nil ? .primary : .secondary)
    }
}

/// What a background task says later in the conversation, when it says it: a question for Max, or how it ended, under the
/// line of Max's it belongs to unless that is right above.
struct Later: View {
    @Environment(\.conversationActions) private var actions
    let item: Item
    /// Nil for how the task ended.
    let entry: ThreadEntry?
    let quoted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if quoted {
                Button { item.task.map { actions.open(.thread($0)) } } label: {
                    HStack(spacing: 7) {
                        Capsule().fill(.separator).frame(width: 3, height: 13)
                        Text(item.words).lineLimit(1)
                        Icon(.forward, size: 10).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .text(.footnote)
                .foregroundStyle(.secondary)
            }
            if let entry { ReplyText(entry.text) } else { Answer(item: item) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 话题: a background task from Max's words on, as Lark lays a thread out. Who said each thing and when, without bubbles,
/// under 「N 条话题回复」; what the task did between them in small type; and, while it waits on Max, the field to answer it.
public struct ThreadView: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    let id: Int
    @State private var draft = ""
    @State private var attachments: [Attachment] = []
    @State private var stopping = false

    public init(_ id: Int) { self.id = id }

    private enum Part: Identifiable {
        case steps(Int, [Step]), said(ThreadEntry), end

        var id: String {
            switch self {
            case .steps(let start, _): "s\(start)"
            case .said(let entry): "e\(entry.at.timeIntervalSince1970)"
            case .end: "end"
            }
        }
    }

    /// The steps in runs, broken where something was said.
    private func parts(_ item: Item) -> [Part] {
        var parts: [Part] = []
        var start = 0
        for entry in item.thread {
            let cut = min(entry.after, item.steps.count)
            if cut > start { parts.append(.steps(start, Array(item.steps[start..<cut]))) }
            start = max(start, cut)
            parts.append(.said(entry))
        }
        if item.steps.count > start { parts.append(.steps(start, Array(item.steps[start...]))) }
        return parts + [.end]
    }

    public var body: some View {
        if let item = conversation.items.first(where: { $0.task == id }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Speaker(dou: false, at: item.at) { Text(item.words).text(.body).lineSpacing(4).textSelection(.enabled) }
                    HStack(spacing: 10) {
                        Text(item.thread.isEmpty ? "暂无回复" : "\(item.thread.count) 条话题回复").layoutPriority(1)
                        Rectangle().fill(.separator).frame(height: 1)
                    }
                    .text(.caption)
                    .foregroundStyle(.secondary)
                    ForEach(parts(item)) { part in
                        switch part {
                        case .steps(_, let steps):
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in Text(step.line).lineLimit(1).truncationMode(.middle) }
                            }
                            .text(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 38)
                        case .said(let entry):
                            Speaker(dou: entry.from == .dou, at: entry.at) { ReplyText(entry.text) }
                        case .end:
                            if !item.isActive {
                                Speaker(dou: true, at: item.ended) { Answer(item: item) }
                            } else if item.asking == nil {
                                Speaker(dou: true, at: nil) {
                                    HStack(spacing: 12) {
                                        Standing(item: item)
                                        Spacer(minLength: 0)
                                        Button(stopping ? "正在停止" : "停止") {
                                            stopping = true
                                            Task {
                                                await actions.stop(item)
                                                stopping = false
                                            }
                                        }
                                        .buttonStyle(Quiet())
                                        .disabled(stopping)
                                    }
                                    .text(.footnote)
                                }
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: Tokens.column)
                .frame(maxWidth: .infinity)
            }
            // Opens on Max's words, as a thread is read from where it began.
            .defaultScrollAnchor(.top)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if item.asking != nil {
                    Composer(draft: $draft, attachments: $attachments, send: { text, _ in await actions.answer(item, text) }, stop: { _ in })
                }
            }
        }
    }
}

/// One thing said in a thread: who said it and when, then what.
private struct Speaker<Content: View>: View {
    let dou: Bool
    let at: Date?
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if dou {
                Face(size: 28)
            } else {
                Circle().fill(Tokens.bubble).frame(width: 28, height: 28).overlay { Text("你").text(.caption, weight: .medium) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(dou ? "Dou" : "你").text(.footnote, weight: .semibold)
                    if let at { Text(at.clock).text(.footnote).foregroundStyle(.secondary).monospacedDigit() }
                }
                content
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
