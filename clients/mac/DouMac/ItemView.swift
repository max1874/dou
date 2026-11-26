import AppKit
import DouKit
import SwiftUI

/// One exchange in the conversation (`DESIGN.md`, "划线"): Max's message in a soft bubble, Dou's reply unboxed beneath it, the
/// lines it drew on highlighted as they stand in the notes, and what it did or changed as quiet lines with 查看 and 撤销.
/// When it was said hangs in the margin, where the window has one.
struct ItemView: View {
    @Environment(\.hasMargin) private var hasMargin
    let item: Item

    var body: some View {
        // The day stands in the heading above, so the margin gives the hour alone.
        let time = hasMargin ? nil : item.at.short
        switch (item.kind, item.entrance) {
        case (.notice, .schedule):
            VStack(alignment: .leading, spacing: 6) {
                ScheduleMeta(label: "定时提醒", time: time, instruction: nil)
                ReplyText(text: item.text)
            }
            .marginTime(item.at)
        case (.notice, _):
            EventLine(text: item.text)
        case (_, .schedule):
            VStack(alignment: .leading, spacing: 8) {
                ScheduleMeta(
                    label: item.isScheduledTest ? "定时任务试跑" : "定时任务",
                    time: time,
                    instruction: item.scheduleInstruction
                )
                Reply(item: item)
                ForEach(item.events, id: \.self) { EventLine(text: $0) }
                if !item.changes.isEmpty { ChangeCard(item: item) }
            }
            .copyUnderPointer(item)
            .marginTime(item.at)
        default:
            VStack(alignment: .leading, spacing: 18) {
                Prompt(item: item)
                Reply(item: item)
                ForEach(item.events, id: \.self) { EventLine(text: $0) }
                if !item.changes.isEmpty { ChangeCard(item: item) }
            }
            .copyUnderPointer(item)
            // Beside the first line of the bubble, which sits lower than a plain line.
            .marginTime(item.at, from: item.entrance == .app ? nil : item.entrance.label, top: item.prompt.isEmpty ? 0 : 11)
        }
    }
}

extension EnvironmentValues {
    /// Whether the conversation has room beside its column for the hour each thing was said.
    @Entry var hasMargin = false
}

private extension Item {
    func copyReply() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private extension View {
    /// Copying is for the reply under the pointer, so its button waits there, in the gap below the exchange, and takes no
    /// room. The pointer can travel down to it without leaving.
    func copyUnderPointer(_ item: Item) -> some View {
        modifier(CopyUnderPointer(item: item))
    }

    /// The hour this was said, and where it came from when not from an app, hung in the margin beside the row.
    func marginTime(_ at: Date, from entrance: String? = nil, top: CGFloat = 0) -> some View {
        modifier(MarginTime(at: at, entrance: entrance, top: top))
    }
}

private struct CopyUnderPointer: ViewModifier {
    /// The gap between two rows of the conversation.
    private static let gap: CGFloat = 28
    let item: Item
    @State private var hovered = false
    @State private var copied = false

    func body(content: Content) -> some View {
        content
            .padding(.bottom, Self.gap)
            .overlay(alignment: .bottomLeading) {
                if item.status == .done, !item.text.isEmpty {
                    Button {
                        item.copyReply()
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                            .font(.system(size: 12.5, weight: .light))
                            .foregroundStyle(copied ? .okFg : .sub)
                            .motion(.swap, value: copied)
                    }
                    .buttonStyle(.coss(.ghost, size: .icon))
                    .help(copied ? "已复制" : "复制回复")
                    .accessibilityLabel("复制回复")
                    .opacity(hovered || copied ? 1 : 0)
                    .offset(x: -8)
                    .motion(.press, value: hovered)
                }
            }
            .onHover { hovered = $0 }
            .padding(.bottom, -Self.gap)
    }
}

private struct MarginTime: ViewModifier {
    @Environment(\.hasMargin) private var hasMargin
    let at: Date
    let entrance: String?
    let top: CGFloat

    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading) {
            if hasMargin {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(at.clock).monospacedDigit()
                    if let entrance { Text(entrance) }
                }
                .douFont(12)
                .foregroundStyle(.faint)
                .fixedSize()
                .frame(width: ConversationView.margin - 24, alignment: .trailing)
                .offset(x: -ConversationView.margin, y: top)
                .accessibilityHidden(true)
            }
        }
    }
}

private struct ScheduleMeta: View {
    let label: String
    /// Left out when the margin already gives it.
    let time: String?
    let instruction: String?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let instruction, !instruction.isEmpty {
                Button { withMotion(.expand) { expanded.toggle() } } label: {
                    header(expandable: true)
                }
                .buttonStyle(.plain)
                .help(expanded ? "收起任务指令" : "查看任务指令")
                if expanded {
                    Text(Markdown.inlinePlain(instruction))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.sub)
                        .lineSpacing(2.5)
                        .textSelection(.enabled)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(.line).frame(width: 2)
                        }
                        .transition(.reveal)
                }
            } else {
                header(expandable: false)
            }
        }
    }

    private func header(expandable: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "clock").font(.system(size: 10))
            Text(time.map { "\(label) · \($0)" } ?? label).monospacedDigit()
            if expandable {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
        }
        .douFont(12.5)
        .foregroundStyle(.faint)
        .contentShape(.rect)
    }
}

/// Something Dou did ("已加定时任务 · …"), said quietly in the flow of the conversation.
private struct EventLine: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "checkmark")
            .labelStyle(QuietLabel())
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct QuietLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            configuration.icon.font(.system(size: 10.5, weight: .semibold))
            configuration.title
        }
        .douFont(13)
        .foregroundStyle(.sub)
    }
}

private struct Prompt: View {
    @Environment(\.hasMargin) private var hasMargin
    let item: Item

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if item.entrance != .app, !hasMargin {
                Text("\(item.entrance.label) · \(item.at.short)")
                    .douFont(12)
                    .foregroundStyle(.faint)
                    .monospacedDigit()
                    .padding(.trailing, 4)
            }
            if let quote = item.quote {
                Text(quote.line)
                    .douFont(12.5)
                    .foregroundStyle(.sub)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.trailing, 4)
            }
            if !item.ownImages.isEmpty {
                MessageImages(names: item.ownImages)
            }
            if !item.prompt.isEmpty {
                Text(item.prompt)
                    .douFont(15.5)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .foregroundStyle(.ink)
                    .background(.bubble, in: .rect(cornerRadius: 18, style: .continuous))
            }
        }
        .frame(maxWidth: 500, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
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
    @Environment(Model.self) private var model
    let name: String
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220, maxHeight: 200)
                    .clipShape(shape)
            } else if failed {
                Label("图片不可用", systemImage: "photo")
                    .font(.system(size: 12))
                    .foregroundStyle(.sub)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.frameBg, in: .rect(cornerRadius: 10, style: .continuous))
            } else {
                shape
                    .fill(.frameBg)
                    .frame(width: 120, height: 90)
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

private struct Reply: View {
    @Environment(Model.self) private var model
    let item: Item
    /// Sent again: the new attempt is its own message below, so the button goes away.
    @State private var retried = false
    @State private var showingSources = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch item.status {
            case .queued:
                Text("排队中").font(.system(size: 13)).foregroundStyle(.sub)
            case .running:
                Thinking(item: item)
                if !item.text.isEmpty { ReplyText(text: item.text).padding(.top, 4) }
            case .done, .stopped, .unfinished:
                if !item.steps.isEmpty { StepsFold(item: item) }
                if item.status == .unfinished {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Label("未完成：\(item.text)", systemImage: "exclamationmark.triangle")
                            .font(.system(size: 13.5))
                            .foregroundStyle(.dangerFg)
                        if item.retryable && !retried {
                            Button("再试一次") {
                                retried = true
                                Task { if !(await model.send(item.prompt, topic: item.topic)) { retried = false } }
                            }
                            .buttonStyle(LinkLike())
                        }
                    }
                } else if !item.text.isEmpty {
                    ReplyText(text: item.text)
                }
                if item.status == .stopped {
                    Text("已停止").font(.system(size: 13)).foregroundStyle(.sub)
                }
            }
            if !item.citations.isEmpty {
                Quotes(citations: item.citations).padding(.top, 4)
            }
            if !item.links.isEmpty {
                SourcesPill(links: item.links, isPresented: $showingSources).padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(.swap, value: item.status)
        .contextMenu {
            if !item.text.isEmpty {
                Button("复制回复", systemImage: "doc.on.doc") { item.copyReply() }
            }
        }
    }
}

private struct Thinking: View {
    let item: Item
    @State private var expanded = false

    private var statusText: String {
        if item.background { return "在后台做" }
        return item.steps.last?.line ?? (item.text.isEmpty ? "正在思考…" : "正在写…")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if item.steps.count > 1 { withMotion(.expand) { expanded.toggle() } }
            } label: {
                HStack(spacing: 7) {
                    Circle().fill(.ink).frame(width: 7, height: 7).breathing()
                    Text(statusText).lineLimit(1).contentTransition(.opacity).motion(.swap, value: statusText)
                    if item.steps.count > 1 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if expanded && item.steps.count > 1 {
                StepTimeline(steps: item.steps).transition(.reveal)
            }
        }
        .douFont(13.5)
        .foregroundStyle(.sub)
    }
}

private struct StepsFold: View {
    let item: Item
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withMotion(.expand) { isExpanded.toggle() } } label: {
                HStack(spacing: 4) {
                    Text(item.stepsLine).monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if isExpanded {
                StepTimeline(steps: item.steps).transition(.reveal)
            }
        }
        .douFont(13.5)
        .foregroundStyle(.sub)
        .padding(.bottom, 2)
    }
}

private struct StepTimeline: View {
    let steps: [Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                HStack(spacing: 8) {
                    Image(systemName: step.symbolName)
                        .font(.system(size: 11))
                        .foregroundStyle(.faint)
                        .frame(width: 14)
                    Text(step.line)
                        .font(.system(size: 12))
                        .foregroundStyle(.sub)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.leading, 12)
        .padding(.vertical, 2)
        .overlay(alignment: .leading) {
            Rectangle().fill(.line).frame(width: 1.5).padding(.leading, 3)
        }
    }
}

private struct SourcesPill: View {
    @State private var hovered = false
    let links: [WebLink]
    @Binding var isPresented: Bool
    @Environment(\.openURL) private var openURL

    private var label: String {
        guard let first = links.first else { return "网页来源" }
        return links.count == 1 ? first.site : "\(first.site) 等 \(links.count) 个网页来源"
    }

    var body: some View {
        Button { isPresented.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe").font(.system(size: 11)).foregroundStyle(.sub)
                Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(.ink).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(hovered ? .selected : .frameBg, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .motion(.press, value: hovered)
        .accessibilityLabel("查看 \(links.count) 个网页来源")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                Text("网页来源")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.sub)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                CossSeparator()
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(links) { link in
                            Button {
                                if let url = URL(string: link.url) { openURL(url) }
                                isPresented = false
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "globe")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.sub)
                                        .frame(width: 24, height: 24)
                                        .background(.frameBg, in: .circle)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(link.title.isEmpty ? link.site : link.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(.ink)
                                            .lineLimit(2)
                                        Text(link.site)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.sub)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.faint)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .frame(width: 320)
            .frame(maxHeight: 340)
            .background(.surface)
        }
    }
}

/// The answer's sources as the lines themselves, highlighted the way Max would mark them in his notes: the proof is the thing
/// to read, not a file name. The first few show; the rest wait behind one button. Clicking one opens the note at that line,
/// where the same line carries the same mark.
private struct Quotes: View {
    let citations: [Citation]
    @State private var showsAll = false

    var body: some View {
        let unique = citations.reduce(into: [Citation]()) { if !$0.contains($1) { $0.append($1) } }
        let shown = showsAll ? unique : Array(unique.prefix(2))
        VStack(alignment: .leading, spacing: 14) {
            ForEach(shown) { QuoteBlock(citation: $0).transition(.reveal) }
            if unique.count > 2 {
                Button(showsAll ? "收起" : "还有 \(unique.count - 2) 处出处") { withMotion(.expand) { showsAll.toggle() } }
                    .buttonStyle(.coss(.ghost, size: .xs))
            }
        }
    }
}

private struct QuoteBlock: View {
    @Environment(Model.self) private var model
    @State private var hovered = false
    let citation: Citation

    var body: some View {
        let note = ((citation.path as NSString).lastPathComponent as NSString).deletingPathExtension
        let quote = Markdown.plainSummary(citation.quote)
        Button { model.inspect(.note(path: citation.path, line: citation.line)) } label: {
            VStack(alignment: .leading, spacing: 7) {
                if !quote.isEmpty {
                    Text(quote)
                        .douFont(14.5)
                        .foregroundStyle(.ink)
                        .lineSpacing(6)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .textRenderer(Marker(color: hovered ? .markedHover : .marked))
                }
                Text("来自你的笔记 · \(Text(note).fontWeight(.medium).foregroundStyle(.ink)) · 第 \(citation.line) 行")
                    .douFont(12.5)
                    .foregroundStyle(.sub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .motion(.press, value: hovered)
        .help(citation.path)
        .accessibilityLabel("出处：\(citation.path) 第 \(citation.line) 行：\(citation.quote)")
    }
}

/// What Dou changed in the notes, as one quiet line: the files, then 查看 and 撤销. The commit is in the tooltip.
private struct ChangeCard: View {
    @Environment(Model.self) private var model
    let item: Item
    @State private var confirmsUndo = false
    @State private var undoing = false

    private var files: String {
        item.changes.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }.joined(separator: "、")
    }
    // The agent words an undone change's commit "已撤销，提交 …".
    private var undone: Bool { item.commit.hasPrefix("已撤销") }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Label {
                undone ? Text("已撤销对 \(files) 的改动") : Text("改了 \(Text(files).fontWeight(.medium).foregroundStyle(.ink))")
            } icon: {
                Image(systemName: undone ? "arrow.uturn.backward" : "pencil")
            }
                .labelStyle(QuietLabel())
                .lineLimit(1)
                .contentTransition(.opacity)
                .help(item.commit)
            if item.changes.count == 1 {
                Button("查看") { model.inspect(.note(path: item.changes[0], line: nil)) }
                    .buttonStyle(LinkLike())
            } else {
                Menu("查看") {
                    ForEach(item.changes, id: \.self) { path in
                        Button(path) { model.inspect(.note(path: path, line: nil)) }
                    }
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(LinkLike())
                .fixedSize()
            }
            if item.undoable {
                Button(undoing ? "正在撤销" : "撤销") { confirmsUndo = true }
                    .buttonStyle(LinkLike())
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
                        Text("\(files) 会回到 Dou 改之前的样子。")
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(.swap, value: [undone, undoing])
    }
}

/// An underlined word that acts, for actions inside a sentence-like line.
private struct LinkLike: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .douFont(13, weight: .medium)
            .foregroundStyle(.ink)
            .underline(color: CossPalette.inputLine)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .motion(.press, value: configuration.isPressed)
            .contentShape(.rect)
    }
}
