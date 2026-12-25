import SwiftUI

/// Everything said and every note, searched: the field, over what Dou last wrote down until there are words, then the messages
/// that hold them, newest first, and the notes that do.
public struct SearchPage: View {
    @Binding private var text: String
    private let close: () -> Void
    @FocusState private var focused: Bool
    @State private var opened = false

    public init(text: Binding<String>, close: @escaping () -> Void) {
        _text = text
        self.close = close
    }

    public var body: some View {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        SearchResults(query: query)
            .safeAreaBar(edge: .top, spacing: 0) {
                HStack(spacing: 12) {
                    HStack(spacing: 11) {
                        Icon(.search, size: 17).foregroundStyle(.tertiary)
                        TextField("搜索", text: $text, prompt: Text(verbatim: ""))
                            .textFieldStyle(.plain)
                            .text(.body)
                            .tint(Tokens.accent)
                            .focused($focused)
                            .autocorrectionDisabled()
                            #if os(macOS)
                            .onExitCommand(perform: close)
                            #else
                            .textInputAutocapitalization(.never)
                            .submitLabel(.search)
                            #endif
                        #if os(macOS)
                        // Escape leaves; the rail is the other way out.
                        if !text.isEmpty {
                            Button { (text, focused) = ("", true) } label: { closeIcon }.buttonStyle(PressStyle()).accessibilityLabel("清空")
                        }
                        #endif
                    }
                    .padding(.leading, 17)
                    .padding(.trailing, 10)
                    .frame(minHeight: 46)
                    .background(Tokens.field, in: .capsule)
                    #if os(iOS)
                    closeButton
                    #endif
                }
                .frame(maxWidth: Self.column)
                #if os(macOS)
                .padding(.horizontal, 28)
                .padding(.top, 4)
                #else
                .padding(.leading, 20)
                .padding(.trailing, 12)
                .padding(.top, 6)
                #endif
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
                // What scrolls fades into the page under the field, as it does under the bar.
                .background {
                    VStack(spacing: 0) {
                        Tokens.paper
                        LinearGradient(colors: [Tokens.paper, Tokens.paper.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 14)
                    }
                    .padding(.bottom, -14)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                }
            }
            // Once: back from a note, the keyboard would cover what Max came back to. A turn later, since the
            // Mac's field is not there yet to take the cursor when the page appears.
            .task {
                guard !opened else { return }
                opened = true
                await Task.yield()
                focused = true
            }
    }

    /// As wide as what stands under it before there are words.
    fileprivate static let column: CGFloat = {
        #if os(macOS)
        1120
        #else
        Tokens.column
        #endif
    }()

    #if os(iOS)
    private var closeButton: some View {
        Button(action: close) { closeIcon }.buttonStyle(PressStyle()).accessibilityLabel("关掉搜索")
    }
    #endif

    private var closeIcon: some View { Icon(.close, size: 17).foregroundStyle(.secondary).frame(width: 32, height: 32) }
}

private struct SearchResults: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    let query: String
    @State private var items: [Item] = []
    @State private var notes: [FoundNote] = []
    @State private var hasMore = false
    @State private var asked: String?
    @State private var error: String?

    /// How many messages come before the notes; older ones go on after them, so notes are never pages away.
    private static let ahead = 6

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Tokens.exchangeGap) {
                if query.isEmpty {
                    RecentView().padding(.top, 22)
                } else {
                    messages(items.prefix(Self.ahead))
                    if !notes.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(notes.enumerated()), id: \.element) { index, note in
                                Button { actions.open(.note(NoteReference(path: note.path, line: note.line))) } label: {
                                    Line(first: index == 0) {
                                        Found(note.path.noteName, mine: false).lineLimit(1)
                                        Spacer(minLength: 12)
                                        Text(note.path.noteFolder.replacing("/", with: " / ")).text(.callout).foregroundStyle(.tertiary)
                                            .lineLimit(1).truncationMode(.head)
                                    }
                                }
                                .buttonStyle(PressStyle())
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 18)
                    }
                    messages(items.dropFirst(Self.ahead))
                    if hasMore { Typing().frame(maxWidth: .infinity).padding(20).task { await load(more: true) } }
                    if let error {
                        Trouble(error)
                    } else if asked == query, items.isEmpty, notes.isEmpty {
                        Text("没说过「\(query)」").text(.body).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 120)
                    }
                }
            }
            .frame(maxWidth: query.isEmpty ? SearchPage.column : Tokens.column)
            #if os(macOS)
            .padding(.horizontal, 28)
            #else
            .padding(.horizontal, 20)
            #endif
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .scrollEdgeEffectHidden(true, for: .top)
        .environment(\.searched, query.split(whereSeparator: \.isWhitespace).map(String.init))
        // Typing waits a moment before asking, and each new query drops the one before.
        .task(id: query) {
            guard !query.isEmpty else { return (items, notes, hasMore, asked, error) = ([], [], false, nil, nil) }
            try? await Task.sleep(for: .milliseconds(220))
            if !Task.isCancelled { await load(more: false) }
        }
        // An undo can change an archived result, which only a new search brings back.
        .onChange(of: conversation.historyChanges) { Task { await load(more: false) } }
        .onChange(of: conversation.connection) { _, connection in
            if connection == .online { Task { await load(more: false) } }
        }
    }

    private func messages(_ items: ArraySlice<Item>) -> some View {
        ForEach(items) { item in
            TimeLine(at: item.at, entrance: item.entrance)
            FoundItem(item: item)
        }
    }

    private func load(more: Bool) async {
        let query = query
        guard !query.isEmpty else { return }
        do {
            // A Dou from before it searched notes has none to show.
            async let found = more ? notes : (try? conversation.client?.notes(matching: query)) ?? []
            let page = try await conversation.fetchHistory(before: more ? items.map(\.at).min() : nil, query: query, limit: 30)
            guard query == self.query, !Task.isCancelled else { return }
            let known = Set(more ? items.map(\.id) : [])
            items = ((more ? items : []) + page.items.filter { !known.contains($0.id) }).sorted { $0.at > $1.at }
            hasMore = page.hasMore && !page.items.isEmpty
            error = nil
            let matching = await found
            guard query == self.query, !Task.isCancelled else { return }
            notes = matching
        } catch {
            guard query == self.query, !Task.isCancelled else { return }
            hasMore = false
            if !more { self.error = error.localizedDescription }
        }
        asked = query
    }
}

/// The side of an exchange that says all of it, or both when the words are spread over them, a file or a source.
private struct FoundItem: View {
    @Environment(\.searched) private var searched
    let item: Item

    var body: some View {
        let asked = holds(item.words), answered = holds(item.text)
        if item.isExchange, asked != answered {
            if asked { ItemView(item: item).prompt } else { Answer(item: item) }
        } else {
            ItemView(item: item)
            // A background task's answer stands elsewhere in the conversation; here it belongs to its question.
            if item.isExchange, item.threaded { Answer(item: item) }
        }
    }

    private func holds(_ text: String) -> Bool { searched.allSatisfy { text.localizedCaseInsensitiveContains($0) } }
}
