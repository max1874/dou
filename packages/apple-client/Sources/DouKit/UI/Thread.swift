import SwiftUI

/// Under the bubble of Max's message whose task went to the background: how it stands, as a mark and never a word (Max,
/// 2026-12-15, of 「••• 在做」: "「在做」删了", then of 「改了」: "类似的都清理掉"), which opens it. The bubble stays his words as
/// sent (Max, 2026-12-11, of a full-width box with a rule and 「做完了 ›」 in it: "写的很难看"). Once the task is over its answer
/// in the conversation says it all, so the line goes; Dou's page keeps the way back to it. What the task says later is said
/// in the conversation where and when it happens (`Later`).
struct ThreadLine: View {
    @Environment(\.conversationActions) private var actions
    let item: Item

    var body: some View {
        if item.isActive {
            Button { item.task.map { actions.open(.thread($0)) } } label: {
                HStack(spacing: 9) {
                    if let asking = item.asking {
                        // Waiting for Max, whose question is in the conversation: one still dot.
                        Circle().fill(Tokens.accent).frame(width: 6, height: 6).accessibilityLabel(asking.text)
                    } else {
                        Typing(dot: 5, relativeTo: .footnote).opacity(item.status == .queued || item.waiting?.isEmpty == false ? 0.4 : 1)
                    }
                    Icon(.forward, size: 12).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .buttonStyle(PressStyle())
            .accessibilityHint("打开话题")
            .motion(.swap, value: item.status)
        }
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
        VStack(alignment: .leading, spacing: 6) {
            if quoted {
                Button { item.task.map { actions.open(.thread($0)) } } label: {
                    HStack(spacing: 6) {
                        Text(item.headline).lineLimit(1)
                        Icon(.forward, size: 11)
                    }
                    .text(.caption)
                    .foregroundStyle(.tertiary)
                }
                .buttonStyle(PressStyle())
                .padding(.horizontal, BubbleSize.across)
            }
            if let entry {
                Side(mine: false) { Bubble(mine: false) { ReplyText(entry.text, fillsWidth: false) } }
            } else {
                Answer(item: item)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A background task from Max's words on: what it did, what was said about it, and how it ended. While it works its last
/// step is lit; while it waits on Max, the field to answer it is at the foot.
public struct ThreadView: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    let id: Int
    @State private var draft = ""
    @State private var stopping = false
    @State private var unheard: String?

    public init(_ id: Int) { self.id = id }

    private enum Part: Identifiable {
        case steps(Int, [Step]), said(ThreadEntry)

        var id: String {
            switch self {
            case .steps(let start, _): "s\(start)"
            case .said(let entry): "e\(entry.at.timeIntervalSince1970)"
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
        return parts
    }

    public var body: some View {
        if let item = conversation.items.first(where: { $0.task == id }) {
            let working = item.status == .running && item.asking == nil
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.exchangeGap) {
                    Asked(item: item).placed("asked")
                    ForEach(parts(item)) { part in
                        Group {
                            switch part {
                            case .steps(let start, let steps):
                                Steps(steps: steps, current: working && start + steps.count == item.steps.count)
                            case .said(let entry):
                                Side(mine: entry.from == .max) {
                                    Bubble(mine: entry.from == .max) { ReplyText(entry.text, fillsWidth: false) }
                                }
                            }
                        }
                        .placed(part.id)
                    }
                    if !item.isActive {
                        Answer(item: item).placed("end")
                    } else if let waiting = item.waiting, !waiting.isEmpty {
                        Trouble(waiting)
                    } else if item.steps.isEmpty {
                        Typing().opacity(item.status == .queued ? 0.4 : 1).padding(.leading, 6).padding(.vertical, 12)
                    }
                }
                #if os(macOS)
                .padding(.horizontal, 24)
                #else
                .padding(.horizontal, 20)
                #endif
                .padding(.vertical, 12)
                .readingColumn()
            }
            .keepsPlace()
            // Opens on Max's words, as a thread is read from where it began.
            .defaultScrollAnchor(.top)
            .scrollEdgeEffectHidden(true, for: .bottom)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                Group {
                    if item.asking != nil {
                        VStack(alignment: .leading, spacing: 0) {
                            // What he said into it was not heard: it goes when he tries again.
                            if let unheard { Trouble(unheard).padding(.horizontal, 20) }
                            Composer(draft: $draft, attachments: nil, send: { text, _ in
                                unheard = nil
                                return await actions.answer(item, text)
                            }, stop: { _ in }, failed: { unheard = $0 })
                        }
                    } else if item.isActive {
                        Button("停下") {
                            stopping = true
                            Task {
                                await actions.stop(item)
                                stopping = false
                            }
                        }
                        .buttonStyle(FootStyle())
                        .disabled(stopping)
                    }
                }
                .fadesAbove()
            }
        }
    }

    private struct Asked: View {
        let item: Item

        var body: some View {
            Side(mine: true) {
                VStack(alignment: .trailing, spacing: 5) {
                    if !item.ownImages.isEmpty { MessageImages(names: item.ownImages) }
                    ForEach(item.files, id: \.self) { FileChip(name: $0.name, size: $0.sizeText) }
                    if !item.words.isEmpty {
                        Bubble(mine: true) { Text(item.words).lineSpacing(5).textSelection(.enabled) }.text(.body)
                    }
                }
            }
        }
    }
}

/// What a background task did, one short line each after a faint dot; the one it is on is in ink, after a blue one.
private struct Steps: View {
    let steps: [Step]
    let current: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                let lit = current && index == steps.count - 1
                HStack(spacing: 14) {
                    Circle().fill(lit ? Tokens.accent : Tokens.ink.opacity(0.25)).frame(width: lit ? 9 : 5, height: lit ? 9 : 5).frame(width: 9)
                    Text(step.line).lineLimit(1).truncationMode(.middle).foregroundStyle(lit ? .primary : .secondary)
                }
            }
        }
        .text(.callout)
        .padding(.leading, 6)
        .padding(.vertical, 12)
    }
}

/// The one thing to do at the foot of a page, in words alone.
public struct FootStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .text(.body)
            .opacity(configuration.isPressed ? 0.5 : enabled ? 1 : 0.4)
            #if os(macOS)
            .padding(.horizontal, 34)
            .padding(.vertical, 30)
            .contentShape(.rect)
            .frame(maxWidth: .infinity, alignment: .leading)
            #else
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(.rect)
            #endif
    }
}
