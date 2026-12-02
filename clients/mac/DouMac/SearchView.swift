import AppKit
import DouKit
import SwiftUI

/// The search page the rail and ⌘F open: a field at the top, and under it what was found in everything said
/// (`GET /v1/history`), newest first under a heading per day. Escape goes back to the conversation.
struct SearchView: View {
    @Environment(Model.self) private var model
    @State private var items: [Item] = []
    @State private var hasMore = false
    @State private var loading = true
    @State private var error: String?
    /// Counts the searches asked for, so a page answering an earlier one is dropped.
    @State private var generation = 0
    @State private var pageFailed = false

    private var query: String { model.search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var byDay: [(day: String, items: [Item])] {
        Dictionary(grouping: items) { $0.at.beijingDay }
            .sorted { $0.key > $1.key }
            .map { (day: $0.key, items: $0.value.sorted { $0.at > $1.at }) }
    }

    var body: some View {
        VStack(spacing: 0) {
            SearchBox()
                .frame(maxWidth: 560)
                .padding(.horizontal, 28)
                .padding(.top, 4)
                .frame(maxWidth: .infinity)
            results.frame(maxHeight: .infinity)
        }
        // Typing waits a moment before asking, and each new query drops the one before.
        .task(id: query) {
            guard !query.isEmpty else { return items = [] }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            await search()
        }
        .onChange(of: model.conversation.connection) { _, connection in
            if connection == .online, !query.isEmpty { Task { await search() } }
        }
        // An undo can change an archived result, which only a new search brings back.
        .onChange(of: model.conversation.historyChanges) {
            if !query.isEmpty { Task { await search() } }
        }
    }

    @ViewBuilder private var results: some View {
        Group {
            if query.isEmpty {
                Text("点开搜索结果里的出处，可以重看当时引用的原文。")
                    .douFont(13)
                    .foregroundStyle(.faint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, 80)
            } else if let error {
                CossEmpty(title: "没搜成", icon: "exclamationmark.triangle", description: error)
            } else if items.isEmpty {
                if loading {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    CossEmpty(title: "没找到「\(query)」", icon: "magnifyingglass", description: "换个词再试试。")
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 28) {
                        ForEach(byDay, id: \.day) { group in
                            VStack(alignment: .leading, spacing: 0) {
                                let heading = group.items[0].at.dayHeading
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(heading.name).douFont(14, weight: .semibold)
                                    Text(heading.detail).douFont(12.5).foregroundStyle(.faint)
                                }
                                .padding(.bottom, 10)
                                CossSeparator()
                                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                    if index > 0 { CossSeparator() }
                                    // A result still in the conversation shows it as it is now, undone or not.
                                    SearchResultRow(item: model.conversation.items.first { $0.id == item.id } ?? item)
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
                                        .task(id: items.count) { await loadMore() }
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func search() async {
        generation += 1
        let asked = generation
        loading = true
        error = nil
        do {
            let page = try await page()
            guard asked == generation else { return }
            items = page.items
            hasMore = page.hasMore
            pageFailed = false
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
        try await model.conversation.fetchHistory(before: before, query: query, limit: 100)
    }
}

/// The field: 32 high, a 9 per cent grey with a hairline, as Grok draws its search; it takes the cursor whenever the page is
/// asked for, and Escape clears it and goes back to the conversation.
private struct SearchBox: View {
    @Environment(Model.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").douFont(13).foregroundStyle(.sub)
            TextField("", text: $model.search, prompt: Text("搜索消息、出处原文或附件名").foregroundStyle(.faint))
                .textFieldStyle(.plain)
                .douFont(14)
                .focused($focused)
                .onExitCommand { model.select(.dou) }
            if !model.search.isEmpty {
                Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.faint) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(.frameBg, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.line, lineWidth: 0.5))
        .task(id: model.focusesSearch) {
            guard model.focusesSearch else { return }
            focused = true
            model.focusesSearch = false
        }
    }
}

/// One thing said that matched: when and where, what Max said, and Dou's reply, folded when it is long.
private struct SearchResultRow: View {
    let item: Item
    @State private var expanded = false

    private var isLongReply: Bool { item.text.count > 260 }

    private var meta: String {
        let source: String? = switch (item.kind, item.entrance) {
        case (.notice, .schedule): "定时提醒"
        case (.notice, _): nil
        case (.task, .schedule): "定时任务"
        case (.task, let entrance): entrance.place
        }
        return ([item.at.clock, source] as [String?]).compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(meta)
                .douFont(12)
                .foregroundStyle(.faint)
                .monospacedDigit()

            if let quote = item.quote { Text(quote.line).douFont(12).foregroundStyle(.sub) }
            if item.kind == .task, item.entrance != .schedule, !item.words.isEmpty {
                Text(item.words)
                    .douFont(15, weight: .medium)
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
            }
            if !item.ownImages.isEmpty { MessageImages(names: item.ownImages) }
            if !item.files.isEmpty { SentFiles(files: item.files) }

            if !item.text.isEmpty {
                if expanded || !isLongReply {
                    ReplyText(text: item.text, verbatim: item.verbatim)
                } else {
                    Text(verbatim: item.verbatim ? item.text : Markdown.inlinePlain(item.text))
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
                }
            }
            if !item.citations.isEmpty { Quotes(citations: item.citations) }
            if !item.changes.isEmpty { FlowLayout(spacing: 6) { ChangeChips(item: item) } }
        }
        .padding(.vertical, 14)
    }
}
