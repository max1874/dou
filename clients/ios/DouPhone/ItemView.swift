import DouKit
import SwiftUI
import UIKit

/// One entry of the conversation: Max's message in a bubble and Dou's reply beneath it without one, then what the reply
/// changed; or a centred event line for what happened without Max asking.
struct ItemView: View {
    let item: Item
    let open: (NoteReference) -> Void

    var body: some View {
        switch (item.kind, item.entrance) {
        case (.notice, .schedule):
            VStack(alignment: .leading, spacing: 6) {
                ScheduleMeta(label: "定时提醒", time: item.at.short, instruction: nil)
                MarkdownText(item.text)
                    .font(.dou(15))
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
                    time: item.at.short,
                    instruction: item.scheduleInstruction
                )
                ReplyView(item: item, open: open)
                ForEach(item.events, id: \.self) { EventLine(text: $0) }
                if !item.changes.isEmpty { ChangeCard(item: item, open: open) }
            }
        default:
            VStack(alignment: .leading, spacing: 28) {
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
                Button { withAnimation(.snappy) { expanded.toggle() } } label: {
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
    let item: Item

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let place = item.entrance.place {
                Text("\(place) · \(item.at.short)")
                    .font(.dou(11.5))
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
                    .font(.dou(15))
                    .lineSpacing(2.5)
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(Color.bubble, in: .rect(cornerRadius: 21))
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
    let item: Item
    let open: (NoteReference) -> Void
    @State private var copied = false
    @State private var showingSources = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if item.isInConversation {
                Thinking(steps: item.steps)
            } else if item.status == .running {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    Text("在后台进行")
                }
                .font(.dou(13.5))
                .foregroundStyle(Color.sub)
            } else if !item.steps.isEmpty {
                StepsLine(item: item)
            }
            if let state {
                Text(state).font(.dou(13)).foregroundStyle(Color.sub)
            }
            if !item.text.isEmpty {
                MarkdownText(item.text)
                    .font(.dou(15))
                    .lineSpacing(4)
                    .foregroundStyle(item.status == .unfinished ? Color.sub : .ink)
                    .textSelection(.enabled)
                    .contextMenu {
                        Button("复制回复", systemImage: "doc.on.doc", action: copy)
                    }
            }
            if !item.citations.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(Array(item.citations.enumerated()), id: \.element.id) { index, citation in
                        // A citation of the same note as the one before it shows only its line, as ":36".
                        let short = index > 0 && item.citations[index - 1].path == citation.path
                        CitationCapsule(citation: citation, short: short, first: index == 0) {
                            open(NoteReference(path: citation.path, line: citation.line))
                        }
                    }
                }
                .padding(.top, 6)
            }
            if (item.status == .done && !item.text.isEmpty) || !item.links.isEmpty {
                HStack(spacing: 14) {
                    if item.status == .done && !item.text.isEmpty {
                        Button(action: copy) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.dou(14.5, .light))
                                .foregroundStyle(copied ? Color.ok : Color.sub)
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

/// Live tool/thinking status (ChatGPT style): clean pulsing indicator + current step, expandable when multiple steps ran.
private struct Thinking: View {
    let steps: [Step]
    @State private var expanded = false

    private var current: Step? { steps.last }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if steps.count > 1 { withAnimation(.snappy) { expanded.toggle() } }
            } label: {
                HStack(spacing: 8) {
                    TimelineView(.periodic(from: .now, by: 0.7)) { context in
                        let pulse = Int(context.date.timeIntervalSinceReferenceDate / 0.7).isMultiple(of: 2)
                        Circle()
                            .fill(Color.ink)
                            .frame(width: 8, height: 8)
                            .opacity(pulse ? 0.9 : 0.3)
                            .animation(.easeInOut(duration: 0.6), value: pulse)
                    }
                    Text(current?.label ?? "正在思考…")
                        .lineLimit(1)
                    if steps.count > 1 {
                        Image(systemName: "chevron.right")
                            .font(.dou(10, .semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if expanded && steps.count > 1 {
                StepTimeline(steps: steps)
            }
        }
        .font(.dou(13.5))
        .foregroundStyle(Color.sub)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(current.map { "Dou 正在\($0.label)" } ?? "Dou 正在思考")
    }
}

/// The steps of a finished task, folded into one line with a trailing chevron (ChatGPT "Thought / Searched ›" style).
private struct StepsLine: View {
    let item: Item
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text(item.lookups)
                    Image(systemName: "chevron.right")
                        .font(.dou(10, .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if expanded {
                StepTimeline(steps: item.steps)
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
                    Text(step.label)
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
        guard let first = links.first else { return "来源" }
        return links.count == 1 ? first.site : "\(first.site) 等 \(links.count) 个来源"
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
        .buttonStyle(.plain)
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
            .navigationTitle("来源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
    }
}

private struct CitationCapsule: View {
    let citation: Citation
    let short: Bool
    /// The first citation is the answer's main source, so its outline is drawn in ink.
    let first: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: short ? ":\(citation.line)" : "\(citation.path.fileName):\(citation.line)")
                .font(.dou(12.5, .medium))
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Color.bubble, in: .capsule)
                .overlay { if first { Capsule().strokeBorder(Color.ink.opacity(0.35), lineWidth: 0.75) } }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(citation.path) 第 \(citation.line) 行")
        .accessibilityHint(citation.quote)
    }
}

/// The notes a task changed and what became of them in git, with a way to look and, while it can, to undo.
private struct ChangeCard: View {
    let item: Item
    let open: (NoteReference) -> Void
    @Environment(Conversation.self) private var conversation
    @State private var undoing = false
    @State private var error: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil").font(.dou(13)).foregroundStyle(Color.sub)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.changes.map(\.fileName).joined(separator: "、"))
                    .font(.dou(13, .semibold))
                    .foregroundStyle(Color.ink)
                if !item.commit.isEmpty { Text(item.commit).font(.dou(12)).foregroundStyle(Color.sub) }
                if let error { Text(error).font(.dou(12)).foregroundStyle(.red) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if item.changes.count == 1 {
                Button("查看") { open(NoteReference(path: item.changes[0])) }
            } else {
                Menu("查看") {
                    ForEach(item.changes, id: \.self) { path in Button(path) { open(NoteReference(path: path)) } }
                }
            }
            if item.undoable {
                Button("撤销", action: undo).disabled(undoing).rehearsal("撤销", undo)
            }
        }
        .buttonStyle(.pill)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.card, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.line) }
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

/// Something that happened without Max asking, centred and grey.
private struct EventLine: View {
    let text: String

    var body: some View {
        Text("\(Text(Image(systemName: "clock")).font(.dou(10))) \(text)")
            .font(.dou(12))
            .foregroundStyle(Color.sub)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

extension NoteReference {
    init(path: String) { self.init(path: path, line: nil) }
}
