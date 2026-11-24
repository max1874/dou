import DouKit
import SwiftUI

/// Dou's conversation for the selected thread (main Dou or a Topic): no header bar, a calm reading column with Beijing date
/// dividers and automatic upward pagination; Dou's portrait appears only while a thread is still empty.
struct ConversationView: View {
    @Environment(Model.self) private var model
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var height: CGFloat = 0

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
                    if !rows.isEmpty {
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
                            } else {
                                Text("已加载全部历史记录")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.faint)
                                    .padding(.vertical, 4)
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
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { height = $1 }
            .onScrollGeometryChange(for: Extent.self) {
                Extent(
                    content: $0.contentSize.height,
                    visibleMinY: $0.visibleRect.minY,
                    visibleEnd: $0.visibleRect.maxY,
                    viewport: $0.containerSize.height
                )
            } action: { old, new in
                if new.content != old.content, old.visibleEnd >= old.content - 24 {
                    position.scrollTo(edge: .bottom)
                }
                if new.content > new.viewport + 80,
                   new.visibleMinY < 80,
                   old.visibleMinY >= 80,
                   model.conversation.hasMoreHistory(in: topicId),
                   !model.conversation.loadingOlder {
                    Task { await model.conversation.loadOlder(in: topicId) }
                }
            }
            .overlay {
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
            Composer()
        }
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
    let line: LocalLine

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: line.isError ? "exclamationmark.circle" : "terminal")
                .font(.system(size: 12))
                .foregroundStyle(line.isError ? .dangerFg : .sub)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                if let command = line.command {
                    Text(command).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.sub)
                }
                Text(line.text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(line.isError ? .dangerFg : .ink)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(line.isError ? .danger.opacity(0.06) : .frameBg, in: .rect(cornerRadius: 10, style: .continuous))
    }
}
