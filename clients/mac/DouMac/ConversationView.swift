import DouKit
import SwiftUI

/// Dou's one conversation, everything said from every entrance, read as a record: a calm column with the time centred
/// above whatever was said after a while, on another day or from another entrance, as Messages does, and automatic upward
/// pagination. Dou's portrait appears only while it is still empty.
struct ConversationView: View {
    /// The reading column, shared with the composer under it.
    static let column: CGFloat = 700

    @Environment(Model.self) private var model
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var size = CGSize.zero
    /// The newest row the column has followed, so a row that arrives glides into view while a reply that grows stays pinned.
    @State private var newest: String?
    /// Whether the column keeps to its end as rows arrive and replies grow: until Max scrolls up away from it.
    @State private var following = true
    /// Whether the column shows its end, as of the last layout.
    @State private var atEnd = true
    /// Finishes following once the thread stops changing: a scroll asked for while rows and images are still arriving
    /// can stop short of the end.
    @State private var settle: Task<Void, Never>?

    private enum Row: Identifiable {
        case item(Item), line(LocalLine)
        var id: String {
            switch self {
            case .item(let item): item.id
            case .line(let line): line.id.uuidString
            }
        }
        var at: Date {
            switch self {
            case .item(let item): item.at
            case .line(let line): line.at
            }
        }
        var entrance: Item.Entrance {
            if case .item(let item) = self { item.entrance } else { .app }
        }
    }

    /// Every 频道 at once: there is one Dou, and one conversation with him.
    private let everywhere = Conversation.everywhere

    private var rows: [Row] {
        var lines = model.lines[...]
        var rows: [Row] = []
        for item in model.conversation.items {
            while let line = lines.first, line.at < item.at {
                rows.append(.line(line))
                lines.removeFirst()
            }
            rows.append(.item(item))
        }
        return rows + lines.map(Row.line)
    }

    var body: some View {
        let hasMore = model.conversation.hasMoreHistory(in: everywhere)
        let loadingOlder = model.conversation.loadingOlder

        VStack(spacing: 0) {
            Head()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !rows.isEmpty && (hasMore || loadingOlder) {
                        HStack {
                            Spacer()
                            if loadingOlder {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini)
                                    Text("正在加载更早记录…")
                                        .douFont(11.5)
                                        .foregroundStyle(.faint)
                                }
                                .padding(.vertical, 4)
                            } else if hasMore {
                                Button {
                                    Task { await model.conversation.loadOlder(in: everywhere) }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.up").douFont(10)
                                        Text("加载更早的记录")
                                    }
                                }
                                .buttonStyle(.coss(.ghost, size: .xs))
                            }
                            Spacer()
                        }
                    }

                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if Self.resumes(row, after: index > 0 ? rows[index - 1] : nil) {
                            TimeLine(at: row.at, entrance: row.entrance)
                        }
                        switch row {
                        case .item(let item): ItemView(item: item)
                        case .line(let line): LocalLineView(line: line)
                        }
                    }
                }
                .scrollTargetLayout()
                .frame(maxWidth: Self.column)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
                .frame(minHeight: size.height, alignment: .bottom)
            }
            .scrollPosition($position)
            .environment(\.bubbleWidth, max(300, (min(size.width - 40, Self.column)) * 0.78))
            // What scrolls under the bar, or down behind the composer, fades out instead of being cut off.
            .overlay {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.surface, .surface.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 20)
                    Spacer(minLength: 0)
                    LinearGradient(colors: [.surface.opacity(0), .surface], startPoint: .top, endPoint: .bottom).frame(height: 20)
                }
                .allowsHitTesting(false)
            }
            #if DEBUG
            .task(id: rows.count) {
                if let text = Capture.environment["DOU_CAPTURE_SCROLL"],
                   case .item(let item)? = rows.first(where: { if case .item(let item) = $0 { item.prompt.contains(text) } else { false } }) {
                    // After the column has settled at its end, or following the end takes it straight back.
                    try? await Task.sleep(for: .milliseconds(800))
                    following = false
                    position.scrollTo(id: item.id, anchor: .top)
                }
            }
            #endif
            // A row of 今天 asked for an item: also when it brought the conversation back from a page, so this view is new.
            .task(id: model.revealing?.token) {
                guard let id = model.revealing?.id else { return }
                try? await Task.sleep(for: .milliseconds(300))
                following = false
                // A little below the top, so its caption clears the fade under the head.
                withMotion(.panel) { position.scrollTo(id: id, anchor: UnitPoint(x: 0.5, y: 0.08)) }
                model.revealed()
            }
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onScrollGeometryChange(for: CGSize.self) { $0.containerSize } action: { size = $1 }
            .onScrollGeometryChange(for: Extent.self) {
                Extent(
                    content: $0.contentSize.height,
                    visibleMinY: $0.visibleRect.minY,
                    visibleEnd: $0.visibleRect.maxY,
                    viewport: $0.containerSize.height
                )
            } action: { old, new in
                atEnd = new.visibleEnd >= new.content - 24
                if new.content == old.content && new.viewport == old.viewport {
                    // Only scrolling moves the column with nothing else changed. Up and away from the end lets it rest there and
                    // back at the end follows again; a glide down to the end never stops it following.
                    if atEnd {
                        following = true
                    } else if new.visibleEnd < old.visibleEnd {
                        following = false
                    }
                } else if following {
                    // Rows arrived, a reply grew, or the composer grew: keep to the end. Measuring the distance to the end
                    // instead failed whenever the view shrank past the margin first.
                    let last = rows.last?.id
                    let glide = last != newest && rows.contains(where: { $0.id == newest })
                    newest = last
                    Task { @MainActor in
                        if glide {
                            withMotion(.panel) { position.scrollTo(edge: .bottom) }
                        } else {
                            position.scrollTo(edge: .bottom)
                        }
                    }
                    settle?.cancel()
                    settle = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        if !Task.isCancelled, following, !atEnd { position.scrollTo(edge: .bottom) }
                    }
                }
                // Near the top, or a thread too short to scroll at all, which would otherwise keep offering older entries
                // it may not have.
                let atTop = new.content > new.viewport + 80 && new.visibleMinY < 80 && old.visibleMinY >= 80
                if atTop || (new.content > 0 && new.content <= new.viewport),
                   model.conversation.hasMoreHistory(in: everywhere),
                   !model.conversation.loadingOlder {
                    Task { await model.conversation.loadOlder(in: everywhere) }
                }
            }
            .overlay {
                Group {
                    if rows.isEmpty {
                        if model.conversation.connection == .online {
                            Presence()
                        } else {
                            VStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text("正在连接 Dou…").douFont(12.5).foregroundStyle(.sub)
                            }
                        }
                    }
                }
                .transition(.opacity)
                .motion(.presence, value: [rows.isEmpty, model.conversation.connection == .online])
            }
            Composer()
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

/// When the conversation picked up again, centred above it: "今天 10:49", "昨天 21:35 · 飞书", "11 月 25 日 周三 20:15".
private struct TimeLine: View {
    let at: Date
    let entrance: Item.Entrance

    var body: some View {
        let day = at.dayHeading
        let older = day.name != "今天" && day.name != "昨天"
        let from = entrance == .feishu || entrance == .terminal ? " · " + entrance.label : ""
        Text("\(day.name)\(older ? " " + day.detail : "") \(at.clock)\(from)")
            .douFont(12)
            .foregroundStyle(.sub)
            .monospacedDigit()
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Grok Bot's conversation head: 44 high, the face at 20 points and the name, and at the far end the display button that
/// brings back the right column once it has been put away.
private struct Head: View {
    @Environment(Model.self) private var model

    var body: some View {
        Bar {
            Logo(size: 20)
            Text("Dou").douFont(13, weight: .medium)
            Spacer()
            if !model.showsPanel {
                Button { model.showsPanel = true } label: { Image(systemName: "display").douFont(14) }
                    .buttonStyle(.coss(.ghost, size: .icon))
                    .help("看 Dou 在做什么")
                    .padding(.trailing, -8)
                    .transition(.opacity)
            }
        }
    }
}

/// How wide a bubble may grow: Grok's 300 of its 383-point column, and the same share of a wider one.
extension EnvironmentValues {
    @Entry var bubbleWidth: CGFloat = 300
}

private struct Extent: Equatable {
    var content: CGFloat
    var visibleMinY: CGFloat
    var visibleEnd: CGFloat
    var viewport: CGFloat
}

/// An empty conversation: Dou's portrait, his name, and what to do. The only place the large face shows.
private struct Presence: View {
    var body: some View {
        VStack(spacing: 0) {
            Logo(size: 80)
            Text("Dou")
                .douFont(20, weight: .semibold)
                .padding(.top, 16)
            Text("跟 Dou 说点什么，或者让它记下来。")
                .douFont(14)
                .foregroundStyle(.sub)
                .padding(.top, 6)
        }
        .padding(.bottom, 40)
    }
}

private struct LocalLineView: View {
    @Environment(Model.self) private var model
    let line: LocalLine

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(line.text, systemImage: "exclamationmark.circle")
                .douFont(13)
                .foregroundStyle(.dangerFg)
                .textSelection(.enabled)
            Button { withMotion(.presence) { model.dismiss(line) } } label: {
                Image(systemName: "xmark").douFont(9.5, weight: .medium)
            }
            .buttonStyle(.coss(.ghost, size: .icon))
            .help("关掉")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }
}
