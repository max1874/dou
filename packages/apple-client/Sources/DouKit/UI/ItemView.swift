import SwiftUI

/// What a row of the conversation asks of the app around it: each platform opens a note or a picture in its own way.
public struct ConversationActions: Sendable {
    public var open: @MainActor @Sendable (Opened) -> Void = { _ in }
    public var viewPhoto: @MainActor @Sendable (ConversationPhoto) -> Void = { _ in }
    /// False when it could not be sent again.
    public var retry: @MainActor @Sendable (Item) async -> Bool = { _ in false }
    public var undo: @MainActor @Sendable (Item) async -> Void = { _ in }
    /// Why it failed, or nil.
    public var act: @MainActor @Sendable (Schedule.Job, JobAction) async -> String? = { _, _ in nil }

    public init() {}
}

public extension EnvironmentValues {
    @Entry var conversationActions = ConversationActions()
}

/// A picture of the conversation, decoded once: its thumbnail and the viewer show the same bytes.
public struct ConversationPhoto: Identifiable, @unchecked Sendable {
    public let name: String
    public let data: Data
    public let image: PlatformImage
    public var id: String { name }
}

/// One exchange: what Max said in a box across the column; what Dou answered as text to read under it, and under that the
/// note lines it came from, highlighted, then what it did. How Dou got there is the answer's tooltip, never a line.
public struct ItemView: View {
    @Environment(Conversation.self) private var conversation
    let item: Item

    public init(item: Item) { self.item = item }

    /// Where Dou's words start: in line with Max's inside their box.
    static let inset: CGFloat = 10

    public var body: some View {
        let jobs = conversation.schedule?.jobs ?? []
        switch (item.kind, item.entrance) {
        case (.notice, .schedule):
            let scheduled = Scheduled(item, jobs: jobs)
            Said(caption: scheduled.caption) {
                ReplyText(scheduled.text).contextMenu { Button("复制") { Pasteboard.copy(scheduled.text) } }
            }
        case (.notice, _):
            Text(item.text)
                .text(.caption)
                .foregroundStyle(.inkSoft)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case (_, .schedule):
            let scheduled = Scheduled(item, jobs: jobs)
            Said(caption: scheduled.caption ?? scheduled.name, instruction: item.scheduleInstruction) { Answer(item: item) }
        default:
            VStack(spacing: 14) {
                Prompt(item: item)
                Answer(item: item).padding(.horizontal, Self.inset)
            }
        }
    }
}

/// Something Dou says on his schedule, under a small line naming the job. A task's line opens what the job told him to do.
private struct Said<Content: View>: View {
    let caption: String?
    var instruction = ""
    @ViewBuilder var content: Content
    @State private var showsInstruction = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let caption {
                let label = Label(caption, icon: .clock).labelStyle(Compact()).text(.footnote).foregroundStyle(.inkSoft)
                if instruction.isEmpty {
                    label
                } else {
                    Button { withMotion(.expand) { showsInstruction.toggle() } } label: {
                        HStack(spacing: 4) {
                            label
                            Icon(.forward, size: 10)
                                .foregroundStyle(.inkFaint)
                                .rotationEffect(.degrees(showsInstruction ? 90 : 0))
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(showsInstruction ? "收起这个定时任务的指令" : "看这个定时任务让 Dou 做什么")
                }
                if showsInstruction {
                    Text(instruction)
                        .text(.footnote)
                        .foregroundStyle(.inkSoft)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) { Capsule().fill(.line).frame(width: 3) }
                        .transition(.reveal)
                }
            }
            content
        }
        .padding(.horizontal, ItemView.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Compact: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            configuration.title
        }
    }
}

/// What Max said, in the column Dou answers in: a raised box with a fine line round it, the way Grok Build sets what its
/// user asked (Max, 2026-12-03: "像 Grok 吧"). What came with the words sits above them, in line with the words.
private struct Prompt: View {
    let item: Item

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                if let quote = item.quote {
                    Text(quote.line).text(.caption).foregroundStyle(.inkSoft).lineLimit(1)
                }
                if !item.ownImages.isEmpty { MessageImages(names: item.ownImages) }
                if !item.files.isEmpty {
                    Flow(spacing: 6) {
                        ForEach(item.files, id: \.self) { FileChip(name: $0.name, size: $0.sizeText) }
                    }
                }
            }
            .padding(.horizontal, ItemView.inset)
            if !item.words.isEmpty {
                let box = RoundedRectangle(cornerRadius: Tokens.boxRadius, style: .continuous)
                Text(item.words)
                    .text(.body)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ItemView.inset)
                    .padding(.vertical, 8)
                    .background(.raised, in: box)
                    .overlay(box.strokeBorder(.lineSoft))
                    .shadow(color: .black.opacity(0.04), radius: 1, y: 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A file sent, or about to be: its name and size.
public struct FileChip: View {
    let name: String
    let size: String

    public init(name: String, size: String) {
        self.name = name
        self.size = size
    }

    public var body: some View {
        Label { Text(name) + Text("  " + size).foregroundStyle(.inkSoft) } icon: { Icon(.doc, size: 13) }
            .labelStyle(Compact())
            .text(.footnote)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quiet, in: .capsule)
    }
}

struct MessageImages: View {
    let names: [String]

    var body: some View {
        Flow(spacing: 6) {
            ForEach(names, id: \.self) { Thumbnail(name: $0) }
        }
    }
}

private struct Thumbnail: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    let name: String
    @State private var photo: ConversationPhoto?
    @State private var failed = false

    var body: some View {
        let height = Tokens.thumbnail
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            if let photo {
                // As wide as the picture is, within limits, so a screenshot is not cropped to a portrait.
                let size = photo.image.size
                Button { actions.viewPhoto(photo) } label: {
                    Image(platformImage: photo.image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.height > 0 ? min(height * 1.5, max(height * 0.56, height * size.width / size.height)) : height * 0.75, height: height)
                        .clipShape(shape)
                        // A screenshot is often the page's own colour; the edge says where it ends.
                        .overlay(shape.strokeBorder(.line))
                        .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("看大图")
            } else if failed {
                Label("图片不可用", icon: .photo).text(.footnote).foregroundStyle(.inkSoft)
            } else {
                shape.fill(.quiet).frame(width: height * 0.75, height: height).overlay { ProgressView().controlSize(.small) }
            }
        }
        .motion(.presence, value: photo != nil || failed)
        .task(id: name) {
            if let data = await conversation.imageData(name), let image = PlatformImage(data: data) {
                photo = ConversationPhoto(name: name, data: data, image: image)
                #if DEBUG
                if ProcessInfo.processInfo.environment["DOU_SHOW"] == "photo", let photo { actions.viewPhoto(photo) }
                #endif
            } else {
                failed = true
            }
        }
    }
}

private struct Answer: View {
    @Environment(\.conversationActions) private var actions
    let item: Item
    /// Sent again: the new attempt is its own message below, so the button goes away.
    @State private var retried = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
            if !item.citations.isEmpty { Quotes(citations: item.citations) }
            if item.status != .running, !item.events.isEmpty || !item.changes.isEmpty || !item.links.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    // What a change did ("已加定时任务 · 每月 5 日 08:00 · …"): nothing else confirms a schedule was read right.
                    ForEach(item.events, id: \.self) { event in
                        let parts = event.split(separator: " · ", maxSplits: 1).map(String.init)
                        step(parts[0], parts.count > 1 ? parts[1] : "").lineLimit(2)
                    }
                    if !item.changes.isEmpty || !item.links.isEmpty {
                        Flow(spacing: 16) {
                            Changes(item: item)
                            if !item.links.isEmpty { WebSources(links: item.links) }
                        }
                    }
                }
                .text(.footnote)
                .foregroundStyle(.inkSoft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(item.steps.isEmpty ? "" : item.stepsLine)
        .contextMenu { if !item.text.isEmpty { Button("复制") { Pasteboard.copy(item.text) } } }
        .motion(.swap, value: item.status)
    }

    @ViewBuilder private var content: some View {
        switch item.status {
        case .queued:
            Text("排着队，前面的做完就做").text(.body).foregroundStyle(.inkSoft)
        case .running:
            if !item.text.isEmpty { ReplyText(item.text, verbatim: item.verbatim) }
            Working(item: item)
        case .done:
            ReplyText(item.text.isEmpty ? "做完了。" : item.text, verbatim: item.verbatim)
        case .stopped:
            if !item.text.isEmpty { ReplyText(item.text, verbatim: item.verbatim) }
            Text("已停止").text(.footnote).foregroundStyle(.inkSoft)
        case .unfinished:
            Label("没做完：\(item.text)", icon: .warning, size: 15)
                .text(.body)
                .foregroundStyle(.danger)
                .textSelection(.enabled)
            if item.retryable && !retried {
                // Drawn like Max's own words, raised and lined: the system's bordered button is a heavier grey on each platform.
                Button {
                    retried = true
                    Task { if !(await actions.retry(item)) { retried = false } }
                } label: {
                    Text("再试一次").text(.callout, weight: .medium)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(.raised, in: .capsule)
                        .overlay(Capsule().strokeBorder(.line))
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// What Dou is doing, said while he does it: the step he is on, or what he waits for.
private struct Working: View {
    let item: Item

    private var status: String {
        if item.background { return "在后台做，做完告诉你" }
        if let waiting = item.events.last { return waiting }
        return item.steps.last?.line ?? (item.text.isEmpty ? "在想…" : "在写…")
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(.inkSoft).frame(width: 7, height: 7).breathing()
            Text(status).lineLimit(1).contentTransition(.opacity).motion(.swap, value: status)
        }
        .text(.body)
        .foregroundStyle(.inkSoft)
    }
}

/// A thing Dou did, in one line and without an icon: what he did a shade darker than what he did it to, as Grok Build
/// writes its steps ("Edited rate-limit.ts").
private func step(_ verb: String, _ rest: String) -> Text {
    Text("\(Text(verb).foregroundStyle(.inkStrong))\(rest.isEmpty ? "" : " " + rest)")
}

/// A quiet action under an answer: grey until the pointer or a finger is on it.
struct Quiet: ButtonStyle {
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(Compact())
            .foregroundStyle(hovered && enabled ? .ink : .inkSoft)
            .opacity(configuration.isPressed || !enabled ? 0.5 : 1)
            .contentShape(.rect)
            .onHover { hovered = $0 }
            .motion(.press, value: hovered)
    }
}

/// The notes Dou changed, each opening the note, and 撤销 while the change can still be undone.
private struct Changes: View {
    @Environment(\.conversationActions) private var actions
    let item: Item
    @State private var confirmsUndo = false
    @State private var undoing = false

    // The agent words an undone change's commit "已撤销，提交 …".
    private var undone: Bool { item.commit.hasPrefix("已撤销") }

    var body: some View {
        ForEach(item.changes, id: \.self) { path in
            Button { actions.open(.note(NoteReference(path: path))) } label: {
                undone ? step("已撤销", "对 \(path.noteName) 的改动") : step("改了", path.noteName)
            }
            .buttonStyle(Quiet())
            .help(item.commit.isEmpty ? path : "\(path)\n\(item.commit)")
        }
        if item.undoable && !undone {
            Button(undoing ? "正在撤销" : "撤销") { confirmsUndo = true }
                .buttonStyle(Quiet())
                .disabled(undoing)
                .confirmationDialog("撤销这次改动？", isPresented: $confirmsUndo) {
                    Button("撤销", role: .destructive) {
                        undoing = true
                        Task {
                            await actions.undo(item)
                            undoing = false
                        }
                    }
                } message: {
                    Text("\(item.changes.map(\.noteName).joined(separator: "、")) 会回到 Dou 改之前的样子。")
                }
        }
    }
}

private struct WebSources: View {
    let links: [WebLink]
    @State private var isPresented = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        let first = links[0].site
        Button { isPresented = true } label: {
            step("看了", links.count == 1 ? first : "\(first) 等 \(links.count) 个网页")
        }
        .buttonStyle(Quiet())
        .accessibilityLabel("查看 \(links.count) 个网页来源")
        .popover(isPresented: $isPresented) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(links) { link in
                        Button {
                            if let url = URL(string: link.url) { openURL(url) }
                            isPresented = false
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(link.title.isEmpty ? link.site : link.title).text(.footnote, weight: .medium).lineLimit(2)
                                Text(link.site).text(.caption).foregroundStyle(.inkSoft)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .frame(idealWidth: 320, maxHeight: 360)
            .presentationCompactAdaptation(.sheet)
        }
    }
}

/// Where the answer came from: the note lines themselves, marked as Max would mark them. The first two show; the rest wait
/// behind one line. Each opens its note at that line.
private struct Quotes: View {
    @Environment(\.conversationActions) private var actions
    let citations: [Citation]
    @State private var showsAll = false

    var body: some View {
        let unique = citations.reduce(into: [Citation]()) { if !$0.contains($1) { $0.append($1) } }
        VStack(alignment: .leading, spacing: 12) {
            ForEach(showsAll ? unique : Array(unique.prefix(2))) { citation in
                Button { actions.open(.note(NoteReference(citation))) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        let quote = Markdown.plainSummary(citation.quote)
                        if !quote.isEmpty {
                            Text(quote)
                                .text(.body)
                                .lineSpacing(5)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                                .textRenderer(Marker())
                                .padding(.horizontal, 3)
                        }
                        Text("\(citation.path.noteName) · 第 \(citation.line) 行").text(.footnote).foregroundStyle(.inkSoft)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(citation.path)
                .accessibilityLabel("出处：\(citation.path) 第 \(citation.line) 行：\(citation.quote)")
                .transition(.reveal)
            }
            if unique.count > 2 {
                Button(showsAll ? "收起" : "还有 \(unique.count - 2) 处出处") { withMotion(.expand) { showsAll.toggle() } }
                    .buttonStyle(Quiet())
                    .text(.footnote)
            }
        }
    }
}

public extension String {
    /// A note as citations name it: "投资", not "Money/投资.md".
    var noteName: String { ((self as NSString).lastPathComponent as NSString).deletingPathExtension }
    /// The folder a note is in, or nothing at the top.
    var noteFolder: String { (self as NSString).deletingLastPathComponent }
}
