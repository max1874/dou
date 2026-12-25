import SwiftUI

/// Something that failed on this device (a send, a stop, an undo): shown here only, never kept by Dou.
public struct LocalLine: Identifiable, Sendable {
    public let id = UUID()
    public let at = Date.now
    public var text: String
    /// A message that did not go, now back in the composer. It stays when the connection returns, as other failures
    /// do not: cleared with them, a failed send came back with nothing said about why (2026-12-15).
    public var unsent: Bool

    public init(text: String, unsent: Bool = false) { (self.text, self.unsent) = (text, unsent) }
}

/// A message this device has sent that Dou has not taken yet, as the conversation shows it meanwhile.
public struct Outgoing: Identifiable, Sendable {
    public let id = UUID()
    public let at = Date.now
    let words: String
    let photos: [ConversationPhoto]
    let files: [SentFile]
    let quote: Quote?
    /// The task Dou made of it, once the send has answered; the message stands here until that task's item arrives.
    var task: Int?

    init(text: String, attachments: [Attachment], quote: Quote?) {
        words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        photos = attachments.filter(\.isImage).compactMap { ConversationPhoto(name: $0.id.uuidString, data: $0.data) }
        files = attachments.filter { !$0.isImage }.map { SentFile(name: $0.name, size: $0.data.count) }
        self.quote = quote
    }
}

/// Dou's one conversation, everything said from every entrance: one reading column that keeps to its end as replies
/// arrive, with the time centred above whatever was said after a while, on another day or from another entrance, and
/// older pages loading as the top comes near. The composer floats over its foot.
public struct ConversationList<Composer: View>: View {
    @Environment(Conversation.self) private var conversation
    private let lines: [LocalLine]
    /// Whether something is open over the conversation, said by the app: under a pushed page `onDisappear` did not say so (2026-12-23).
    private let covered: Bool
    private let dismiss: (LocalLine) -> Void
    /// Pairs this device again, offered at the end of the conversation once Dou no longer knows it.
    private let pairAgain: () -> Void
    private let composer: Composer

    /// The height of the bottom composer bar so the scroll-to-bottom droplet always rests cleanly above it.
    @State private var composerHeight: CGFloat = 82
    /// Whether the column keeps to its end: until Max scrolls up away from it.
    @State private var following = true
    @State private var atEnd = true
    #if os(macOS)
    @Environment(\.appearsActive) private var active
    #else
    @Environment(\.scenePhase) private var phase
    private var active: Bool { phase == .active }
    #endif
    private var looking: Bool { !covered && active && atEnd }
    /// New rows that arrived while scrolled away from the bottom.
    @State private var unread = 0
    /// Follows once more when the column stops changing: rows measured lazily change their estimated heights while a scroll
    /// lands, so it can stop short and nothing moves again (54 pt short when the Mac's field grew to two lines, 2026-12-18).
    @State private var settle: Task<Void, Never>?
    #if os(macOS)
    @State private var position = ScrollPosition(edge: .bottom)
    #endif

    /// Every 频道 at once: there is one Dou, and one conversation with him.
    private let everywhere = Conversation.everywhere
    private let bottomID = "dou-conversation-bottom"

    public init(lines: [LocalLine] = [], covered: Bool = false, dismiss: @escaping (LocalLine) -> Void = { _ in }, pairAgain: @escaping () -> Void = {},
                @ViewBuilder composer: () -> Composer) {
        self.lines = lines
        self.covered = covered
        self.dismiss = dismiss
        self.pairAgain = pairAgain
        self.composer = composer()
    }

    private enum Row: Identifiable {
        /// `answer` stands under the `item` that asked, a row of its own: the iPhone's list gives a whole row one menu, so
        /// a long press on what Dou said answered Max's own words.
        case item(Item), answer(Item), later(Item, ThreadEntry?), line(LocalLine), outgoing(Outgoing)

        var id: String {
            switch self {
            case .item(let item): item.id
            case .answer(let item): item.id + "-answer"
            case .later(let item, let entry): item.id + "-" + (entry.map { String($0.at.timeIntervalSince1970) } ?? "end")
            case .line(let line): line.id.uuidString
            case .outgoing(let message): message.id.uuidString
            }
        }
        var at: Date {
            switch self {
            case .item(let item), .answer(let item): item.at
            case .later(let item, let entry): entry?.at ?? item.ended ?? item.at
            case .line(let line): line.at
            case .outgoing(let message): message.at
            }
        }
        var task: Int? {
            switch self {
            case .item(let item), .answer(let item), .later(let item, _): item.task
            case .line, .outgoing: nil
            }
        }
        var entrance: Item.Entrance {
            switch self {
            case .item(let item), .answer(let item), .later(let item, _): item.entrance
            case .line, .outgoing: .app
            }
        }
    }

    private var rows: [Row] {
        var lines = lines[...]
        var rows: [Row] = []
        // What a background task asks and how it ends stand where they were said, among everything else. Max's answers are his
        // own messages here, or were said in its thread.
        let said = conversation.items.flatMap { item -> [Row] in
            guard item.threaded else { return [.item(item)] }
            // One Max stopped before it said anything ends without a word.
            let ends = item.ended != nil && (item.status != .stopped || !item.text.isEmpty || item.answeredInThread)
            return [.item(item)] + item.thread.filter { $0.from == .dou }.map { .later(item, $0) } + (ends ? [.later(item, nil)] : [])
        }
        for row in said.sorted(by: { $0.at < $1.at }) {
            while let line = lines.first, line.at < row.at {
                rows.append(.line(line))
                lines.removeFirst()
            }
            rows.append(row)
            if case .item(let item) = row, item.isExchange, !item.threaded { rows.append(.answer(item)) }
        }
        // Still on its way, so after everything Dou has: nothing he says can answer it yet.
        return rows + lines.map(Row.line) + conversation.outgoing.map(Row.outgoing)
    }

    public var body: some View {
        let rows = rows
        ScrollViewReader { proxy in
            scrollContainer(rows)
                .keepsPlace(!following)
                // Messages fade out under the head, and end at the field: what passed below it would show around it.
                .scrollEdgeEffectHidden(true, for: .bottom)
                .fadesUnderBar()
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    composer
                        .fadesAbove()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
                }
                .onScrollGeometryChange(for: Extent.self) {
                    // `visibleRect` spans behind the floating top/bottom safeAreaBars; adjust by `contentInsets` so `end`
                    // tracks the real visible bottom above the composer rather than 80+ pt hidden underneath it.
                    Extent(content: $0.contentSize.height,
                           top: $0.visibleRect.minY + $0.contentInsets.top,
                           end: $0.visibleRect.maxY - $0.contentInsets.bottom,
                           viewport: $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom)
                } action: { old, new in
                    handleGeometryChange(old: old, new: new, proxy: proxy)
                }
                #if DEBUG
                // `DOU_CAPTURE_SCROLL=<text>`: rest on the first message that contains it, for a capture.
                .task {
                    guard let text = ProcessInfo.processInfo.environment["DOU_CAPTURE_SCROLL"] else { return }
                    while true {
                        if let row = self.rows.first(where: { if case .item(let item) = $0 { item.words.contains(text) } else { false } }) {
                            try? await Task.sleep(for: .milliseconds(600))
                            following = false
                            proxy.scrollTo(row.id, anchor: .top)
                            return
                        }
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                }
                #endif
                .onAppear {
                    if !rows.isEmpty { toEnd(proxy) }
                }
                .onChange(of: rows.last?.id) { old, new in
                    guard let new, new != old else { return }
                    if following {
                        if old == nil {
                            toEnd(proxy)
                        } else {
                            withMotion(.panel) { toEnd(proxy) }
                        }
                    } else if !atEnd {
                        unread += 1
                    }
                }
                .overlay(alignment: .bottom) { scrollToBottomButton(rows: rows, proxy: proxy) }
                .overlay { emptyOverlay(rows: rows) }
                .onAppear { conversation.looking = looking }
                .onDisappear { conversation.looking = false }
                .onChange(of: looking) { conversation.looking = looking }
        }
    }

    @ViewBuilder private func scrollContainer(_ rows: [Row]) -> some View {
        #if os(iOS)
        // UICollectionView-backed List on iOS: immune to LazyVStack blank-screen culling when bottom-anchored
        // with 60–100 variable-height Markdown messages and keyboard/streaming size changes (2026-12-17).
        List {
            if conversation.loadingOlder {
                Typing()
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                VStack(alignment: .leading, spacing: Tokens.exchangeGap) {
                    if Self.resumes(row, after: index > 0 ? rows[index - 1] : nil) {
                        TimeLine(at: row.at, entrance: row.entrance)
                    }
                    rowContent(row, index: index, in: rows)
                }
                .frame(maxWidth: Tokens.column, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .placed(row.id)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: Tokens.exchangeGap / 2, leading: 20, bottom: Tokens.exchangeGap / 2, trailing: 20))
            }
            VStack(alignment: .leading) { unpaired }
                .frame(maxWidth: Tokens.column, alignment: .leading)
                .frame(maxWidth: .infinity, minHeight: 12)
                .padding(.horizontal, 20)
                .id(bottomID)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.immediately)
        #else
        ScrollView {
            // Lazy, so a change lays out only what is on screen: a plain stack measured every row of a long conversation
            // for each piece of a streaming reply, and held most of a core and twice the memory (2026-12-15).
            LazyVStack(alignment: .leading, spacing: Tokens.exchangeGap) {
                if conversation.loadingOlder { Typing().frame(maxWidth: .infinity) }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if Self.resumes(row, after: index > 0 ? rows[index - 1] : nil) {
                        TimeLine(at: row.at, entrance: row.entrance)
                    }
                    rowContent(row, index: index, in: rows)
                }
                VStack(alignment: .leading) { unpaired }.frame(maxWidth: .infinity, minHeight: 1, alignment: .leading).id(bottomID)
            }
            .frame(maxWidth: Tokens.column)
            .padding(.horizontal, 28)
            .padding(.top, 10)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollDismissesKeyboard(.immediately)
        #endif
    }

    @ViewBuilder private var unpaired: some View {
        if conversation.connection == .unpaired {
            #if os(iOS)
            Trouble("配对失效了") { Button("重新扫码", action: pairAgain) }.padding(.vertical, 8)
            #else
            Trouble("配对失效了") { Button("重新连接", action: pairAgain) }.padding(.vertical, 8)
            #endif
        }
    }

    /// To the end of the column. The Mac's lazy stack goes to its bottom edge: going to its last row lands on rows' estimated
    /// heights, and stopped 50 pt short when the field grew to two lines (2026-12-18). The iPhone's list goes to its last row.
    private func toEnd(_ proxy: ScrollViewProxy) {
        #if os(macOS)
        position.scrollTo(edge: .bottom)
        #else
        proxy.scrollTo(bottomID, anchor: .bottom)
        #endif
    }

    private func handleGeometryChange(old: Extent, new: Extent, proxy: ScrollViewProxy) {
        let nowAtEnd = new.end >= new.content - 24
        if atEnd != nowAtEnd { atEnd = nowAtEnd }
        if new.content == old.content && new.viewport == old.viewport {
            // Only scrolling moves the column with nothing else changed: up and away from the end lets it rest there,
            // back at the end follows again.
            if nowAtEnd {
                following = true
                unread = 0
            } else if new.end < old.end {
                following = false
            }
        } else if following && new.content > new.viewport && abs(new.end - new.content) > 2 {
            toEnd(proxy)
            settle?.cancel()
            settle = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled, following { toEnd(proxy) }
            }
        }
        // Near the top, or a thread too short to scroll, which would otherwise never ask for what came before.
        let nearTop = new.content > new.viewport + 80 && new.top < 80 && old.top >= 80
        if nearTop || (new.content > 0 && new.content <= new.viewport),
           conversation.hasMoreHistory(in: everywhere), !conversation.loadingOlder {
            Task { await conversation.loadOlder(in: everywhere) }
        }
    }

    @ViewBuilder private func scrollToBottomButton(rows: [Row], proxy: ScrollViewProxy) -> some View {
        if !atEnd && !rows.isEmpty {
            Button {
                unread = 0
                following = true
                withMotion(.panel) { toEnd(proxy) }
            } label: {
                HStack(spacing: 5) {
                    Icon(.down, size: 16)
                    if unread > 0 { Text("\(unread)").text(.footnote).monospacedDigit() }
                }
                .padding(.horizontal, unread > 0 ? 13 : 10)
                .frame(height: 36)
                .background(Tokens.paper, in: .capsule)
                .overlay(Capsule().strokeBorder(Tokens.line))
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .padding(.bottom, composerHeight + 10)
            .accessibilityLabel("回到底部")
            .transition(.opacity.combined(with: .scale(scale: 0.92)))
        }
    }

    @ViewBuilder private func emptyOverlay(rows: [Row]) -> some View {
        if rows.isEmpty {
            if conversation.connection == .online {
                Face(size: 168)
            } else if conversation.connection == .connecting {
                // Unreachable is said once, beside Dou's face; connecting is a moment, so it is only the dots.
                Typing()
            }
        }
    }

    @ViewBuilder private func rowContent(_ row: Row, index: Int, in rows: [Row]) -> some View {
        switch row {
        case .item(let item): if item.isExchange { ItemView(item: item).prompt } else { ItemView(item: item) }
        case .answer(let item): Answer(item: item)
        // Under its own card or its last line, a task's words need not be quoted again, unless Max answered in its thread, which
        // only that line leads back to.
        case .later(let item, let entry):
            Later(item: item, entry: entry, quoted: index == 0 || rows[index - 1].task != item.task || (entry == nil && item.answeredInThread))
        case .line(let line): Failure(line: line) { dismiss(line) }
        case .outgoing(let message): OutgoingView(message: message)
        }
    }

    /// Whether the conversation picks up again at `row`: the first thing shown, a new day, an hour or more of quiet, or
    /// something said from another entrance.
    private static func resumes(_ row: Row, after previous: Row?) -> Bool {
        guard row.at.timeIntervalSince1970 > 0 else { return false }
        guard let previous else { return true }
        return row.at.beijingDay != previous.at.beijingDay
            || row.at.timeIntervalSince(previous.at) >= 3600
            || row.entrance != previous.entrance
    }
}

extension View {
    /// Stands at the foot of a scrolled page, which fades into the paper just above it.
    func fadesAbove() -> some View {
        background {
            VStack(spacing: 0) {
                LinearGradient(colors: [Tokens.paper.opacity(0), Tokens.paper], startPoint: .top, endPoint: .bottom).frame(height: 24)
                Tokens.paper
            }
            .padding(.top, -24)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }
}

public extension View {
    /// What scrolls fades into the page under the bar. The system's own effect blurs a dark bubble there into a grey cloud on
    /// the iPhone, and on the Mac becomes a bar with a line under it once the window is resized.
    func fadesUnderBar() -> some View { modifier(FadesUnderBar()) }
}

private struct FadesUnderBar: ViewModifier {
    @State private var bar: CGFloat = 0
    /// How far below the bar the fade ends: on the Mac nothing stands in the bar over the page, so it ends with it.
    #if os(macOS)
    private let below: CGFloat = 0
    #else
    private let below: CGFloat = 24
    #endif

    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectHidden(true, for: .top)
            .onGeometryChange(for: CGFloat.self, of: \.safeAreaInsets.top) { bar = $0 }
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    Tokens.paper.frame(height: max(0, bar + below - 24))
                    LinearGradient(colors: [Tokens.paper, Tokens.paper.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 24)
                }
                    .allowsHitTesting(false)
                    .offset(y: -bar)
            }
    }
}

private struct Extent: Equatable {
    var content: CGFloat
    var top: CGFloat
    var end: CGFloat
    var viewport: CGFloat
}

/// When the conversation picked up again: "今天 10:49", "昨天 21:35 · 飞书", "11 月 25 日 周三 20:15".
struct TimeLine: View {
    let at: Date
    let entrance: Item.Entrance

    var body: some View {
        let day = at.dayHeading
        let named = day.name == "今天" || day.name == "昨天"
        Text("\(day.name)\(named ? "" : " " + day.detail) \(at.clock)\(entrance.place.map { " · " + $0 } ?? "")")
            .text(.caption)
            .foregroundStyle(.tertiary)
            .monospacedDigit()
            .padding(.top, 18)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct Failure: View {
    let line: LocalLine
    let dismiss: () -> Void

    var body: some View {
        Trouble(line.text.trimmingCharacters(in: ["。"])) {
            Button("知道了", action: dismiss)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }
}

public extension Date {
    /// "08:00", in the time zone Dou's days are counted in.
    var clock: String { Self.clockFormat.string(from: self) }

    private static let clockFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}
