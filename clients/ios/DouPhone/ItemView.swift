import DouKit
import SwiftUI
import UIKit

/// One exchange in the conversation (`DESIGN.md`, "大刀阔斧"): what Max said in a bubble on the right, Dou's answer in a
/// bubble on the left, and under it only what backs the answer (the lines it drew on, the web pages) and what it changed.
/// How Dou got there (his steps, how long it took) heads the bubble's context menu, never a line of the conversation.
struct ItemView: View {
    @Environment(Conversation.self) private var conversation
    let item: Item
    let open: (NoteReference) -> Void

    var body: some View {
        let jobs = conversation.schedule?.jobs ?? []
        switch (item.kind, item.entrance) {
        case (.notice, .schedule):
            let scheduled = Scheduled(item, jobs: jobs)
            DouSays(caption: scheduled.caption) {
                Bubble(copy: scheduled.text) { MarkdownText(scheduled.text, inBubble: true) }
            }
        case (.notice, _):
            Text(item.text)
                .font(.dou(12.5))
                .foregroundStyle(Color.faint)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case (_, .schedule):
            let scheduled = Scheduled(item, jobs: jobs)
            DouSays(caption: scheduled.caption ?? scheduled.name, instruction: item.scheduleInstruction) {
                Answer(item: item, open: open)
            }
        default:
            VStack(spacing: 12) {
                Prompt(item: item)
                Answer(item: item, open: open)
            }
        }
    }
}

/// Something Dou says on his own, under a small label saying what it is. A scheduled task's label opens what the job told
/// Dou to do.
private struct DouSays<Content: View>: View {
    let caption: String?
    var instruction = ""
    @ViewBuilder var content: Content
    @State private var showsInstruction = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let caption {
                Group {
                    if instruction.isEmpty {
                        Text(caption)
                    } else {
                        Button { withMotion(.expand) { showsInstruction.toggle() } } label: {
                            HStack(spacing: 4) {
                                Text(caption)
                                Image(systemName: "chevron.right")
                                    .font(.dou(9, .semibold))
                                    .rotationEffect(.degrees(showsInstruction ? 90 : 0))
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .font(.dou(12.5))
                .foregroundStyle(Color.faint)
                .padding(.leading, 6)
                if showsInstruction {
                    Text(Markdown.inlinePlain(instruction))
                        .font(.dou(13.5))
                        .foregroundStyle(Color.sub)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.line) }
                        .padding(.trailing, bubbleGap)
                        .transition(.reveal)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Room left beside Dou's bubble and the lines it quotes, so his side never spans the whole screen.
private let bubbleGap: CGFloat = 40

/// Dou's side of the conversation: a bubble as wide as what it holds, short of the far edge. Pressed and held, it offers 复制
/// under how Dou got there.
private struct Bubble<Content: View>: View {
    var steps = ""
    var copy = ""
    @ViewBuilder var content: Content

    var body: some View {
        content
            .font(.dou(16))
            .lineSpacing(3)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.bubble, in: .rect(cornerRadius: 20, style: .continuous))
            .contentShape(.contextMenuPreview, .rect(cornerRadius: 20, style: .continuous))
            .contextMenu {
                if !steps.isEmpty { Text(steps) }
                if !copy.isEmpty {
                    Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = copy }
                }
            }
            .padding(.trailing, bubbleGap)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Prompt: View {
    let item: Item

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let quote = item.quote {
                Text(quote.line)
                    .font(.dou(12.5))
                    .foregroundStyle(Color.faint)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.trailing, 6)
            }
            if !item.ownImages.isEmpty {
                MessageImages(names: item.ownImages)
            }
            if !item.files.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(item.files.indices, id: \.self) { index in
                        FileChip(name: item.files[index].name, size: item.files[index].sizeText)
                    }
                }
            }
            if !item.words.isEmpty {
                Text(item.words)
                    .font(.dou(16))
                    .lineSpacing(3)
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.mine, in: .rect(cornerRadius: 20, style: .continuous))
                    .textSelection(.enabled)
            }
        }
        .padding(.leading, 48)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// A file sent or about to be sent: its name and size, and in the composer a × that takes it back out.
struct FileChip: View {
    let name: String
    let size: String
    var remove: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc").font(.dou(12)).foregroundStyle(Color.sub)
            Text(name).truncationMode(.middle)
            Text(size).foregroundStyle(Color.sub).fixedSize()
            if let remove {
                Button("去掉", systemImage: "xmark", action: remove)
                    .labelStyle(.iconOnly)
                    .font(.dou(10, .semibold))
                    .foregroundStyle(Color.sub)
                    .frame(width: 22, height: 22)
                    .contentShape(.rect)
            }
        }
        .chip()
    }
}

private struct MessageImages: View {
    let names: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(names.indices, id: \.self) { index in
                MessageImageThumbnail(name: names[index]).id(names[index])
            }
        }
    }
}

private struct MessageImageThumbnail: View {
    @Environment(Conversation.self) private var conversation
    let name: String
    @State private var image: UIImage?
    @State private var failed = false
    @State private var opened = false

    var body: some View {
        Group {
            if let image {
                Button { opened = true } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 190, maxHeight: 190)
                        .clipShape(.rect(cornerRadius: 18))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("看大图")
            } else if failed {
                Label("图片不可用", systemImage: "photo")
                    .font(.dou(12))
                    .foregroundStyle(Color.sub)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.card, in: .rect(cornerRadius: 10))
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.card)
                    .frame(width: 110, height: 84)
                    .overlay { ProgressView() }
            }
        }
        .motion(.presence, value: image)
        .fullScreenCover(isPresented: $opened) { if let image { ImageViewer(image: image) } }
        .task(id: name) {
            if let data = await conversation.imageData(name), let decoded = UIImage(data: data) {
                image = decoded
            } else {
                failed = true
            }
        }
    }
}

/// Dou's answer to a task: the bubble, then the lines it drew on and the chips for what it changed and the pages it read.
private struct Answer: View {
    @Environment(Conversation.self) private var conversation
    let item: Item
    let open: (NoteReference) -> Void
    /// Sent again: the new attempt is its own message below, so the button goes away.
    @State private var retried = false
    @State private var retryError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Bubble(steps: item.steps.isEmpty ? "" : item.stepsLine, copy: item.text) { content }
            if !item.citations.isEmpty {
                Quotes(citations: item.citations, open: open)
            }
            // What the changes did ("已加定时任务 · 每月 5 日 08:00 · …"), once done; while running the last one is his status.
            let events = item.status == .running ? [] : item.events
            if !item.changes.isEmpty || !item.links.isEmpty || !events.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(events, id: \.self) { Label($0, systemImage: "checkmark").chip() }
                    if !item.changes.isEmpty { ChangeChips(item: item, open: open) }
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
            Text("排着队，前面的做完就做").foregroundStyle(Color.sub)
        case .running:
            VStack(alignment: .leading, spacing: 8) {
                Thinking(item: item)
                if !item.text.isEmpty { MarkdownText(item.text, verbatim: item.verbatim != nil, inBubble: true) }
            }
        case .done:
            MarkdownText(item.text.isEmpty ? "做完了。" : item.text, verbatim: item.verbatim != nil, inBubble: true)
        case .stopped:
            VStack(alignment: .leading, spacing: 6) {
                if !item.text.isEmpty { MarkdownText(item.text, verbatim: item.verbatim != nil, inBubble: true) }
                Text("已停止").font(.dou(13.5)).foregroundStyle(Color.sub)
            }
        case .unfinished:
            VStack(alignment: .leading, spacing: 8) {
                Label("没做完：\(item.text)", systemImage: "exclamationmark.triangle")
                    .font(.dou(15))
                    .foregroundStyle(Color.danger)
                if item.retryable && !retried {
                    Button("再试一次") {
                        retried = true
                        retryError = nil
                        Task {
                            do { try await conversation.retry(item) }
                            catch { retryError = error.localizedDescription; retried = false }
                        }
                    }
                    .buttonStyle(ChipStyle())
                }
                if let retryError { Text(retryError).font(.dou(12.5)).foregroundStyle(Color.danger) }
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
            Circle().fill(Color.sub).frame(width: 7, height: 7).breathing()
            Text(status).lineLimit(1).contentTransition(.opacity).motion(.swap, value: status)
        }
        .font(.dou(14.5))
        .foregroundStyle(Color.sub)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Dou \(status)")
    }
}

extension View {
    /// A small rounded thing under a bubble or in the composer: what a change did, a note Dou changed, the web pages he
    /// read, a file, 撤销, 再试一次.
    func chip() -> some View {
        labelStyle(ChipLabel())
            .font(.dou(13))
            .foregroundStyle(Color.ink)
            .lineLimit(1)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Color.card, in: .capsule)
            .contentShape(.capsule)
    }
}

private struct ChipLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.dou(11.5)).foregroundStyle(Color.sub)
            configuration.title
        }
    }
}

private struct ChipStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .chip()
            .opacity(configuration.isPressed ? 0.6 : enabled ? 1 : 0.5)
            .motion(.press, value: configuration.isPressed)
    }
}

/// The notes Dou changed, one chip each, which open the note; 撤销 beside them while the change can still be undone.
private struct ChangeChips: View {
    @Environment(Conversation.self) private var conversation
    let item: Item
    let open: (NoteReference) -> Void
    @State private var confirmsUndo = false
    @State private var undoing = false
    @State private var error: String?

    // The agent words an undone change's commit "已撤销，提交 …".
    private var undone: Bool { item.commit.hasPrefix("已撤销") }

    var body: some View {
        ForEach(item.changes, id: \.self) { path in
            Button { open(NoteReference(path: path)) } label: {
                Label(undone ? "已撤销 \(path.noteName)" : path.noteName, systemImage: undone ? "arrow.uturn.backward" : "doc.text")
            }
            .buttonStyle(ChipStyle())
        }
        if item.undoable && !undone {
            Button { confirmsUndo = true } label: {
                Label(undoing ? "正在撤销" : "撤销", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(ChipStyle())
            .disabled(undoing)
            .rehearsal("撤销", undo)
            .confirmationDialog("撤销这次改动？", isPresented: $confirmsUndo, titleVisibility: .visible) {
                Button("撤销", role: .destructive, action: undo)
            } message: {
                Text("\(item.changes.map(\.noteName).joined(separator: "、")) 会回到 Dou 改之前的样子。")
            }
        }
        if let error {
            Text(error).font(.dou(12.5)).foregroundStyle(Color.danger)
        }
    }

    /// The chips update from the item's event once the revert is committed.
    private func undo() {
        undoing = true
        error = nil
        Task {
            do { try await conversation.undo(item) } catch { self.error = error.localizedDescription }
            undoing = false
        }
    }
}

/// The web pages an answer read, as one chip that opens them in a sheet.
private struct SourcesPill: View {
    let links: [WebLink]
    @State private var isPresented = false

    private var label: String {
        guard let first = links.first else { return "网页来源" }
        return links.count == 1 ? first.site : "\(first.site) 等 \(links.count) 个网页"
    }

    var body: some View {
        Button { isPresented = true } label: { Label(label, systemImage: "globe") }
            .buttonStyle(ChipStyle())
            .accessibilityLabel("查看 \(links.count) 个网页来源")
            .sheet(isPresented: $isPresented) {
                SourcesSheet(links: links)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Color.canvas)
            }
    }
}

/// Every cited web page with its full title and domain.
private struct SourcesSheet: View {
    let links: [WebLink]
    @Environment(\.openURL) private var openURL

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
            .toolbar { CloseItem() }
        }
    }
}

/// The answer's sources as the lines themselves, highlighted the way Max would mark them in his notes: the proof is the thing
/// to read, not a file name. The first two show; the rest wait behind one chip. Tapping one opens the note at that line,
/// where the same line carries the same mark.
private struct Quotes: View {
    let citations: [Citation]
    let open: (NoteReference) -> Void
    @State private var showsAll = false

    var body: some View {
        let unique = citations.reduce(into: [Citation]()) { if !$0.contains($1) { $0.append($1) } }
        let shown = showsAll ? unique : Array(unique.prefix(2))
        VStack(alignment: .leading, spacing: 6) {
            ForEach(shown, id: \.self) { citation in
                QuoteCard(citation: citation) { open(NoteReference(citation)) }
                    .transition(.reveal)
            }
            if unique.count > 2 {
                Button(showsAll ? "收起" : "还有 \(unique.count - 2) 处出处") { withMotion(.expand) { showsAll.toggle() } }
                    .buttonStyle(ChipStyle())
            }
        }
    }
}

private struct QuoteCard: View {
    let citation: Citation
    let action: () -> Void

    var body: some View {
        let quote = Markdown.plainSummary(citation.quote)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                if !quote.isEmpty {
                    Text(quote)
                        .font(.dou(15))
                        .foregroundStyle(Color.ink)
                        .lineSpacing(5)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .textRenderer(Marker(color: .marked))
                }
                Label("\(citation.path.noteName) · 第 \(citation.line) 行", systemImage: "doc.text")
                    .labelStyle(ChipLabel())
                    .font(.dou(12.5))
                    .foregroundStyle(Color.sub)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Color.card, in: .rect(cornerRadius: 16, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.surface)
        .padding(.trailing, bubbleGap)
        .accessibilityLabel("出处：\(citation.path) 第 \(citation.line) 行")
        .accessibilityHint(citation.quote)
    }
}

extension NoteReference {
    init(path: String) { self.init(path: path, line: nil) }
}
