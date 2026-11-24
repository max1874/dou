import DouKit
import SwiftUI

/// Dou's conversation for the selected thread (main Dou or a Topic):
/// calm, unboxed reading column with subtle Beijing date dividers and automatic upward pagination.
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
    private var trimmedQuery: String { model.search.trimmingCharacters(in: .whitespaces) }

    private var rows: [Row] {
        let query = trimmedQuery
        let topicLines = model.lines.filter { $0.topic == topicId }
        var lines = query.isEmpty ? topicLines[...] : []
        var rows: [Row] = []
        for item in model.conversation.items where item.topic == topicId && (query.isEmpty || item.contains(query)) {
            while let line = lines.first, line.at < item.at {
                rows.append(.line(line))
                lines.removeFirst()
            }
            rows.append(.item(item))
        }
        return rows + lines.map(Row.line)
    }

    private var subtitle: String {
        let modelLabel = modelName(model.conversation.model)
        if let topic, topic.id == "mail", !model.conversation.mailAccounts.isEmpty {
            return "\(model.conversation.mailAccounts.count) 个邮箱 · \(modelLabel)"
        }
        return modelLabel
    }

    var body: some View {
        @Bindable var model = model
        let hasMore = model.conversation.hasMoreHistory(in: topicId)
        let loadingOlder = model.conversation.loadingOlder

        VStack(spacing: 0) {
            Bar {
                if let topic {
                    TopicBadge(icon: topic.icon, size: 24)
                    Text(topic.name).font(.system(size: 14, weight: .semibold))
                } else {
                    Logo(size: 24)
                    Text("Dou").font(.system(size: 14, weight: .semibold))
                }
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.faint)
                }
                Spacer()
                Button { model.openHistory() } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.coss(.ghost, size: .icon))
                .help("聊天记录与全文搜索 (⌘K)")

                if let topic {
                    Button { model.inspect(.topic(topic.id)) } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.coss(.ghost, size: .icon))
                    .help("频道设置")
                }
                Button { model.showsInspector.toggle() } label: {
                    Image(systemName: "sidebar.trailing")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.coss(.ghost, size: .icon))
                .help(model.showsInspector ? "隐藏检查器" : "显示检查器")
            }
            CossSeparator()

            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if trimmedQuery.isEmpty && !rows.isEmpty {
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
                .frame(maxWidth: 680)
                .padding(.horizontal, 28)
                .padding(.top, 16)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
                .frame(minHeight: height, alignment: .bottom)
            }
            .scrollPosition($position)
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
                if trimmedQuery.isEmpty,
                   new.content > new.viewport + 80,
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
                        if let topic {
                            CossEmpty(
                                title: topic.name,
                                icon: topic.icon.isEmpty ? "folder" : topic.icon,
                                description: topic.instructions.isEmpty
                                    ? "在这个频道里和 Dou 聊 \(topic.name) 相关的事，记忆与 ~/AI 互通。"
                                    : topic.instructions
                            )
                        } else {
                            CossEmpty(
                                title: "还没跟 Dou 说过话",
                                icon: "bubble.left.and.bubble.right",
                                description: "在下面问 Dou，或者让它记下点什么。"
                            )
                        }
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
                .font(.system(size: 11, weight: .medium))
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

private extension Item {
    func contains(_ query: String) -> Bool {
        ([prompt, text] + events).contains { $0.localizedCaseInsensitiveContains(query) }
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
