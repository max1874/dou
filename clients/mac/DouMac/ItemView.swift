import AppKit
import DouKit
import SwiftUI

/// One exchange in the conversation (`DESIGN.md`, "大刀阔斧"): what Max said in a bubble on the right, Dou's answer in a
/// bubble on the left, and under it what backs the answer (the lines it drew on, the web pages) and the notes it changed.
/// How Dou got there (its steps, how long it took) is in the bubble's tooltip, never a line of the conversation.
struct ItemView: View {
    @Environment(Model.self) private var model
    let item: Item

    var body: some View {
        let jobs = model.conversation.schedule?.jobs ?? []
        switch (item.kind, item.entrance) {
        case (.notice, .schedule):
            let scheduled = Scheduled(item, jobs: jobs)
            DouSays(caption: scheduled.caption) {
                Bubble(copy: scheduled.text) { ReplyText(text: scheduled.text, inBubble: true) }
            }
        case (.notice, _):
            Text(item.text)
                .douFont(12)
                .foregroundStyle(.faint)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case (_, .schedule):
            let scheduled = Scheduled(item, jobs: jobs)
            DouSays(caption: scheduled.caption ?? scheduled.name, instruction: item.scheduleInstruction) { Answer(item: item) }
        default:
            VStack(spacing: 12) {
                Prompt(item: item)
                Answer(item: item)
            }
        }
    }
}

/// What a message Dou sent on its schedule says about itself: which job, when it comes round, and how late it went out.
struct Scheduled {
    /// The job's name as 定时任务 lists it, or what kind of message it is: "GitHub 涨星", "定时提醒".
    let name: String
    /// "GitHub 涨星 · 每周日 09:00 · 晚了 12 小时".
    let title: String
    /// The title, when it says more than "定时提醒": a one-off reminder needs no label over it.
    let caption: String?
    /// What was said, without the "（晚了 13 小时）" Feishu needs at its end.
    let text: String

    private static let lateness = /（(晚了 [^（）]+)）/

    init(_ item: Item, jobs: [Schedule.Job]) {
        var text = item.text
        var late: String?
        var when: String?
        if item.kind == .notice {
            if let match = text.firstMatch(of: Self.lateness), match.range.upperBound == text.endIndex {
                late = String(match.1)
                text.removeSubrange(match.range)
            }
        } else if let open = item.prompt.firstIndex(of: "（"), let close = item.prompt.range(of: "）：") {
            // "定时任务到点了（每周日 09:00（晚了 12 小时））：…"
            let inside = String(item.prompt[item.prompt.index(after: open)..<close.lowerBound])
            late = inside.firstMatch(of: Self.lateness).map { String($0.1) }
            when = inside.replacing(Self.lateness, with: "").trimmingCharacters(in: .whitespaces)
        }
        let said = item.kind == .notice ? text : item.scheduleInstruction
        // A job's text up to its first placeholder ({剩余天数}) is what every message it sends starts with.
        let job = jobs.first { job in
            let fixed = job.text.prefix { $0 != "{" }
            return !fixed.isEmpty && said.hasPrefix(fixed) && (when == nil || job.when == when)
        }
        name = job?.name ?? (item.kind == .notice ? "定时提醒" : "定时任务")
        // A one-off job's date is the time line's above it; only a repeating one says when it comes round.
        let rule = (when ?? job?.when).flatMap { $0.contains("每") ? $0 : nil }
        let extra = [rule, item.isScheduledTest ? "试跑" : late].compactMap { $0 }
        title = ([name] + extra).joined(separator: " · ")
        caption = job?.name != nil || !extra.isEmpty ? title : nil
        self.text = text
    }
}

/// Something Dou says on his own, under a small label saying what it is.
/// A scheduled task's caption opens what the job told Dou to do.
private struct DouSays<Content: View>: View {
    let caption: String?
    var instruction = ""
    @ViewBuilder var content: Content
    @State private var showsInstruction = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let caption {
                if instruction.isEmpty {
                    Text(caption).douFont(12).foregroundStyle(.faint).padding(.leading, 6)
                } else {
                    Button { withMotion(.expand) { showsInstruction.toggle() } } label: {
                        HStack(spacing: 4) {
                            Text(caption)
                            Image(systemName: "chevron.right")
                                .douFont(8.5, weight: .semibold)
                                .rotationEffect(.degrees(showsInstruction ? 90 : 0))
                        }
                        .douFont(12)
                        .foregroundStyle(.faint)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 6)
                    .help(showsInstruction ? "收起这个定时任务的指令" : "看这个定时任务让 Dou 做什么")
                }
                if showsInstruction {
                    Text(instruction)
                        .douFont(13)
                        .foregroundStyle(.sub)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frame(maxWidth: 580, alignment: .leading)
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.line, lineWidth: 1))
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.reveal)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Dou's side of the conversation: a bubble as wide as what it holds, up to most of the column.
/// Its tooltip and 复制 cover the bubble itself, not the empty width beside a short one.
private struct Bubble<Content: View>: View {
    var help = ""
    var copy = ""
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bubble, in: .rect(cornerRadius: 18, style: .continuous))
            .help(help)
            .contextMenu { if !copy.isEmpty { CopyButton(text: copy) } }
            .frame(maxWidth: 580, alignment: .leading)
    }
}

private struct CopyButton: View {
    let text: String

    var body: some View {
        Button("复制", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }
}

private struct Prompt: View {
    let item: Item

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let quote = item.quote {
                Text(quote.line)
                    .douFont(12)
                    .foregroundStyle(.faint)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.trailing, 6)
            }
            if !item.ownImages.isEmpty {
                MessageImages(names: item.ownImages)
            }
            if !item.files.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(item.files, id: \.self) { FileChip(name: $0.name, size: $0.sizeText) }
                }
            }
            if !item.words.isEmpty {
                Text(item.words)
                    .douFont(15)
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .foregroundStyle(.ink)
                    .background(.mine, in: .rect(cornerRadius: 18, style: .continuous))
            }
        }
        .frame(maxWidth: 460, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct MessageImages: View {
    let names: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(names, id: \.self) { MessageImageThumbnail(name: $0) }
        }
    }
}

/// A file sent, or about to be: its name and size, in a chip like those under Dou's answers.
struct FileChip: View {
    let name: String
    let size: String

    var body: some View {
        ChipBody(label: Label { Text(name) + Text("  " + size).foregroundStyle(.sub) } icon: { Image(systemName: "doc") },
                 interactive: false)
    }
}

private struct MessageImageThumbnail: View {
    @Environment(Model.self) private var model
    let name: String
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        ZStack {
            if let image {
                // 160 high, as wide as the picture is up to 240, so a screenshot is not cropped to a portrait.
                let size = image.size
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.height > 0 ? min(240, max(90, 160 * size.width / size.height)) : 120, height: 160)
                    .clipShape(shape)
            } else if failed {
                Label("图片不可用", systemImage: "photo")
                    .douFont(12)
                    .foregroundStyle(.sub)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.frameBg, in: .rect(cornerRadius: 10, style: .continuous))
            } else {
                shape
                    .fill(.frameBg)
                    .frame(width: 120, height: 160)
                    .overlay(ProgressView().controlSize(.small))
            }
        }
        .transition(.opacity)
        .motion(.presence, value: image != nil || failed)
        .task(id: name) {
            if let data = await model.conversation.imageData(name), let decoded = NSImage(data: data) {
                image = decoded
            } else {
                failed = true
            }
        }
    }
}

/// Dou's answer to a task: the bubble, then the lines it drew on and the chips for what it changed and the pages it read.
private struct Answer: View {
    @Environment(Model.self) private var model
    let item: Item
    /// Sent again: the new attempt is its own message below, so the button goes away.
    @State private var retried = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Bubble(help: item.steps.isEmpty ? "" : item.stepsLine, copy: item.text) { content }
            if !item.citations.isEmpty {
                Quotes(citations: item.citations)
            }
            // What the changes did ("已加定时任务 · 每月 5 日 08:00 · …"), once done; while running the last one is his status.
            let events = item.status == .running ? [] : item.events
            if !item.changes.isEmpty || !item.links.isEmpty || !events.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(events, id: \.self) { event in
                        ChipBody(label: Label(event, systemImage: "checkmark"), interactive: false).help(event)
                    }
                    if !item.changes.isEmpty { ChangeChips(item: item) }
                    if !item.links.isEmpty { SourcesPill(links: item.links) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(.swap, value: item.status)
    }

    @ViewBuilder private var content: some View {
        switch item.status {
        case .queued:
            Text("排着队，前面的做完就做").douFont(14).foregroundStyle(.sub)
        case .running:
            VStack(alignment: .leading, spacing: 8) {
                Thinking(item: item)
                if !item.text.isEmpty { ReplyText(text: item.text, inBubble: true) }
            }
        case .done:
            ReplyText(text: item.text.isEmpty ? "做完了。" : item.text, inBubble: true)
        case .stopped:
            VStack(alignment: .leading, spacing: 6) {
                if !item.text.isEmpty { ReplyText(text: item.text, inBubble: true) }
                Text("已停止").douFont(13).foregroundStyle(.sub)
            }
        case .unfinished:
            VStack(alignment: .leading, spacing: 8) {
                Label("没做完：\(item.text)", systemImage: "exclamationmark.triangle")
                    .douFont(14)
                    .foregroundStyle(.dangerFg)
                if item.retryable && !retried {
                    Button("再试一次") {
                        retried = true
                        Task { if !(await model.send(item.prompt, topic: item.topic)) { retried = false } }
                    }
                    .buttonStyle(ChipStyle())
                }
            }
        }
    }
}

/// What Dou is doing, said in his bubble while he does it: the step he is on, or what he is waiting for.
private struct Thinking: View {
    let item: Item

    private var status: String {
        if item.background { return "在后台做，做完告诉你" }
        if let waiting = item.events.last { return waiting }
        return item.steps.last?.line ?? (item.text.isEmpty ? "在想…" : "在写…")
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(.sub).frame(width: 7, height: 7).breathing()
            Text(status).lineLimit(1).contentTransition(.opacity).motion(.swap, value: status)
        }
        .douFont(14)
        .foregroundStyle(.sub)
    }
}

/// A small rounded button under a bubble: a note Dou changed, the web pages he read, 撤销, 再试一次.
private struct ChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ChipBody(label: configuration.label, pressed: configuration.isPressed)
    }
}

/// A chip's face; one that is not a button, such as what a change did, takes no hover.
private struct ChipBody<Content: View>: View {
    let label: Content
    var pressed = false
    var interactive = true
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        label
            .labelStyle(ChipLabel())
            .douFont(12.5)
            .foregroundStyle(.ink)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(hovered && interactive && enabled ? .selected : .frameBg, in: .capsule)
            .contentShape(.capsule)
            .opacity(pressed ? 0.6 : enabled ? 1 : 0.5)
            .onHover { hovered = $0 }
            .motion(.press, value: hovered)
    }
}

private struct ChipLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.douFont(11).foregroundStyle(.sub)
            configuration.title
        }
    }
}

/// The notes Dou changed, one chip each, which open the note; 撤销 beside them while the change can still be undone.
private struct ChangeChips: View {
    @Environment(Model.self) private var model
    let item: Item
    @State private var confirmsUndo = false
    @State private var undoing = false

    private func name(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    // The agent words an undone change's commit "已撤销，提交 …".
    private var undone: Bool { item.commit.hasPrefix("已撤销") }

    var body: some View {
        ForEach(item.changes, id: \.self) { path in
            Button { model.inspect(.note(path: path, line: nil)) } label: {
                Label(undone ? "已撤销 \(name(path))" : name(path), systemImage: undone ? "arrow.uturn.backward" : "doc.text")
            }
            .buttonStyle(ChipStyle())
            .help(item.commit.isEmpty ? path : "\(path)\n\(item.commit)")
        }
        if item.undoable && !undone {
            Button { confirmsUndo = true } label: {
                Label(undoing ? "正在撤销" : "撤销", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(ChipStyle())
            .disabled(undoing)
            .confirmationDialog("撤销这次改动？", isPresented: $confirmsUndo) {
                Button("撤销", role: .destructive) {
                    undoing = true
                    Task {
                        await model.undo(item)
                        undoing = false
                    }
                }
            } message: {
                Text("\(item.changes.map(name).joined(separator: "、")) 会回到 Dou 改之前的样子。")
            }
        }
    }
}

private struct SourcesPill: View {
    let links: [WebLink]
    @State private var isPresented = false
    @Environment(\.openURL) private var openURL

    private var label: String {
        guard let first = links.first else { return "网页来源" }
        return links.count == 1 ? first.site : "\(first.site) 等 \(links.count) 个网页"
    }

    var body: some View {
        Button { isPresented.toggle() } label: { Label(label, systemImage: "globe") }
            .buttonStyle(ChipStyle())
            .accessibilityLabel("查看 \(links.count) 个网页来源")
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(links) { link in
                            Button {
                                if let url = URL(string: link.url) { openURL(url) }
                                isPresented = false
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(link.title.isEmpty ? link.site : link.title)
                                        .douFont(13, weight: .medium)
                                        .foregroundStyle(.ink)
                                        .lineLimit(2)
                                    Text(link.site).douFont(12).foregroundStyle(.sub).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(width: 320)
                .frame(maxHeight: 340)
            }
    }
}

/// The answer's sources as the lines themselves, highlighted the way Max would mark them in his notes: the proof is the thing
/// to read, not a file name. The first two show; the rest wait behind one chip. Clicking one opens the note at that line.
private struct Quotes: View {
    let citations: [Citation]
    @State private var showsAll = false

    var body: some View {
        let unique = citations.reduce(into: [Citation]()) { if !$0.contains($1) { $0.append($1) } }
        let shown = showsAll ? unique : Array(unique.prefix(2))
        VStack(alignment: .leading, spacing: 6) {
            ForEach(shown) { QuoteCard(citation: $0).transition(.reveal) }
            if unique.count > 2 {
                Button(showsAll ? "收起" : "还有 \(unique.count - 2) 处出处") { withMotion(.expand) { showsAll.toggle() } }
                    .buttonStyle(ChipStyle())
            }
        }
    }
}

private struct QuoteCard: View {
    @Environment(Model.self) private var model
    @State private var hovered = false
    let citation: Citation

    var body: some View {
        let note = ((citation.path as NSString).lastPathComponent as NSString).deletingPathExtension
        let quote = Markdown.plainSummary(citation.quote)
        Button { model.inspect(.note(path: citation.path, line: citation.line)) } label: {
            VStack(alignment: .leading, spacing: 6) {
                if !quote.isEmpty {
                    Text(quote)
                        .douFont(14)
                        .foregroundStyle(.ink)
                        .lineSpacing(5)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .textRenderer(Marker(color: hovered ? .markedHover : .marked))
                }
                Label("\(note) · 第 \(citation.line) 行", systemImage: "doc.text")
                    .labelStyle(ChipLabel())
                    .douFont(12)
                    .foregroundStyle(.sub)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: 580, alignment: .leading)
            .background(hovered ? .selected : .frameBg, in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .motion(.press, value: hovered)
        .help(citation.path)
        .accessibilityLabel("出处：\(citation.path) 第 \(citation.line) 行：\(citation.quote)")
    }
}
