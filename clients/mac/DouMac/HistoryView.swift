import AppKit
import DouKit
import SwiftUI

/// Dedicated full-archive conversation history view (`GET /v1/history`):
/// searches across every archived Beijing day without the live snapshot's 40-item window limit,
/// styled with `coss.com/ui` `CossFrame`, `CossSearchField`, `CossBadge`, and `CossEmpty`.
struct HistoryView: View {
    @Environment(Model.self) private var model
    @State private var query = ""
    @State private var selectedDay: String? = nil
    @State private var selectedTopic: String? = nil // nil = all, "" = main Dou, otherwise topic id
    @State private var items: [Item] = []
    @State private var days: [String] = []
    @State private var total = 0
    @State private var loading = false
    @State private var error: String?
    @State private var searchTask: Task<Void, Never>?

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
        @Bindable var model = model
        VStack(spacing: 0) {
            Bar {
                Text("聊天记录").font(.system(size: 14, weight: .semibold))
                if activeTotal > 0 {
                    CossBadge(text: "\(activeTotal) 条", variant: .secondary)
                }
                if !activeDays.isEmpty {
                    Text("\(activeDays.count) 天归档")
                        .font(.system(size: 12))
                        .foregroundStyle(.faint)
                }
                Spacer()
                Button {
                    Task { await reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.coss(.ghost, size: .icon))
                .disabled(loading)
                .help("刷新聊天记录")

                Button { model.showsInspector.toggle() } label: {
                    Image(systemName: "sidebar.trailing")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.coss(.ghost, size: .icon))
                .help(model.showsInspector ? "隐藏检查器" : "显示检查器")
            }
            CossSeparator()

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    CossSearchField(placeholder: "搜索全部历史对话（跨天全文检索）…", text: $query)
                    if !model.conversation.topics.isEmpty {
                        Menu {
                            Button("全部频道") { selectedTopic = nil }
                            Button("Dou 主线") { selectedTopic = "" }
                            Divider()
                            ForEach(model.conversation.topics) { topic in
                                Button(topic.name) { selectedTopic = topic.id }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "line.3.horizontal.decrease")
                                    .font(.system(size: 11))
                                Text(topicLabel)
                            }
                        }
                        .menuStyle(.button)
                        .buttonStyle(.coss(.outline, size: .sm))
                    }
                }

                if !activeDays.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            dayChip(title: "全部日期", day: nil)
                            ForEach(activeDays, id: \.self) { day in
                                dayChip(title: formatDayLabel(day), day: day)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                }
            }
            .padding(.horizontal, 22)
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
                    description: query.isEmpty ? "切换其他日期看看，或回到主对话和 Dou 聊点什么。" : "换个关键词或清空日期筛选再试试。"
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(groupedByDay, id: \.day) { group in
                            CossFrame {
                                CossFrameHeader(formatDayHeader(group.day)) {
                                    CossBadge(text: "\(group.items.count) 条", variant: .outline)
                                }
                                ForEach(group.items) { entry in
                                    HistoryEntryPanel(
                                        item: entry,
                                        topicName: entry.topic.flatMap { id in model.conversation.topics.first { $0.id == id }?.name }
                                    )
                                }
                            }
                        }
                    }
                    .frame(maxWidth: 740, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
        .task {
            if !model.historyQuery.isEmpty {
                query = model.historyQuery
                model.historyQuery = ""
            } else if let cached = model.conversation.cachedHistory, items.isEmpty {
                items = cached.items
                days = cached.days
                total = cached.total
            }
            await reload()
        }
        .onChange(of: query) { _, _ in scheduleReload() }
        .onChange(of: selectedDay) { _, _ in Task { await reload() } }
        .onChange(of: selectedTopic) { _, _ in Task { await reload() } }
    }

    private var topicLabel: String {
        guard let selectedTopic else { return "全部频道" }
        if selectedTopic.isEmpty { return "Dou 主线" }
        return model.conversation.topics.first { $0.id == selectedTopic }?.name ?? selectedTopic
    }

    private func dayChip(title: String, day: String?) -> some View {
        let active = selectedDay == day
        return Button {
            selectedDay = day
        } label: {
            Text(title)
        }
        .buttonStyle(.coss(active ? .primary : .outline, size: .xs))
    }

    private func scheduleReload() {
        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            await reload()
        }
    }

    private func reload() async {
        loading = true
        error = nil
        do {
            let page = try await model.conversation.fetchHistory(
                query: query.trimmingCharacters(in: .whitespacesAndNewlines),
                day: selectedDay,
                topic: selectedTopic,
                limit: 100
            )
            items = page.items
            days = page.days
            total = page.total
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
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

private struct HistoryEntryPanel: View {
    let item: Item
    let topicName: String?
    @State private var expanded = false
    @State private var copied = false

    private var isLongReply: Bool { item.text.count > 280 }

    private var entranceBadge: String {
        switch (item.kind, item.entrance) {
        case (.notice, .schedule): "定时提醒"
        case (.notice, _): "系统事件"
        case (_, .schedule): "定时任务"
        case (_, .feishu): "飞书"
        case (_, .app): "App"
        case (_, .terminal): "终端"
        }
    }

    var body: some View {
        CossFramePanel(padding: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(item.at.clock)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.sub)
                        .monospacedDigit()
                    CossBadge(text: entranceBadge, variant: .secondary)
                    if let topicName {
                        CossBadge(text: topicName, variant: .outline)
                    }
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
                            HStack(spacing: 4) {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10.5))
                                Text(copied ? "已复制" : "复制")
                            }
                        }
                        .buttonStyle(.coss(.ghost, size: .xs))
                    }
                }

                if item.kind == .task, item.entrance != .schedule, !item.prompt.isEmpty {
                    Text(item.prompt)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.ink)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.frameBg, in: .rect(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.line.opacity(0.6), lineWidth: 0.75))
                }

                if !item.text.isEmpty {
                    if expanded || !isLongReply {
                        ReplyText(text: item.text)
                    } else {
                        Text(Markdown.inlinePlain(item.text))
                            .font(.system(size: 13.5))
                            .foregroundStyle(.sub)
                            .lineSpacing(3.5)
                            .lineLimit(4)
                            .textSelection(.enabled)
                    }
                    if isLongReply {
                        Button(expanded ? "收起全文" : "展开全文") {
                            withAnimation(.snappy(duration: 0.18)) { expanded.toggle() }
                        }
                        .buttonStyle(.coss(.outline, size: .xs))
                    }
                }
            }
        }
    }
}
