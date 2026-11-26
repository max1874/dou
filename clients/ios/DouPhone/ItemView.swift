import DouKit
import SwiftUI
import UIKit

/// One entry of the conversation (`DESIGN.md`, "划线"): Max's message in a bubble and Dou's reply beneath it without one,
/// the lines it drew on highlighted as they stand in the notes, then what it did or changed as quiet lines.
struct ItemView: View {
    let item: Item
    let open: (NoteReference) -> Void

    var body: some View {
        switch (item.kind, item.entrance) {
        case (.notice, .schedule):
            VStack(alignment: .leading, spacing: 6) {
                ScheduleMeta(label: "定时提醒", time: item.at.clock, instruction: nil)
                MarkdownText(item.text)
                    .font(.dou(16))
                    .lineSpacing(4)
                    .foregroundStyle(Color.ink)
                    .textSelection(.enabled)
            }
        case (.notice, _):
            EventLine(text: item.text)
        case (_, .schedule):
            VStack(alignment: .leading, spacing: 8) {
                ScheduleMeta(
                    label: item.isScheduledTest ? "定时任务试跑" : "定时任务",
                    time: item.at.clock,
                    instruction: item.scheduleInstruction
                )
                ReplyView(item: item, open: open)
                ForEach(item.events, id: \.self) { EventLine(text: $0) }
                if !item.changes.isEmpty { ChangeCard(item: item, open: open) }
            }
        default:
            VStack(alignment: .leading, spacing: 22) {
                PromptBubble(item: item)
                ReplyView(item: item, open: open)
                ForEach(item.events, id: \.self) { EventLine(text: $0) }
                if !item.changes.isEmpty { ChangeCard(item: item, open: open) }
            }
        }
    }
}

private struct ScheduleMeta: View {
    let label: String
    let time: String
    let instruction: String?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let instruction, !instruction.isEmpty {
                Button { withMotion(.expand) { expanded.toggle() } } label: {
                    header(expandable: true)
                }
                .buttonStyle(.plain)
                if expanded {
                    Text(Markdown.inlinePlain(instruction))
                        .font(.dou(12.5))
                        .foregroundStyle(Color.sub)
                        .lineSpacing(2.5)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.card, in: .rect(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.line) }
                        .transition(.reveal)
                }
            } else {
                header(expandable: false)
            }
        }
    }

    private func header(expandable: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "clock")
                .font(.dou(10))
            Text("\(label) · \(time)")
            if expandable {
                Image(systemName: "chevron.right")
                    .font(.dou(8.5, .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
        }
        .font(.dou(11.5))
        .foregroundStyle(Color.faint)
        .contentShape(.rect)
    }
}

private struct PromptBubble: View {
    @Environment(Conversation.self) private var conversation
    let item: Item

    /// The phone shows every channel in one conversation, so a channel's messages say which one (the Mac shows one at a time).
    private var header: String? {
        let channel = item.topic.flatMap { id in conversation.topics.first { $0.id == id }?.name }
        let parts = [channel, item.entrance.place].compactMap { $0 }
        return parts.isEmpty ? nil : (parts + [item.at.clock]).joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let header {
                Text(header)
                    .font(.dou(12))
                    .foregroundStyle(Color.faint)
                    .padding(.trailing, 4)
            }
            if let quote = item.quote {
                Text(quote.line)
                    .font(.dou(12.5))
                    .foregroundStyle(Color.sub)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.trailing, 4)
            }
            if !item.ownImages.isEmpty {
                MessageImages(names: item.ownImages)
            }
            if !item.prompt.isEmpty {
                Text(item.prompt)
                    .font(.dou(16))
                    .lineSpacing(2.5)
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.bubble, in: .rect(cornerRadius: 20))
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 48)
    }
}

private struct MessageImages: View {
    let names: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(names, id: \.self) { name in
                MessageImageThumbnail(name: name)
            }
        }
    }
}

private struct MessageImageThumbnail: View {
    @Environment(Conversation.self) private var conversation
    let name: String
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 190, maxHeight: 190)
                    .clipShape(.rect(cornerRadius: 18))
            } else if failed {
                Label("图片不可用", systemImage: "photo")
                    .font(.dou(12))
                    .foregroundStyle(Color.sub)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.card, in: .rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.line) }
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.card)
                    .frame(width: 110, height: 84)
                    .overlay { ProgressView() }
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line) }
            }
        }
        .motion(.presence, value: image)
        .task(id: name) {
            if let data = await conversation.imageData(name), let decoded = UIImage(data: data) {
                image = decoded
            } else {
                failed = true
            }
        }
    }
}

private struct ReplyView: View {
    @Environment(Conversation.self) private var conversation
    let item: Item
    let open: (NoteReference) -> Void
    /// Sent again: the new attempt is its own message below, so the button goes away.
    @State private var retried = false
    @State private var copied = false
    @State private var showingSources = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if item.isInConversation {
                Thinking(steps: item.steps)
            } else if item.status == .running {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    Text("在后台做")
                }
                .font(.dou(13.5))
                .foregroundStyle(Color.sub)
            } else if !item.steps.isEmpty {
                StepsLine(item: item)
            }
            if let state {
                HStack(spacing: 14) {
                    Text(state).foregroundStyle(Color.sub).contentTransition(.opacity)
                    if item.retryable && !retried {
                        Button("再试一次") {
                            retried = true
                            Task { do { _ = try await conversation.send(item.prompt, topic: item.topic) } catch { retried = false } }
                        }
                        .foregroundStyle(Color.ink)
                    }
                }
                .font(.dou(13))
                .transition(.opacity)
            }
            if !item.text.isEmpty {
                MarkdownText(item.text)
                    .font(.dou(16))
                    .lineSpacing(4)
                    .foregroundStyle(item.status == .unfinished ? Color.sub : .ink)
                    .textSelection(.enabled)
                    .contextMenu {
                        Button("复制回复", systemImage: "doc.on.doc", action: copy)
                    }
            }
            if !item.citations.isEmpty {
                Quotes(citations: item.citations, open: open).padding(.top, 6)
            }
            if (item.status == .done && !item.text.isEmpty) || !item.links.isEmpty {
                HStack(spacing: 14) {
                    if item.status == .done && !item.text.isEmpty {
                        Button(action: copy) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.dou(14.5, .light))
                                .copyFeedback(copied)
                                .frame(width: 24, height: 24, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("复制回复")
                    }
                    if !item.links.isEmpty {
                        SourcesPill(links: item.links) { showingSources = true }
                    }
                }
                .padding(.top, 8)
            }
        }
        // On the stack that stays, so the state line fading in as the task ends is seen by the animation.
        .motion(.swap, value: state)
        .sheet(isPresented: $showingSources) {
            SourcesSheet(links: item.links)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.canvas)
        }
    }

    private func copy() {
        UIPasteboard.general.string = item.text
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }

    /// Statuses that need words; a running task shows what it is doing instead.
    private var state: String? {
        switch item.status {
        case .queued: "排队中"
        case .stopped: "已停止"
        case .unfinished: "未完成"
        case .running, .done: nil
        }
    }
}

/// Live tool/thinking status (ChatGPT style): a breathing dot + current step, expandable when multiple steps ran.
private struct Thinking: View {
    let steps: [Step]
    @State private var expanded = false

    private var current: Step? { steps.last }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if steps.count > 1 { withMotion(.expand) { expanded.toggle() } }
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(Color.ink).frame(width: 8, height: 8).breathing()
                    Text(current?.line ?? "正在思考…")
                        .lineLimit(1)
                        .contentTransition(.opacity)
                    if steps.count > 1 {
                        Image(systemName: "chevron.right")
                            .font(.dou(10, .semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                }
                .contentShape(.rect)
                .motion(.swap, value: current?.line)
            }
            .buttonStyle(.plain)
            if expanded && steps.count > 1 {
                StepTimeline(steps: steps).transition(.reveal)
            }
        }
        .font(.dou(13.5))
        .foregroundStyle(Color.sub)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(current.map { "Dou 正在\($0.line)" } ?? "Dou 正在思考")
    }
}

/// The steps of a finished task, folded into one line with a trailing chevron (ChatGPT "Thought / Searched ›" style).
private struct StepsLine: View {
    let item: Item
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withMotion(.expand) { expanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text(item.stepsLine)
                    Image(systemName: "chevron.right")
                        .font(.dou(10, .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if expanded {
                StepTimeline(steps: item.steps).transition(.reveal)
            }
        }
        .font(.dou(13.5))
        .foregroundStyle(Color.sub)
        .padding(.bottom, 2)
    }
}

/// Vertical activity timeline for tool calls: clean hairline rail + semantic icons + compact subjects.
private struct StepTimeline: View {
    let steps: [Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                HStack(spacing: 8) {
                    Image(systemName: step.symbolName)
                        .font(.dou(11))
                        .foregroundStyle(Color.faint)
                        .frame(width: 14)
                    Text(step.line)
                        .font(.dou(12.5))
                        .foregroundStyle(Color.sub)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.leading, 12)
        .padding(.vertical, 2)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.line)
                .frame(width: 1.5)
                .padding(.leading, 3)
        }
    }
}

/// Compact ChatGPT-style "Sources" capsule sitting inline on the reply action row.
private struct SourcesPill: View {
    let links: [WebLink]
    let action: () -> Void

    private var label: String {
        guard let first = links.first else { return "网页来源" }
        return links.count == 1 ? first.site : "\(first.site) 等 \(links.count) 个网页来源"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "globe")
                    .font(.dou(11.5))
                    .foregroundStyle(Color.sub)
                Text(label)
                    .font(.dou(12.5, .medium))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(Color.bubble, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.surface)
        .accessibilityLabel("查看 \(links.count) 个网页来源")
    }
}

/// Native bottom sheet listing every cited webpage with its full title and domain (ChatGPT Sources drawer).
private struct SourcesSheet: View {
    let links: [WebLink]
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(links) { link in
                    Button {
                        if let url = URL(string: link.url) { openURL(url) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "globe")
                                .font(.dou(14))
                                .foregroundStyle(Color.sub)
                                .frame(width: 28, height: 28)
                                .background(Color.bubble, in: .circle)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(link.title.isEmpty ? link.site : link.title)
                                    .font(.dou(14.5, .medium))
                                    .foregroundStyle(Color.ink)
                                    .lineLimit(2)
                                Text(link.site)
                                    .font(.dou(12.5))
                                    .foregroundStyle(Color.sub)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.right")
                                .font(.dou(11, .medium))
                                .foregroundStyle(Color.faint)
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Color.canvas)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.canvas)
            .navigationTitle("网页来源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
    }
}

/// The answer's sources as the lines themselves, highlighted the way Max would mark them in his notes: two show, the rest
/// fold out behind one button; tapping one opens the note at that line, where the same line carries the same mark.
private struct Quotes: View {
    let citations: [Citation]
    let open: (NoteReference) -> Void
    @State private var showsAll = false

    var body: some View {
        let unique = citations.reduce(into: [Citation]()) { if !$0.contains($1) { $0.append($1) } }
        let shown = showsAll ? unique : Array(unique.prefix(2))
        VStack(alignment: .leading, spacing: 14) {
            ForEach(shown) { citation in
                let quote = Markdown.plainSummary(citation.quote)
                Button { open(NoteReference(path: citation.path, line: citation.line)) } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        if !quote.isEmpty {
                            Text(quote)
                                .font(.dou(15.5))
                                .foregroundStyle(Color.ink)
                                .lineSpacing(6)
                                .lineLimit(4)
                                .multilineTextAlignment(.leading)
                                .textRenderer(Marker(color: .marked))
                        }
                        Text("来自你的笔记 · \(Text(citation.path.noteName).fontWeight(.medium).foregroundStyle(Color.ink)) · 第 \(citation.line) 行")
                            .font(.dou(13))
                            .foregroundStyle(Color.sub)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.surface)
                .accessibilityLabel("出处：\(citation.path) 第 \(citation.line) 行")
                .accessibilityHint(citation.quote)
                .transition(.reveal)
            }
            if unique.count > 2 {
                Button(showsAll ? "收起" : "还有 \(unique.count - 2) 处出处") { withMotion(.expand) { showsAll.toggle() } }
                    .font(.dou(13, .medium))
                    .foregroundStyle(Color.sub)
                    .contentTransition(.opacity)
            }
        }
    }
}

/// What a task changed in the notes, as one quiet line: the files, then 查看 and, while it can, 撤销.
private struct ChangeCard: View {
    let item: Item
    let open: (NoteReference) -> Void
    @Environment(Conversation.self) private var conversation
    @State private var undoing = false
    @State private var confirmsUndo = false
    @State private var error: String?

    private var files: String { item.changes.map(\.noteName).joined(separator: "、") }
    // The agent words an undone change's commit "已撤销，提交 …".
    private var undone: Bool { item.commit.hasPrefix("已撤销") }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                QuietLine(
                    text: undone ? Text("已撤销对 \(files) 的改动") : Text("改了 \(Text(files).fontWeight(.medium).foregroundStyle(Color.ink))"),
                    symbol: undone ? "arrow.uturn.backward" : "pencil"
                )
                    .lineLimit(1)
                    .layoutPriority(-1)
                    .contentTransition(.opacity)
                if item.changes.count == 1 {
                    Button("查看") { open(NoteReference(path: item.changes[0])) }
                } else {
                    Menu("查看") {
                        ForEach(item.changes, id: \.self) { path in Button(path) { open(NoteReference(path: path)) } }
                    }
                }
                if item.undoable {
                    Button("撤销") { confirmsUndo = true }
                        .disabled(undoing)
                        .rehearsal("撤销", undo)
                        .confirmationDialog("撤销这次改动？", isPresented: $confirmsUndo, titleVisibility: .visible) {
                            Button("撤销", role: .destructive, action: undo)
                        } message: {
                            Text("\(files) 会回到 Dou 改之前的样子。")
                        }
                }
            }
            .buttonStyle(.linkLike)
            .motion(.swap, value: undone)
            if let error { Text(error).font(.dou(12)).foregroundStyle(.red) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The card updates from the item's event once the revert is committed.
    private func undo() {
        undoing = true
        error = nil
        Task {
            do { try await conversation.undo(item) } catch { self.error = error.localizedDescription }
            undoing = false
        }
    }
}

/// Something Dou did ("已加定时任务 · …"), said quietly in the flow of the conversation.
private struct EventLine: View {
    let text: String

    var body: some View {
        QuietLine(text: Text(text), symbol: "checkmark").frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct QuietLine: View {
    let text: Text
    let symbol: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.dou(11, .semibold))
            text
        }
        .font(.dou(14))
        .foregroundStyle(Color.sub)
    }
}

/// An underlined word that acts, for actions inside a sentence-like line.
private struct LinkLikeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.dou(13.5, .medium))
            .foregroundStyle(Color.ink)
            .underline(color: Color.line)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .motion(.press, value: configuration.isPressed)
            .contentShape(.rect)
    }
}

private extension ButtonStyle where Self == LinkLikeButtonStyle {
    static var linkLike: LinkLikeButtonStyle { LinkLikeButtonStyle() }
}

extension NoteReference {
    init(path: String) { self.init(path: path, line: nil) }
}
