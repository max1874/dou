import SwiftUI

/// Under the bubble of Max's message whose task went to the background, as Messages puts 「1 条回复」 under one: how the
/// thread stands, which opens it. The bubble stays his words as sent (Max, 2026-12-11, of a full-width box with a rule and
/// 「做完了 ›」 in it: "写的很难看"). Once the task is over with nothing said in it, its answer in the conversation says it all,
/// so the line goes. What the task says later is said in the conversation where and when it happens (`Later`).
struct ThreadLine: View {
    @Environment(\.conversationActions) private var actions
    let item: Item

    var body: some View {
        if item.isActive || !item.thread.isEmpty {
            Button { item.task.map { actions.open(.thread($0)) } } label: {
                HStack(spacing: 7) {
                    Standing(item: item)
                    if !item.thread.isEmpty { Text("\(item.thread.count) 条回复").lineLimit(1).contentTransition(.numericText()) }
                    Icon(.forward, size: 9).foregroundStyle(.tertiary)
                }
                .foregroundStyle(item.asking != nil ? .primary : .secondary)
                .text(.footnote)
                .padding(.horizontal, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("打开话题")
        }
    }
}

/// How a background task stands, as a mark and never a word (Max, 2026-12-15, of 「••• 在做」: "「在做」删了", then of
/// 「改了」: "类似的都清理掉"): a filled dot while it waits for Max, whose question is in the conversation; the plug while it
/// waits for the network; the typing dots while it works, faint while it waits its turn. How it ended its answer says.
private struct Standing: View {
    let item: Item

    var body: some View {
        Group {
            if let asking = item.asking {
                Circle().fill(Color.primary).frame(width: 7, height: 7).accessibilityLabel(asking.text)
            } else if item.waiting?.isEmpty == false {
                Icon(.offline, size: 11).accessibilityLabel(item.waiting ?? "")
            } else if item.isActive {
                Typing(dot: 4, relativeTo: .footnote).opacity(item.status == .queued ? 0.4 : 1)
            }
        }
        .motion(.swap, value: item.status)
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
            if let entry {
                DouBubble { ReplyText(entry.text, fillsWidth: false) }
                    #if os(macOS)
                    .frame(maxWidth: 520, alignment: .leading)
                    #endif
                    .padding(.trailing, 52)
            } else {
                Answer(item: item)
            }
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
                        if !item.thread.isEmpty { Text("\(item.thread.count) 条话题回复").layoutPriority(1) }
                        Rectangle().fill(.separator).frame(height: 1)
                    }
                    .text(.caption)
                    .foregroundStyle(.secondary)
                    ForEach(parts(item)) { part in
                        Group {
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
                                    Speaker(dou: true, at: item.ended) { Answer(item: item, bubbled: false) }
                                } else if item.asking == nil {
                                    Speaker(dou: true, at: nil) {
                                        HStack(spacing: 12) {
                                            Standing(item: item)
                                            Spacer(minLength: 0)
                                            Button("停止") {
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
                        .placed(part.id)
                    }
                }
                .padding(20)
                .frame(maxWidth: Tokens.column)
                .frame(maxWidth: .infinity)
            }
            .keepsPlace()
            // Opens on Max's words, as a thread is read from where it began.
            .defaultScrollAnchor(.top)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if item.asking != nil {
                    Composer(draft: $draft, attachments: nil, send: { text, _ in await actions.answer(item, text) }, stop: { _ in })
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
