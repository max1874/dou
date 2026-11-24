import AppKit
import DouKit
import SwiftUI

/// Calm editorial full-archive conversation history view (`GET /v1/history`):
/// hairline-divided date sections with zero nested boxes, instant preloaded open,
/// cross-day full-text search, and one-click date jump pills.
struct HistoryView: View {
    @Environment(Model.self) private var model
    @State private var query = ""
    @State private var selectedDay: String? = nil
    @State private var selectedTopic: String? = nil
    @State private var items: [Item] = []
    @State private var days: [String] = []
    @State private var total = 0
    @State private var hasMore = false
    @State private var loading = false
    @State private var error: String?
    @State private var searchTask: Task<Void, Never>?
    /// Counts the searches and filters asked for, so a page answering an earlier one is dropped.
    @State private var generation = 0
    @State private var pageFailed = false

    private var activeItems: [Item] {
        if !items.isEmpty || !query.isEmpty || selectedDay != nil || selectedTopic != nil { return items }
        return model.conversation.cachedHistory?.items ?? []
    }

    private var activeDays: [String] {
        days.isEmpty ? model.conversation.historyDays : days
    }

    private var activeTotal: Int {
        total > 0 || !query.isEmpty || selectedDay != nil || selectedTopic != nil
            ? total
            : (model.conversation.cachedHistory?.total ?? 0)
    }

    private var groupedByDay: [(day: String, items: [Item])] {
        var buckets: [String: [Item]] = [:]
        for item in activeItems {
            let key = item.at.beijingDay
            buckets[key, default: []].append(item)
        }
        return buckets.keys.sorted(by: >).map { day in
            (day: day, items: (buckets[day] ?? []).sorted { $0.at > $1.at })
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Bar {
                Text("聊天记录").douFont(15, weight: .semibold)
                if activeTotal > 0 {
                    Text("\(activeTotal) 条 · \(activeDays.count) 天")
                        .douFont(12.5)
                        .foregroundStyle(.faint)
                        .monospacedDigit()
                }
                Spacer()
            }
            CossSeparator()

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    CossSearchField(placeholder: "搜索全部历史对话…", text: $query)
                    if !model.conversation.topics.isEmpty {
                        Menu {
                            Button("全部频道") { selectedTopic = nil }
                            Button("Dou") { selectedTopic = "" }
                            Divider()
                            ForEach(model.conversation.topics) { topic in
                                Button(topic.name) { selectedTopic = topic.id }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "line.3.horizontal.decrease").font(.system(size: 10.5))
                                Text(topicLabel)
                            }
                        }
                        .menuStyle(.button)
                        .buttonStyle(.coss(.secondary, size: .sm))
                    }
                }

                if !activeDays.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            dayChip(title: "全部", day: nil)
                            ForEach(activeDays, id: \.self) { day in
                                dayChip(title: formatDayLabel(day), day: day)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            CossSeparator()

            if let error {
                CossEmpty(title: "读取聊天记录失败", icon: "exclamationmark.triangle", description: error)
            } else if loading && activeItems.isEmpty {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在加载历史记录…").font(.system(size: 12.5)).foregroundStyle(.sub)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if activeItems.isEmpty {
                CossEmpty(
                    title: query.isEmpty ? "这一天还没有记录" : "没有找到匹配的历史记录",
                    icon: "clock.arrow.circlepath",
                    description: query.isEmpty ? "换一天看看，或回到 Dou 跟它说点什么。" : "换个关键词或清空日期筛选再试试。"
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 28) {
                        ForEach(groupedByDay, id: \.day) { group in
                            VStack(alignment: .leading, spacing: 0) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(formatDayHeader(group.day))
                                        .douFont(14, weight: .semibold)
                                        .foregroundStyle(.ink)
                                    Text("\(group.items.count) 条")
                                        .douFont(12.5)
                                        .foregroundStyle(.faint)
                                        .monospacedDigit()
                                    Spacer()
                                }
                                .padding(.bottom, 10)

                                CossSeparator()

                                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, entry in
                                    HistoryEntryRow(
                                        item: entry,
                                        topicName: entry.topic.flatMap { id in model.conversation.topics.first { $0.id == id }?.name }
                                    )
                                    if index < group.items.count - 1 {
                                        CossSeparator()
                                    }
                                }
                            }
                        }
                        // Reaching the end of what is loaded loads the page before it.
                        if hasMore {
                            Group {
                                if pageFailed {
                                    Button("没加载出来，再试一次") { pageFailed = false }
                                        .buttonStyle(.coss(.outline, size: .sm))
                                } else {
                                    ProgressView().controlSize(.small)
                                        .task(id: activeItems.count) { await loadMore() }
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(maxWidth: 700, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
        .task {
            if !model.historyQuery.isEmpty {
                query = model.historyQuery
                model.historyQuery = ""
            } else if let cached = model.conversation.cachedHistory, items.isEmpty {
                show(cached)
            }
            await reload()
        }
        .onChange(of: query) { _, _ in scheduleReload() }
        .onChange(of: selectedDay) { _, _ in Task { await reload() } }
        .onChange(of: selectedTopic) { _, _ in Task { await reload() } }
        // Anything said, answered or undone meanwhile shows up here by itself.
        .onChange(of: model.conversation.items.map { "\($0.id) \($0.status) \($0.commit)" }) { _, _ in scheduleReload(keepingOlder: true) }
    }

    private var topicLabel: String {
        guard let selectedTopic else { return "全部频道" }
        if selectedTopic.isEmpty { return "Dou" }
        return model.conversation.topics.first { $0.id == selectedTopic }?.name ?? selectedTopic
    }

    private func dayChip(title: String, day: String?) -> some View {
        let active = selectedDay == day
        return Button {
            selectedDay = day
        } label: {
            Text(title)
                .douFont(12.5, weight: active ? .medium : .regular)
                .foregroundStyle(active ? .onInk : .sub)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(active ? .ink : .frameBg, in: .capsule)
                .contentShape(.capsule)
                .motion(.press, value: active)
        }
        .buttonStyle(.plain)
    }

    private func scheduleReload(keepingOlder: Bool = false) {
        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            await reload(keepingOlder: keepingOlder)
        }
    }

    /// The latest page for the search and filters. Something said meanwhile (`keepingOlder`) refreshes that page only, so the
    /// older pages Max has scrolled to stay.
    private func reload(keepingOlder: Bool = false) async {
        if !keepingOlder { generation += 1 }
        let asked = generation
        loading = true
        error = nil
        do {
            let page = try await page()
            guard asked == generation else { return }
            if keepingOlder, let oldest = page.items.map(\.at).min(), items.count > page.items.count {
                items = page.items + items.filter { $0.at < oldest }
                days = page.days
                total = page.total
            } else {
                show(page)
            }
        } catch {
            guard asked == generation else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func loadMore() async {
        guard let oldest = items.map(\.at).min() else { return }
        let asked = generation
        do {
            let page = try await page(before: oldest)
            guard asked == generation else { return }
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            hasMore = page.hasMore
        } catch {
            if asked == generation, !Task.isCancelled { pageFailed = true }
        }
    }

    private func page(before: Date? = nil) async throws -> HistoryPage {
        try await model.conversation.fetchHistory(
            before: before,
            query: query.trimmingCharacters(in: .whitespacesAndNewlines),
            day: selectedDay,
            topic: selectedTopic,
            limit: 100
        )
    }

    private func show(_ page: HistoryPage) {
        pageFailed = false
        items = page.items
        days = page.days
        total = page.total
        hasMore = page.hasMore
    }

    private func formatDayLabel(_ day: String) -> String {
        let today = Date.now.beijingDay
        let yesterday = Date.now.addingTimeInterval(-86_400).beijingDay
        if day == today { return "今天" }
        if day == yesterday { return "昨天" }
        let parts = day.split(separator: "-")
        if parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) {
            return "\(m) 月 \(d) 日"
        }
        return day
    }

    private func formatDayHeader(_ day: String) -> String {
        let label = formatDayLabel(day)
        return label == day ? day : "\(label) · \(day)"
    }
}

private struct HistoryEntryRow: View {
    let item: Item
    let topicName: String?
    @State private var expanded = false
    @State private var copied = false

    private var isLongReply: Bool { item.text.count > 260 }

    private var metaLine: String {
        let source: String? = switch (item.kind, item.entrance) {
        case (.notice, .schedule): "定时提醒"
        case (.notice, _): "系统"
        case (_, .schedule): "定时任务"
        case (_, .feishu): "飞书"
        case (_, .app): nil
        case (_, .terminal): "终端"
        }
        return ([item.at.clock, source, topicName] as [String?]).compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(metaLine)
                    .douFont(12)
                    .foregroundStyle(.faint)
                    .monospacedDigit()
                Spacer()
                if !item.text.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.text, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                            .font(.system(size: 12))
                            .foregroundStyle(copied ? .okFg : .faint)
                            .motion(.swap, value: copied)
                    }
                    .buttonStyle(.coss(.ghost, size: .icon))
                    .help(copied ? "已复制" : "复制回复")
                }
            }

            if item.kind == .task, item.entrance != .schedule, !item.prompt.isEmpty {
                Text(item.prompt)
                    .douFont(15, weight: .medium)
                    .foregroundStyle(.ink)
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(.line).frame(width: 2)
                    }
            }

            if !item.text.isEmpty {
                if expanded || !isLongReply {
                    ReplyText(text: item.text)
                } else {
                    Text(Markdown.inlinePlain(item.text))
                        .douFont(14.5)
                        .foregroundStyle(.sub)
                        .lineSpacing(4)
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
                if isLongReply {
                    Button(expanded ? "收起" : "展开全文") {
                        withMotion(.expand) { expanded.toggle() }
                    }
                    .buttonStyle(.plain)
                    .douFont(12.5, weight: .medium)
                    .foregroundStyle(.sub)
                    .padding(.top, 1)
                }
            }
        }
        .padding(.vertical, 14)
    }
}
