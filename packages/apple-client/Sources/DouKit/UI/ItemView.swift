import SwiftUI

/// What a row of the conversation asks of the app around it: each platform opens a note or a picture in its own way.
public struct ConversationActions: Sendable {
    public var open: @MainActor @Sendable (Opened) -> Void = { _ in }
    public var viewPhoto: @MainActor @Sendable (ConversationPhoto) -> Void = { _ in }
    /// Takes a message's pictures out of Dou: into Photos on the iPhone, onto the pasteboard on the Mac.
    public var keepPhotos: @MainActor @Sendable ([ConversationPhoto]) async -> Void = { _ in }
    /// False when it could not be sent again.
    public var retry: @MainActor @Sendable (Item) async -> Bool = { _ in false }
    public var stop: @MainActor @Sendable (Item) async -> Void = { _ in }
    public var undo: @MainActor @Sendable (Item) async -> Void = { _ in }
    /// Max's answer to what a background task asked; false when it was not taken.
    public var answer: @MainActor @Sendable (Item, String) async -> Bool = { _, _ in false }
    /// Why it failed, or nil.
    public var act: @MainActor @Sendable (Schedule.Job, JobAction) async -> String? = { _, _ in nil }

    public init() {}
}

public extension EnvironmentValues {
    @Entry var conversationActions = ConversationActions()
}

/// The two sides of the conversation: Dou's words on the quiet field, Max's in the reverse of the page.
struct Bubble<Content: View>: View {
    let mine: Bool
    @ViewBuilder var content: Content

    var body: some View {
        let inner = content
            .padding(.horizontal, BubbleSize.across)
            .padding(.top, BubbleSize.above)
            .padding(.bottom, BubbleSize.above + 1)
        let shape = RoundedRectangle(cornerRadius: BubbleSize.radius, style: .continuous)
        if mine {
            inner
                .foregroundStyle(Tokens.onMine, Tokens.onMine.opacity(0.6), Tokens.onMine.opacity(0.42))
                .tint(Tokens.onMine)
                .background(Tokens.mine, in: shape)
        } else {
            inner.background(Tokens.field, in: shape)
        }
    }
}

enum BubbleSize {
    #if os(macOS)
    static let radius: CGFloat = 18, across: CGFloat = 15, above: CGFloat = 10, share: CGFloat = 0.8
    #else
    static let radius: CGFloat = 21, across: CGFloat = 17, above: CGFloat = 12, share: CGFloat = 0.86
    #endif
}

/// Stands what one of them said at their own side, never wider than its share of the column.
struct Side: Layout {
    let mine: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: Tokens.column, height: 0)).width
        return CGSize(width: width, height: subviews.first?.sizeThatFits(.init(width: width * BubbleSize.share, height: nil)).height ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: mine ? bounds.maxX : bounds.minX, y: bounds.minY), anchor: mine ? .topTrailing : .topLeading,
                              proposal: .init(width: bounds.width * BubbleSize.share, height: nil))
    }
}

/// One exchange: what Max said on the right, what Dou answered on the left. Sources, changes and undo live in the message's
/// own menu, keeping the conversation to what was said.
public struct ItemView: View {
    @Environment(Conversation.self) private var conversation
    let item: Item

    public init(item: Item) { self.item = item }

    public var body: some View {
        let jobs = conversation.schedule?.jobs ?? []
        switch (item.kind, item.entrance) {
        case (.notice, .schedule):
            let scheduled = Scheduled(item, jobs: jobs)
            Said(scheduled) {
                Side(mine: false) {
                    Bubble(mine: false) { ReplyText(scheduled.text, fillsWidth: false) }
                        .messageMenu(Replying(id: item.id, from: .dou, text: scheduled.text))
                }
            }
        case (.notice, _):
            ScheduleChange(line: item.text)
                .text(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case (_, .schedule):
            Said(Scheduled(item, jobs: jobs)) { Answer(item: item) }
        default:
            VStack(spacing: Tokens.exchangeGap) {
                prompt
                // Gone to the background: its answer is said later, where and when it comes.
                if !item.threaded { Answer(item: item) }
            }
        }
    }
}

extension ItemView {
    /// Max's side alone.
    var prompt: some View { Prompt(item: item) }
}

/// Something Dou says on his schedule, under the job's name, which opens the job, or once that is gone, what it asked in full.
private struct Said<Content: View>: View {
    @Environment(\.conversationActions) private var actions
    private let scheduled: Scheduled
    private let content: Content
    @State private var whole = false

    init(_ scheduled: Scheduled, @ViewBuilder content: () -> Content) {
        self.scheduled = scheduled
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let caption = scheduled.caption {
                Button { if let job = scheduled.job { actions.open(.job(job)) } else { withMotion(.expand) { whole.toggle() } } } label: {
                    HStack(alignment: whole ? .top : .center, spacing: 5) {
                        Icon(.clock, size: 12)
                        Text(caption).lineLimit(whole ? nil : 1).multilineTextAlignment(.leading)
                    }
                    .text(.caption)
                    .foregroundStyle(.tertiary)
                }
                .buttonStyle(PressStyle())
                .padding(.leading, BubbleSize.across)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Prompt: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    let item: Item

    var body: some View {
        Asked(quote: item.quote, pictures: item.ownImages.isEmpty ? nil : MessageImages(names: item.ownImages),
              files: item.files, words: item.words, answering: item.asked, extra: item.ownImages.isEmpty ? [] : [keep]) {
            if item.threaded { ThreadLine(item: item) }
        }
    }

    private var keep: MenuAction {
        #if os(macOS)
        let title = "拷贝图片"
        #else
        let title = "存到照片"
        #endif
        return MenuAction(title: title) { [conversation, actions, names = item.ownImages] in
            Task {
                var photos: [ConversationPhoto] = []
                for name in names {
                    if let data = await conversation.imageData(name), let photo = ConversationPhoto(name: name, data: data) { photos.append(photo) }
                }
                await actions.keepPhotos(photos)
            }
        }
    }
}

/// What Max sent and Dou has not taken yet: his message as it will stand, faded.
struct OutgoingView: View {
    let message: Outgoing

    var body: some View {
        Asked(quote: message.quote, pictures: message.photos.isEmpty ? nil : Flow(spacing: 6) {
            ForEach(message.photos) { PhotoTile(photo: $0, alone: message.photos.count == 1) }
        }, files: message.files, words: message.words, answering: nil) {}
        .opacity(0.45)
        .transition(.opacity)
    }
}

/// Max's message: the message it answers, then his pictures and files, then his words, closer together than two messages are.
private struct Asked<Pictures: View, After: View>: View {
    let quote: Quote?
    let pictures: Pictures?
    let files: [SentFile]
    let words: String
    /// What 回复 on it answers; nil while it is still on its way.
    let answering: Replying?
    var extra: [MenuAction] = []
    @ViewBuilder var after: After

    var body: some View {
        Side(mine: true) {
            VStack(alignment: .trailing, spacing: 5) {
                VStack(alignment: .trailing, spacing: 5) {
                    if let quote {
                        Text(quote.line).text(.caption).foregroundStyle(.tertiary).lineLimit(1).padding(.horizontal, BubbleSize.across)
                    }
                    pictures
                    if !files.isEmpty {
                        Flow(spacing: 6) { ForEach(files, id: \.self) { FileChip(name: $0.name, size: $0.sizeText) } }
                    }
                    if !words.isEmpty {
                        Bubble(mine: true) { Found(words, mine: true).lineSpacing(5).textSelection(.enabled) }.text(.body)
                    }
                }
                .modifier(Answerable(answering: answering, extra: extra))
                after
            }
        }
    }
}

private struct Answerable: ViewModifier {
    let answering: Replying?
    let extra: [MenuAction]

    func body(content: Content) -> some View {
        if let answering { content.messageMenu(answering, extra: extra) } else { content }
    }
}

public extension EnvironmentValues {
    /// The words a search is for, marked wherever they are said.
    @Entry var searched: [String] = []
}

/// Plain words with what a search found in them marked.
struct Found: View {
    @Environment(\.searched) private var searched
    let text: AttributedString
    let mine: Bool

    init(_ text: String, mine: Bool) { self.init(AttributedString(text), mine: mine) }
    init(_ text: AttributedString, mine: Bool = false) { (self.text, self.mine) = (text, mine) }

    var body: some View { Text(searched.isEmpty ? text : marked) }

    private var marked: AttributedString {
        var text = text
        for word in searched {
            var from = text.startIndex
            while let found = text[from...].range(of: word, options: .caseInsensitive) {
                text[found].backgroundColor = mine ? Tokens.accent : Tokens.marked
                if mine { text[found].foregroundColor = Tokens.onMine }
                from = found.upperBound
            }
        }
        return text
    }
}

private enum AnswerDetail: Identifiable {
    case citations, links, receipt
    var id: Self { self }
}

struct Answer: View {
    @Environment(\.conversationActions) private var actions
    let item: Item
    /// Sent again: the new attempt is its own message below, so the button goes away.
    @State private var retried = false
    @State private var detail: AnswerDetail?
    @State private var confirmsUndo = false
    @State private var undoing = false

    private var undone: Bool { item.commit.hasPrefix("已撤销") }
    private var hasReceipt: Bool { item.status != .running && (!item.events.isEmpty || !item.changes.isEmpty) }

    private var menuActions: [MenuAction] {
        var extra: [MenuAction] = []
        if !item.citations.isEmpty {
            extra.append(MenuAction(title: "查看出处", separated: extra.isEmpty) { detail = .citations })
        }
        if item.status != .running && !item.links.isEmpty {
            extra.append(MenuAction(title: "网页来源", separated: extra.isEmpty) { detail = .links })
        }
        if hasReceipt {
            extra.append(MenuAction(title: "查看改动", separated: extra.isEmpty) { detail = .receipt })
            if item.undoable && !undone {
                extra.append(MenuAction(title: "撤销这次改动", destructive: true) { confirmsUndo = true })
            }
        }
        return extra
    }

    var body: some View {
        Side(mine: false) {
            VStack(alignment: .leading, spacing: 8) {
                content
                if undone {
                    HStack(spacing: 5) {
                        Icon(.undo, size: 12)
                        Text("已撤销")
                    }
                    .text(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.leading, BubbleSize.across)
                }
            }
            .messageMenu(item.answered, extra: menuActions)
            #if os(macOS)
            .popover(item: $detail, content: details)
            #else
            .sheet(item: $detail, content: details)
            #endif
            .confirmationDialog("撤销这次改动？", isPresented: $confirmsUndo) {
                Button("撤销", role: .destructive) {
                    undoing = true
                    Task {
                        await actions.undo(item)
                        undoing = false
                        detail = nil
                    }
                }
            } message: {
                Text("\(item.changes.map(\.noteName).joined(separator: "、")) 会回到 Dou 改之前的样子。")
            }
        }
        .motion(.swap, value: item.status)
    }

    @ViewBuilder private func details(_ which: AnswerDetail) -> some View {
        Group {
            switch which {
            case .citations:
                CitationsDetailView(citations: item.citations) { detail = nil }
            case .links:
                WebSourcesDetailView(links: item.links) { detail = nil }
            case .receipt:
                ReceiptDetailView(item: item, close: { detail = nil }, confirmsUndo: $confirmsUndo, undoing: $undoing)
            }
        }
        .inked()
    }

    private func reply(_ text: String, streaming: Bool = false) -> some View {
        Bubble(mine: false) { ReplyText(text, verbatim: item.verbatim, fillsWidth: false, streaming: streaming) }
    }

    @ViewBuilder private var content: some View {
        switch item.status {
        case .queued:
            Typing().opacity(0.4).padding(.leading, 6).padding(.vertical, 12)
        case .running:
            if !item.text.isEmpty { reply(item.text, streaming: true) }
            // The dots say Dou is on it. Words come only when the model service cannot be reached and he is trying again
            // (settled 2026-12-14).
            if let waiting = item.waiting, !waiting.isEmpty {
                Trouble(waiting)
            } else {
                Typing().padding(.leading, 6).padding(.vertical, item.text.isEmpty ? 12 : 4)
            }
        case .done:
            reply(item.text.isEmpty ? "做完了。" : item.text)
        case .stopped:
            if !item.text.isEmpty { reply(item.text) }
        case .unfinished:
            // What Dou had written stays, and under it why he stopped and the one thing to do about it.
            if item.failure != nil, !item.text.isEmpty { reply(item.text) }
            let reason = (item.failure ?? item.text).trimmingCharacters(in: ["。"])
            if item.retryable && !retried {
                Trouble(reason) {
                    Button("再试一次") {
                        retried = true
                        Task { if !(await actions.retry(item)) { retried = false } }
                    }
                }
            } else {
                Trouble(reason)
            }
        }
    }
}
