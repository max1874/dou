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
    private let dismiss: (LocalLine) -> Void
    private let composer: Composer

    @State private var position = ScrollPosition(edge: .bottom)
    @State private var viewport = CGFloat.zero
    /// The height of the bar the column scrolls under.
    @State private var bar = CGFloat.zero
    /// The bottom scroll inset (safe area + composer bar) so scrolled messages dissolve cleanly before reaching the composer.
    @State private var foot = CGFloat.zero
    /// The height of the bottom composer bar so the scroll-to-bottom droplet always rests cleanly above it.
    @State private var composerHeight: CGFloat = 68
    /// The newest row the column has followed, so a row that arrives glides into view while a reply that grows stays pinned.
    @State private var newest: String?
    /// Whether the column keeps to its end: until Max scrolls up away from it.
    @State private var following = true
    @State private var atEnd = true
    /// New rows that arrived while scrolled away from the bottom.
    @State private var unread = 0
    /// Finishes following once the thread stops changing: a scroll asked for while rows and pictures still arrive can stop short.
    @State private var settle: Task<Void, Never>?

    /// Every 频道 at once: there is one Dou, and one conversation with him.
    private let everywhere = Conversation.everywhere

    public init(lines: [LocalLine] = [], dismiss: @escaping (LocalLine) -> Void = { _ in }, @ViewBuilder composer: () -> Composer) {
        self.lines = lines
        self.dismiss = dismiss
        self.composer = composer()
    }

    private enum Row: Identifiable {
        case item(Item), later(Item, ThreadEntry?), line(LocalLine), outgoing(Outgoing)

        var id: String {
            switch self {
            case .item(let item): item.id
            case .later(let item, let entry): item.id + "-" + (entry.map { String($0.at.timeIntervalSince1970) } ?? "end")
            case .line(let line): line.id.uuidString
            case .outgoing(let message): message.id.uuidString
            }
        }
        var at: Date {
            switch self {
            case .item(let item): item.at
            case .later(let item, let entry): entry?.at ?? item.ended ?? item.at
            case .line(let line): line.at
            case .outgoing(let message): message.at
            }
        }
        var task: Int? {
            switch self {
            case .item(let item), .later(let item, _): item.task
            case .line, .outgoing: nil
            }
        }
        var entrance: Item.Entrance {
            switch self {
            case .item(let item), .later(let item, _): item.entrance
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
            return [.item(item)] + item.thread.filter { $0.from == .dou }.map { .later(item, $0) } + (item.ended == nil ? [] : [.later(item, nil)])
        }
        for row in said.sorted(by: { $0.at < $1.at }) {
            while let line = lines.first, line.at < row.at {
                rows.append(.line(line))
                lines.removeFirst()
            }
            rows.append(row)
        }
        // Still on its way, so after everything Dou has: nothing he says can answer it yet.
        return rows + lines.map(Row.line) + conversation.outgoing.map(Row.outgoing)
    }

    public var body: some View {
        let rows = rows
        ScrollView {
            // Lazy, so a change lays out only what is on screen: a plain stack measured every row of a long conversation
            // for each piece of a streaming reply, and held most of a core and twice the memory (2026-12-15).
            LazyVStack(alignment: .leading, spacing: Tokens.exchangeGap) {
                if conversation.loadingOlder { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if Self.resumes(row, after: index > 0 ? rows[index - 1] : nil) {
                        TimeLine(at: row.at, entrance: row.entrance)
                    }
                    switch row {
                    case .item(let item): ItemView(item: item)
                    // Under its own card or its last line, a task's words need not be quoted again.
                    case .later(let item, let entry): Later(item: item, entry: entry, quoted: index == 0 || rows[index - 1].task != item.task)
                    case .line(let line): Failure(line: line) { dismiss(line) }
                    case .outgoing(let message): OutgoingView(message: message)
                    }
                }
            }
            .scrollTargetLayout()
            #if os(macOS)
            .frame(maxWidth: 780)
            .padding(.horizontal, 28)
            .padding(.top, 68)
            .padding(.bottom, 16)
            #else
            .frame(maxWidth: Tokens.column)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            #endif
            .frame(maxWidth: .infinity)
            .frame(minHeight: viewport, alignment: .bottom)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        // What scrolls under the top header or bottom Liquid Glass composer fades out smoothly so sharp glyphs never
        // cut across Dou's face or the composer controls.
        .scrollEdgeEffectHidden(true, for: .top)
        .scrollEdgeEffectHidden(true, for: .bottom)
        .mask {
            VStack(spacing: 0) {
                #if os(macOS)
                Color.clear.frame(height: 68)
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 28)
                #else
                Color.clear.frame(height: bar)
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 20)
                #endif
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                Color.clear.frame(height: max(foot - 6, 0))
            }
            .ignoresSafeArea()
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            composer
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
        }
        .onScrollGeometryChange(for: Extent.self) {
            Extent(content: $0.contentSize.height, top: $0.visibleRect.minY, end: $0.visibleRect.maxY,
                   viewport: $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom,
                   bar: $0.contentInsets.top, foot: $0.contentInsets.bottom)
        } action: { old, new in
            viewport = new.viewport
            bar = new.bar
            foot = new.foot
            atEnd = new.end >= new.content - 24
            if new.content == old.content && new.viewport == old.viewport {
                // Only scrolling moves the column with nothing else changed: up and away from the end lets it rest there,
                // back at the end follows again.
                if atEnd {
                    following = true
                    unread = 0
                } else if new.end < old.end {
                    following = false
                }
            } else if following {
                follow(rows)
            }
            // Near the top, or a thread too short to scroll, which would otherwise never ask for what came before.
            let nearTop = new.content > new.viewport + 80 && new.top < 80 && old.top >= 80
            if nearTop || (new.content > 0 && new.content <= new.viewport),
               conversation.hasMoreHistory(in: everywhere), !conversation.loadingOlder {
                Task { await conversation.loadOlder(in: everywhere) }
            }
        }
        #if DEBUG
        // `DOU_CAPTURE_SCROLL=<text>`: rest on the first message that contains it, for a capture.
        .task {
            guard let text = ProcessInfo.processInfo.environment["DOU_CAPTURE_SCROLL"] else { return }
            while true {
                if let row = self.rows.first(where: { if case .item(let item) = $0 { item.words.contains(text) } else { false } }) {
                    try? await Task.sleep(for: .milliseconds(600))
                    following = false
                    position.scrollTo(id: row.id, anchor: .top)
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        #endif
        .onChange(of: rows.last?.id) { old, new in
            guard let new, new != old else { return }
            if !following && !atEnd { unread += 1 }
        }
        .overlay(alignment: .bottom) {
            if !atEnd && !rows.isEmpty {
                Button {
                    unread = 0
                    following = true
                    follow(rows)
                } label: {
                    HStack(spacing: 5) {
                        Icon(.down, size: 13)
                        if unread > 0 {
                            Text("\(unread)").text(.caption, weight: .medium).monospacedDigit()
                        }
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, unread > 0 ? 11 : 9)
                    .frame(height: 32)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    #if os(macOS)
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                    #endif
                }
                .buttonStyle(.plain)
                .padding(.bottom, composerHeight + 10)
                .accessibilityLabel("回到底部")
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .overlay {
            if rows.isEmpty {
                if conversation.connection == .online {
                    VStack(spacing: 6) {
                        Face(size: 72).padding(.bottom, 10)
                        Text("Dou").text(.title)
                    }
                } else if conversation.connection == .connecting {
                    // Unreachable is said once, beside Dou's face; connecting is a moment, so it is only a spinner.
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    /// Rows arrived, a reply grew, or the composer grew: keep to the end.
    private func follow(_ rows: [Row]) {
        let last = rows.last?.id
        let glide = last != newest && rows.contains { $0.id == newest }
        newest = last
        Task { @MainActor in
            if glide { withMotion(.panel) { position.scrollTo(edge: .bottom) } } else { position.scrollTo(edge: .bottom) }
        }
        settle?.cancel()
        settle = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            // Even within `atEnd`'s slack: a thread shown before the composer's height was known stops that much short.
            if !Task.isCancelled, following { position.scrollTo(edge: .bottom) }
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

private struct Extent: Equatable {
    var content: CGFloat
    var top: CGFloat
    var end: CGFloat
    var viewport: CGFloat
    var bar: CGFloat
    var foot: CGFloat
}

/// When the conversation picked up again: "今天 10:49", "昨天 21:35 · 飞书", "11 月 25 日 周三 20:15".
private struct TimeLine: View {
    let at: Date
    let entrance: Item.Entrance

    var body: some View {
        let day = at.dayHeading
        let named = day.name == "今天" || day.name == "昨天"
        Text("\(day.name)\(named ? "" : " " + day.detail) \(at.clock)\(entrance.place.map { " · " + $0 } ?? "")")
            .text(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct Failure: View {
    let line: LocalLine
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(line.text, icon: .error).foregroundStyle(Tokens.danger).textSelection(.enabled)
            Button(action: dismiss) { Label("关掉", icon: .close) }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .text(.footnote)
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
