import DouKit
import SwiftUI

/// Dou's conversation for the selected thread (main Dou or a Topic): no header bar, a calm reading column with Beijing date
/// dividers and automatic upward pagination; Dou's portrait appears only while a thread is still empty.
struct ConversationView: View {
    @Environment(Model.self) private var model
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var height: CGFloat = 0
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
    }

    private var topicId: String? { model.activeTopicId }
    private var topic: Topic? { model.activeTopic }

    private var rows: [Row] {
        var lines = model.lines.filter { $0.topic == topicId }[...]
        var rows: [Row] = []
        for item in model.conversation.items where item.topic == topicId {
            while let line = lines.first, line.at < item.at {
                rows.append(.line(line))
                lines.removeFirst()
            }
            rows.append(.item(item))
        }
        return rows + lines.map(Row.line)
    }

    var body: some View {
        let hasMore = model.conversation.hasMoreHistory(in: topicId)
        let loadingOlder = model.conversation.loadingOlder

        VStack(spacing: 0) {
            // No header bar: just room to drag the window by.
            Color.clear
                .frame(height: 28)
                .contentShape(.rect)
                .gesture(WindowDragGesture())

            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if !rows.isEmpty && (hasMore || loadingOlder) {
                        HStack {
                            Spacer()
                            if loadingOlder {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini)
                                    Text("正在加载更早记录…")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.faint)
                                }
                                .padding(.vertical, 4)
                            } else if hasMore {
                                Button {
                                    Task { await model.conversation.loadOlder(in: topicId) }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.up").font(.system(size: 10))
                                        Text("加载更早的记录")
                                    }
                                }
                                .buttonStyle(.coss(.ghost, size: .xs))
                            }
                            Spacer()
                        }
                    }

                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        let day = row.at.beijingDay
                        let prevDay = index > 0 ? rows[index - 1].at.beijingDay : nil
                        if row.at.timeIntervalSince1970 > 0 && day != prevDay {
                            DaySeparator(label: row.at.dayDivider)
                        }
                        switch row {
                        case .item(let item): ItemView(item: item)
                        case .line(let line): LocalLineView(line: line)
                        }
                    }
                }
                .scrollTargetLayout()
                .frame(maxWidth: 720)
                .padding(.horizontal, 28)
                .padding(.top, 16)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
                .frame(minHeight: height, alignment: .bottom)
            }
            .scrollPosition($position)
            #if DEBUG
            .task(id: rows.count) {
                if let text = Capture.environment["DOU_CAPTURE_SCROLL"],
                   case .item(let item)? = rows.first(where: { if case .item(let item) = $0 { item.prompt.contains(text) } else { false } }) {
                    position.scrollTo(id: item.id, anchor: .top)
                }
            }
            #endif
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            // Main Dou and every 频道 share this view, so another thread opens at its end, not wherever the last one was left.
            .onChange(of: topicId) {
                following = true
                position.scrollTo(edge: .bottom)
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { height = $1 }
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
                    // Rows arrived, a reply grew, or the status line took room: keep to the end. Measuring the distance to the
                    // end instead failed whenever the status line shrank the view past the margin first.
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
                   model.conversation.hasMoreHistory(in: topicId),
                   !model.conversation.loadingOlder {
                    Task { await model.conversation.loadOlder(in: topicId) }
                }
            }
            .overlay {
                Group {
                    if rows.isEmpty {
                        if model.conversation.connection == .online {
                            Presence(topic: topic)
                        } else {
                            VStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text("正在连接 Dou…").font(.system(size: 12.5)).foregroundStyle(.sub)
                            }
                        }
                    }
                }
                .transition(.opacity)
                .motion(.presence, value: [rows.isEmpty, model.conversation.connection == .online])
            }
            Composer()
        }
        .motion(.presence, value: StatusLine.shows(in: model))
    }
}

private struct DaySeparator: View {
    let label: String

    var body: some View {
        HStack(spacing: 12) {
            CossSeparator()
            Text(label)
                .douFont(12, weight: .medium)
                .foregroundStyle(.faint)
            CossSeparator()
        }
        .padding(.vertical, 2)
    }
}

private struct Extent: Equatable {
    var content: CGFloat
    var visibleMinY: CGFloat
    var visibleEnd: CGFloat
    var viewport: CGFloat
}

/// An empty thread: Dou's portrait (or the Topic's), its name, and what the thread is for. The only place the large face shows.
private struct Presence: View {
    @Environment(Model.self) private var model
    let topic: Topic?

    var body: some View {
        VStack(spacing: 0) {
            if let topic {
                TopicBadge(icon: topic.icon, size: 80)
            } else {
                Logo(size: 80)
            }
            Text(topic?.name ?? "Dou")
                .douFont(20, weight: .semibold)
                .padding(.top, 16)
            Text(description)
                .douFont(14)
                .foregroundStyle(.sub)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .padding(.top, 6)
            if let topic {
                Button("频道设置") { model.inspect(.topic(topic.id)) }
                    .buttonStyle(.coss(.ghost, size: .sm))
                    .padding(.top, 12)
            }
        }
        .padding(.bottom, 40)
    }

    private var description: String {
        guard let topic else { return "跟 Dou 说点什么，或者让它记下来。" }
        return topic.instructions.isEmpty ? "这里只说\(topic.name)的事。Dou 还是同一个 Dou。" : topic.instructions
    }
}

private struct LocalLineView: View {
    @Environment(Model.self) private var model
    let line: LocalLine

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(line.text, systemImage: "exclamationmark.circle")
                .font(.system(size: 13))
                .foregroundStyle(.dangerFg)
                .textSelection(.enabled)
            Button { withMotion(.presence) { model.dismiss(line) } } label: {
                Image(systemName: "xmark").font(.system(size: 9.5, weight: .medium))
            }
            .buttonStyle(.coss(.ghost, size: .icon))
            .help("关掉")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }
}
