import SwiftUI

/// What was found in everything said, newest first under a line per day, standing in for the conversation while the
/// search field holds words.
public struct SearchResults: View {
    @Environment(Conversation.self) private var conversation
    private let query: String
    @State private var items: [Item] = []
    @State private var hasMore = false
    @State private var loading = true
    @State private var error: String?

    public init(query: String) { self.query = query }

    private var days: [(day: String, items: [Item])] {
        Dictionary(grouping: items) { $0.at.beijingDay }
            .sorted { $0.key > $1.key }
            .map { (day: $0.key, items: $0.value.sorted { $0.at > $1.at }) }
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Tokens.exchangeGap) {
                ForEach(days, id: \.day) { day in
                    let heading = day.items[0].at.dayHeading
                    Text("\(heading.name) \(heading.detail)")
                        .text(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(day.items) { ItemView(item: $0).placed($0.id) }
                }
                if hasMore {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).task { await load(more: true) }
                }
            }
            .frame(maxWidth: Tokens.column)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .keepsPlace()
        .overlay {
            if let error {
                ContentUnavailableView { Label("没能搜索", icon: .search, size: 44) } description: { Text(error) }
            } else if items.isEmpty {
                if loading { ProgressView().controlSize(.small) } else { ContentUnavailableView { Label("没有找到「\(query)」", icon: .search, size: 44) } }
            }
        }
        // Typing waits a moment before asking, and each new query drops the one before.
        .task(id: query) {
            loading = true
            try? await Task.sleep(for: .milliseconds(220))
            if !Task.isCancelled { await load(more: false) }
        }
        // An undo can change an archived result, which only a new search brings back.
        .onChange(of: conversation.historyChanges) { Task { await load(more: false) } }
        .onChange(of: conversation.connection) { _, connection in
            if connection == .online { Task { await load(more: false) } }
        }
    }

    private func load(more: Bool) async {
        let asked = query
        do {
            let page = try await conversation.fetchHistory(before: more ? items.map(\.at).min() : nil, query: asked, limit: 30)
            guard asked == query, !Task.isCancelled else { return }
            let known = Set(more ? items.map(\.id) : [])
            items = (more ? items : []) + page.items.filter { !known.contains($0.id) }
            hasMore = page.hasMore && !page.items.isEmpty
            error = nil
        } catch {
            guard asked == query, !Task.isCancelled else { return }
            hasMore = false
            if !more { self.error = error.localizedDescription }
        }
        loading = false
    }
}
