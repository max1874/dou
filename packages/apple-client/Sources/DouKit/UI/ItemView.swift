import ImageIO
import SwiftUI

/// What a row of the conversation asks of the app around it: each platform opens a note or a picture in its own way.
public struct ConversationActions: Sendable {
    public var open: @MainActor @Sendable (Opened) -> Void = { _ in }
    public var viewPhoto: @MainActor @Sendable (ConversationPhoto) -> Void = { _ in }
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

/// A picture of the conversation: the whole of it for the viewer, decoded only when drawn, and its tile decoded at the tile's
/// size. Drawn from the whole picture, each tile held a full-size bitmap, about 4 MB a photo (2026-12-15).
public struct ConversationPhoto: Identifiable, @unchecked Sendable {
    public let name: String
    public let data: Data
    public let image: PlatformImage
    let thumbnail: PlatformImage
    public var id: String { name }

    init?(name: String, data: Data) {
        guard let image = PlatformImage(data: data), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Its shorter side fills the tile's height, in pixels of the platform's screens.
        let pixels = Tokens.thumbnail * Self.scale * max(image.size.width, image.size.height) / max(min(image.size.width, image.size.height), 1)
        guard let tile = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary) else { return nil }
        (self.name, self.data, self.image) = (name, data, image)
        #if os(macOS)
        thumbnail = NSImage(cgImage: tile, size: .zero)
        #else
        thumbnail = UIImage(cgImage: tile)
        #endif
    }

    #if os(macOS)
    private static let scale: CGFloat = 2
    #else
    private static let scale: CGFloat = 3
    #endif
}

/// One exchange: two-sided bubbles (after Meta Muse / OpenAI dot) — what Max said on the right in a soft tint, what Dou
/// answered on the left in a quiet neutral bubble. Turn changes and undo live in the message's context menu, keeping the
/// conversation stream purely human.
public struct ItemView: View {
    @Environment(Conversation.self) private var conversation
    let item: Item

    public init(item: Item) { self.item = item }

    public var body: some View {
        let jobs = conversation.schedule?.jobs ?? []
        switch (item.kind, item.entrance) {
        case (.notice, .schedule):
            let scheduled = Scheduled(item, jobs: jobs)
            Said(caption: scheduled.caption) {
                DouBubble { ReplyText(scheduled.text, fillsWidth: false) }
                    .messageMenu(Replying(id: item.id, from: .dou, text: scheduled.text))
                    #if os(macOS)
                    .frame(maxWidth: 500, alignment: .leading)
                    #endif
                    .padding(.trailing, 52)
            }
        case (.notice, _):
            ScheduleChange(line: item.text)
                .text(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case (_, .schedule):
            let scheduled = Scheduled(item, jobs: jobs)
            Said(caption: scheduled.caption ?? scheduled.name, instruction: item.scheduleInstruction) { Answer(item: item) }
        default:
            VStack(spacing: 10) {
                Prompt(item: item)
                // Gone to the background: its answer is said later, where and when it comes.
                if !item.threaded { Answer(item: item) }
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
                let label = Label(caption, icon: .clock).labelStyle(Compact()).text(.footnote).foregroundStyle(.secondary)
                if instruction.isEmpty {
                    label
                } else {
                    Button { withMotion(.expand) { showsInstruction.toggle() } } label: {
                        HStack(spacing: 4) {
                            label
                            Icon(.forward, size: 10)
                                .foregroundStyle(.tertiary)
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
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) { Capsule().fill(.separator).frame(width: 3) }
                        .transition(.reveal)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A change to the schedule as the Core words it ("已加定时任务 · 每月 5 日 08:00 · …", kept whole for Feishu and the model),
/// drawn as a mark and the job, as a changed note is the pencil and its name (Max, 2026-12-15: "「改了」类似的都清理掉").
struct ScheduleChange: View {
    let line: String

    var body: some View {
        let parsed = ScheduleReceipt.single(line)
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Icon(parsed.icon, size: 11)
            Text(parsed.summary)
        }
        .accessibilityLabel(line)
    }
}

/// Structured, noise-free representation of schedule events: pairs legacy add+delete reschedules, strips current-year
/// prefixes and raw URLs so receipts stay scannable in one glance.
struct ScheduleReceipt: Identifiable, Hashable {
    enum Kind: Hashable { case edited, added, paused, resumed, removed, other }

    let id: String
    let kind: Kind
    let timing: String
    let title: String
    let rawTitle: String

    var icon: Icon.Kind {
        switch kind {
        case .edited, .added, .resumed, .other: .clock
        case .paused: .pause
        case .removed: .close
        }
    }

    var summary: String {
        switch (timing.isEmpty, title.isEmpty) {
        case (false, false): "\(timing) · \(title)"
        case (false, true): timing
        case (true, false): title
        case (true, true): ""
        }
    }

    private static let prefixes: [(String, Kind)] = [
        ("已改定时任务 · ", .edited),
        ("已加定时任务 · ", .added),
        ("已恢复定时任务 · ", .resumed),
        ("已暂停定时任务 · ", .paused),
        ("已删定时任务 · ", .removed),
    ]

    static func single(_ line: String) -> ScheduleReceipt {
        for (prefix, kind) in prefixes where line.hasPrefix(prefix) {
            let body = String(line.dropFirst(prefix.count))
            let parts = body.components(separatedBy: " · ")
            if parts.count >= 2 {
                let rawTiming = parts[0]
                let rawTitle = parts.dropFirst().joined(separator: " · ")
                return ScheduleReceipt(
                    id: line,
                    kind: kind,
                    timing: compactTiming(rawTiming, prefix: kind == .removed ? "已取消 · " : kind == .paused ? "已暂停 · " : ""),
                    title: cleanTitle(rawTitle),
                    rawTitle: rawTitle
                )
            }
            return ScheduleReceipt(id: line, kind: kind, timing: "", title: cleanTitle(body), rawTitle: body)
        }
        return ScheduleReceipt(id: line, kind: .other, timing: "", title: cleanTitle(line), rawTitle: line)
    }

    /// Parses and merges schedule events from one task: pairs legacy `已加` + `已删` of the same reminder into one
    /// reschedule entry (`oldWhen → newWhen`) so old conversation history renders just as cleanly as new turns.
    static func parse(_ events: [String]) -> [ScheduleReceipt] {
        let parsed = events.map(single)
        var used = Set<Int>()
        var merged: [ScheduleReceipt] = []

        for (i, item) in parsed.enumerated() where item.kind == .added && !used.contains(i) {
            if let j = parsed.indices.first(where: { !used.contains($0) && parsed[$0].kind == .removed && parsed[$0].rawTitle == item.rawTitle }) {
                used.insert(i)
                used.insert(j)
                let oldTime = parsed[j].timing.replacingOccurrences(of: "已取消 · ", with: "")
                let combinedTiming = oldTime.isEmpty || oldTime == item.timing ? item.timing : compactTiming("\(oldTime) → \(item.timing)")
                merged.append(ScheduleReceipt(
                    id: "\(parsed[j].id)->\(item.id)",
                    kind: .edited,
                    timing: combinedTiming,
                    title: item.title,
                    rawTitle: item.rawTitle
                ))
            }
        }
        for (i, item) in parsed.enumerated() where !used.contains(i) {
            merged.append(item)
        }
        return merged
    }

    private static func compactTiming(_ raw: String, prefix: String = "") -> String {
        let year = Calendar(identifier: .gregorian).component(.year, from: Date.now)
        var text = raw.replacingOccurrences(of: "\(year)-", with: "")
        // Drop redundant "MM-DD 起" when it's today's recurring rule so "12-16 起每天 21:30" reads "每天 21:30".
        text = text.replacingOccurrences(of: #"\b\d{2}-\d{2}\s*起(?=(?:每|周))"#, with: "", options: .regularExpression)
        // Compress "12-21 20:00 → 12-21 21:30" to "12-21 20:00 → 21:30" and "每天 20:00 → 每天 21:30" to "每天 20:00 → 21:30".
        let arrow = text.components(separatedBy: " → ")
        if arrow.count == 2 {
            let lhs = arrow[0].split(separator: " ")
            let rhs = arrow[1].split(separator: " ")
            if lhs.count >= 2 && rhs.count >= 2 && lhs.dropLast() == rhs.dropLast() {
                text = "\(arrow[0]) → \(rhs.last!)"
            }
        }
        return prefix + text.trimmingCharacters(in: .whitespaces)
    }

    private static func cleanTitle(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        text = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "。.,;；")))
        return text.isEmpty ? raw : text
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

private struct Prompt: View {
    let item: Item

    var body: some View {
        Asked(quote: item.quote, pictures: item.ownImages.isEmpty ? nil : MessageImages(names: item.ownImages),
              files: item.files, words: item.words) {
            if item.threaded { ThreadLine(item: item) }
        }
        .messageMenu(item.asked)
        #if os(macOS)
        .frame(maxWidth: 460, alignment: .trailing)
        #endif
        .padding(.leading, 64)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// What Max sent and Dou has not taken yet: his message as it will stand, faded.
struct OutgoingView: View {
    let message: Outgoing

    var body: some View {
        Asked(quote: message.quote, pictures: message.photos.isEmpty ? nil : Flow(spacing: 6) {
            ForEach(message.photos) { PhotoTile(photo: $0) }
        }, files: message.files, words: message.words) {}
        .opacity(0.45)
        #if os(macOS)
        .frame(maxWidth: 460, alignment: .trailing)
        #endif
        .padding(.leading, 64)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .transition(.opacity)
    }
}

/// Max's message on the right: the message it answers, then his pictures, files and words. Sent together they are one
/// message in one bubble (Max, 2026-12-23: a photo above a bubble of its own words read as two); pictures or files alone need none.
private struct Asked<Pictures: View, After: View>: View {
    let quote: Quote?
    let pictures: Pictures?
    let files: [SentFile]
    let words: String
    @ViewBuilder var after: After

    /// Between a picture and the bubble's edge, so their corners share a centre.
    private static var inset: CGFloat { Tokens.bubbleRadius - PhotoTile.radius }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let quote {
                Text(quote.line).text(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if words.isEmpty {
                attachments
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if pictures != nil || !files.isEmpty {
                        VStack(alignment: .leading, spacing: 6) { attachments }.padding([.horizontal, .top], Self.inset)
                    }
                    Text(words)
                        .text(.body)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10)
                }
                .background(Tokens.userBubble, in: .rect(cornerRadius: Tokens.bubbleRadius, style: .continuous))
            }
            after
        }
    }

    @ViewBuilder private var attachments: some View {
        pictures
        if !files.isEmpty {
            Flow(spacing: 6) {
                ForEach(files, id: \.self) { FileChip(name: $0.name, size: $0.sizeText) }
            }
        }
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
        Label { Text("\(name)\(Text("  " + size).foregroundStyle(.secondary))") } icon: { Icon(.doc, size: 13) }
            .labelStyle(Compact())
            .text(.footnote)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Tokens.bubble, in: .capsule)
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
        ZStack {
            if let photo {
                Button { actions.viewPhoto(photo) } label: { PhotoTile(photo: photo) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("看大图")
            } else if failed {
                Label("图片不可用", icon: .photo).text(.footnote).foregroundStyle(.secondary)
            } else {
                PhotoTile.shape.fill(Tokens.bubble).frame(width: height * 0.75, height: height).overlay { ProgressView().controlSize(.small) }
            }
        }
        .motion(.presence, value: photo != nil || failed)
        // Asked again on each connection: the conversation shows from the cache before Dou answers, and a picture asked for
        // then, or over a connection that dropped, stayed 图片不可用 for good (2026-12-11).
        .task(id: conversation.connection == .online ? name : nil) {
            guard photo == nil, conversation.connection == .online else { return }
            if let data = await conversation.imageData(name),
               let decoded = await Task.detached(operation: { ConversationPhoto(name: name, data: data) }).value {
                photo = decoded
                #if DEBUG
                if ProcessInfo.processInfo.environment["DOU_SHOW"] == "photo", let photo { actions.viewPhoto(photo) }
                #endif
            } else {
                failed = true
            }
        }
    }
}

/// A picture in the conversation, as wide as it is within limits, so a screenshot is not cropped to a portrait.
struct PhotoTile: View {
    let photo: ConversationPhoto
    static let radius: CGFloat = 14
    static let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

    var body: some View {
        let height = Tokens.thumbnail
        let size = photo.thumbnail.size
        Image(platformImage: photo.thumbnail)
            .resizable()
            .scaledToFill()
            .frame(width: size.height > 0 ? min(height * 1.5, max(height * 0.56, height * size.width / size.height)) : height * 0.75, height: height)
            .clipShape(Self.shape)
            // A screenshot is often the page's own colour; the edge says where it ends.
            .overlay(Self.shape.strokeBorder(.primary.opacity(0.1)))
            .contentShape(Self.shape)
    }
}

/// Dou's message bubble on the left: soft neutral ground hugging short replies naturally and expanding cleanly for rich blocks.
struct DouBubble<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .background(Tokens.replyBubble, in: .rect(cornerRadius: Tokens.bubbleRadius, style: .continuous))
    }
}

private enum AnswerDetail: Identifiable {
    case citations, links, receipt
    var id: Self { self }
}

struct Answer: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    let item: Item
    var bubbled = true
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
        VStack(alignment: .leading, spacing: 8) {
            content
            if undone {
                Label("已撤销", icon: .undo, size: 11)
                    .labelStyle(Compact())
                    .text(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        #if os(macOS)
        .frame(maxWidth: bubbled ? 500 : .infinity, alignment: .leading)
        #endif
        .padding(.trailing, bubbled ? 52 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(item.steps.isEmpty ? "" : item.stepsLine)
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
        .motion(.swap, value: item.status)
    }

    @ViewBuilder private func details(_ which: AnswerDetail) -> some View {
        switch which {
        case .citations:
            CitationsDetailView(citations: item.citations) { detail = nil }
        case .links:
            WebSourcesDetailView(links: item.links) { detail = nil }
        case .receipt:
            ReceiptDetailView(item: item, close: { detail = nil }, confirmsUndo: $confirmsUndo, undoing: $undoing)
        }
    }

    @ViewBuilder private func replyBody(_ text: String) -> some View {
        let reply = ReplyText(text, verbatim: item.verbatim, fillsWidth: !bubbled)
        if bubbled { DouBubble { reply } } else { reply }
    }

    @ViewBuilder private var content: some View {
        switch item.status {
        case .queued:
            let dots = Typing().opacity(0.4).padding(.vertical, bubbled ? 4 : 6)
            if bubbled { DouBubble { dots } } else { dots }
        case .running:
            if !item.text.isEmpty {
                let body = VStack(alignment: .leading, spacing: 8) {
                    ReplyText(item.text, verbatim: item.verbatim, fillsWidth: !bubbled, streaming: true)
                    Typing().padding(.vertical, 2)
                }
                if bubbled { DouBubble { body } } else { body }
            } else {
                // No step and no words during normal work: the dots say Dou is on it. Show a line only when the model
                // service is actually unreachable and Dou is retrying (settled 2026-12-14).
                let dots = Typing().padding(.vertical, bubbled ? 4 : 6)
                if bubbled { DouBubble { dots } } else { dots }
            }
            if let waiting = item.waiting, !waiting.isEmpty {
                Label(waiting, icon: .offline).labelStyle(Compact())
                    .text(.footnote)
                    .foregroundStyle(.secondary)
            }
        case .done:
            replyBody(item.text.isEmpty ? "做完了。" : item.text)
        case .stopped:
            if !item.text.isEmpty { replyBody(item.text) }
        case .unfinished:
            // What Dou had written stays, and under it a quiet inline row says why he stopped and offers to send again —
            // no heavy outer box border competing with the conversation's bubbles.
            if item.failure != nil, !item.text.isEmpty { replyBody(item.text) }
            HStack(spacing: 12) {
                Label { Text(item.failure ?? item.text) } icon: { Icon(.error, size: 14).foregroundStyle(Tokens.danger) }
                    .labelStyle(Compact())
                    .text(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if item.retryable && !retried {
                    Button {
                        retried = true
                        Task { if !(await actions.retry(item)) { retried = false } }
                    } label: {
                        Text("再试一次").text(.footnote, weight: .medium)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(Tokens.bubble, in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
        }
    }
}

/// Dou at work, as someone typing: three dots rising and brightening in turn, sized by the text, in the secondary ink.
/// Core Animation moves them, so the app does nothing per frame: a SwiftUI timeline here redrew the whole window at the
/// display's 120 Hz and held a core for as long as a task ran (Max, 2026-12-15: Dou at 94% CPU during a 3-minute task).
struct Typing: View {
    @Environment(\.textScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ScaledMetric private var dot: CGFloat

    init(dot: CGFloat = 5, relativeTo style: Font.TextStyle = .body) { _dot = ScaledMetric(wrappedValue: dot, relativeTo: style) }

    var body: some View {
        let dot = dot * scale, gap = dot * 0.8, lift = reduced ? 0 : dot * 0.4
        TypingDots(dot: dot, gap: gap, lift: lift)
            .frame(width: dot * 3 + gap * 2, height: dot + lift)
            .accessibilityLabel("Dou 在做")
    }
}

/// The dots as layers, each repeating a 1.2 s rise and fall that lags the one before by 0.18 of a turn.
private struct TypingDots {
    let dot, gap, lift: CGFloat

    @MainActor func update(_ view: TypingDotsView, in environment: EnvironmentValues) {
        view.show(dot: dot, gap: gap, lift: lift, ink: Color.secondary.resolve(in: environment).cgColor)
    }
}

#if os(macOS)
extension TypingDots: NSViewRepresentable {
    func makeNSView(context: Context) -> TypingDotsView { TypingDotsView() }
    func updateNSView(_ view: TypingDotsView, context: Context) { update(view, in: context.environment) }
}
#else
extension TypingDots: UIViewRepresentable {
    func makeUIView(context: Context) -> TypingDotsView { TypingDotsView() }
    func updateUIView(_ view: TypingDotsView, context: Context) { update(view, in: context.environment) }
}
#endif

private final class TypingDotsView: PlatformView {
    private let dots = (0..<3).map { _ in CALayer() }
    private var shape: [CGFloat] = []

    init() {
        super.init(frame: .zero)
        #if os(macOS)
        wantsLayer = true
        dots.forEach { layer?.addSublayer($0) }
        #else
        isUserInteractionEnabled = false
        dots.forEach { layer.addSublayer($0) }
        #endif
    }

    required init?(coder: NSCoder) { nil }

    #if os(macOS)
    override var isFlipped: Bool { true }
    #endif

    func show(dot: CGFloat, gap: CGFloat, lift: CGFloat, ink: CGColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        dots.forEach { $0.backgroundColor = ink }
        guard shape != [dot, gap, lift] else { return }
        shape = [dot, gap, lift]
        for (index, layer) in dots.enumerated() {
            layer.frame = CGRect(x: CGFloat(index) * (dot + gap), y: lift, width: dot, height: dot)
            layer.cornerRadius = dot / 2
            layer.opacity = 0.3
            let brighten = CABasicAnimation(keyPath: "opacity")
            brighten.toValue = 1
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.toValue = -lift
            let turn = CAAnimationGroup()
            turn.animations = [brighten, rise]
            turn.duration = 0.6
            turn.autoreverses = true
            turn.repeatCount = .infinity
            turn.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            turn.timeOffset = 1.2 - Double(index) * 0.18 * 1.2
            // Kept when an iPhone app goes to the background, which otherwise strips running animations for good.
            turn.isRemovedOnCompletion = false
            layer.add(turn, forKey: "typing")
        }
    }
}

/// A quiet action under an answer: grey until the pointer or a finger is on it.
struct Quiet: ButtonStyle {
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(Compact())
            .foregroundStyle(hovered && enabled ? .primary : .secondary)
            .opacity(configuration.isPressed || !enabled ? 0.5 : 1)
            .contentShape(.rect)
            .onHover { hovered = $0 }
            .motion(.press, value: hovered)
    }
}

/// Shared popover (macOS) / content-hugging sheet (iOS) container for message context-menu details.
private struct DetailSheet<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var sheetHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content
            }
            #if os(iOS)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 20)
            #else
            .padding(14)
            #endif
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { sheetHeight = $0 }
        }
        #if os(macOS)
        .frame(width: 320)
        .frame(maxHeight: 380)
        #else
        .presentationDetents(sheetHeight > 0 ? [.height(min(max(sheetHeight + 12, 160), 460)), .large] : [.medium])
        .presentationDragIndicator(.visible)
        #endif
    }
}

/// Turn change details opened from the message's context menu (`查看改动`): merged reminder edits, changed note links,
/// and a clearly scoped undo for the whole commit.
private struct ReceiptDetailView: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    let item: Item
    let close: () -> Void
    @Binding var confirmsUndo: Bool
    @Binding var undoing: Bool

    private var undone: Bool { item.commit.hasPrefix("已撤销") }
    private var scheduleItems: [ScheduleReceipt] { ScheduleReceipt.parse(item.events) }
    private var notes: [String] { item.listedChanges }

    var body: some View {
        DetailSheet {
            if !scheduleItems.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(scheduleItems) { entry in
                        Button {
                            close()
                            if let job = matchingJob(for: entry) {
                                actions.open(.job(job.id))
                            } else {
                                actions.open(.schedule)
                            }
                        } label: {
                            HStack(alignment: .center, spacing: 8) {
                                HStack(alignment: .top, spacing: 9) {
                                    Icon(entry.icon, size: 13)
                                        .foregroundStyle(entry.kind == .removed ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.secondary))
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 3) {
                                        if !entry.timing.isEmpty {
                                            Text(entry.timing)
                                                .text(.caption, weight: .medium)
                                                .foregroundStyle(.secondary)
                                                .monospacedDigit()
                                        }
                                        if !entry.title.isEmpty {
                                            Text(entry.title)
                                                .text(.footnote)
                                                .foregroundStyle(.primary)
                                                .lineLimit(3)
                                                .multilineTextAlignment(.leading)
                                        }
                                    }
                                }
                                Spacer(minLength: 4)
                                Icon(.forward, size: 10).foregroundStyle(.tertiary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !scheduleItems.isEmpty && !notes.isEmpty {
                Divider()
            }

            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(notes, id: \.self) { path in
                        Button {
                            close()
                            actions.open(.note(NoteReference(path: path)))
                        } label: {
                            HStack(spacing: 9) {
                                Icon(undone ? .undo : .pencil, size: 13).foregroundStyle(.secondary)
                                Text(path.noteName).text(.footnote, weight: .medium).foregroundStyle(.primary).lineLimit(1)
                                Spacer(minLength: 4)
                                Icon(.forward, size: 10).foregroundStyle(.tertiary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if item.undoable && !undone {
                Divider()
                Button {
                    close()
                    Task {
                        try? await Task.sleep(for: .milliseconds(300))
                        confirmsUndo = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        Icon(.undo, size: 13)
                        Text("撤销这次改动").text(.footnote, weight: .medium)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Tokens.danger)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(undoing)
            } else if undone {
                Divider()
                HStack(spacing: 6) {
                    Icon(.undo, size: 12)
                    Text(item.commit.isEmpty ? "已撤销" : item.commit).text(.caption)
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    private func matchingJob(for entry: ScheduleReceipt) -> Schedule.Job? {
        guard let jobs = conversation.schedule?.jobs else { return nil }
        return jobs.first { job in
            let label = job.name ?? job.text
            return label == entry.rawTitle || job.text == entry.rawTitle || (!entry.title.isEmpty && label.contains(entry.title))
        }
    }
}

/// Web sources opened from the message's context menu (`网页来源`).
private struct WebSourcesDetailView: View {
    let links: [WebLink]
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        DetailSheet {
            ForEach(links) { link in
                Button {
                    if let url = URL(string: link.url) { openURL(url) }
                    close()
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(link.title.isEmpty ? link.site : link.title)
                                .text(.footnote, weight: .medium)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(link.site).text(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Icon(.forward, size: 10).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Verified `~/AI` source excerpts opened from the message's context menu (`查看出处`), each jumping to its note line.
private struct CitationsDetailView: View {
    @Environment(\.conversationActions) private var actions
    let citations: [Citation]
    let close: () -> Void

    var body: some View {
        let unique = citations.reduce(into: [Citation]()) { if !$0.contains($1) { $0.append($1) } }
        DetailSheet {
            ForEach(unique) { citation in
                Button {
                    close()
                    actions.open(.note(NoteReference(citation)))
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            let quote = Markdown.plainSummary(citation.quote)
                            if !quote.isEmpty {
                                Text(quote)
                                    .text(.footnote)
                                    .foregroundStyle(.primary)
                                    .lineSpacing(4)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                                    .textRenderer(Marker())
                                    .padding(.horizontal, 3)
                            }
                            Text("\(citation.path.noteName) · 第 \(citation.line) 行")
                                .text(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Icon(.forward, size: 10).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(citation.path)
                .accessibilityLabel("出处：\(citation.path) 第 \(citation.line) 行：\(citation.quote)")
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
