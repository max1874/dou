import DouKit
import SwiftUI

/// The one window: the conversation, and beside it, when asked for, the timetable, a job or a note. Everything around it
/// is the system's: its toolbar, its search field, its inspector.
struct MainView: View {
    @Environment(Model.self) private var model

    @FocusState private var searchFocused: Bool

    private var query: String { model.search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        @Bindable var model = model
        Group {
            if query.isEmpty {
                ConversationList(lines: model.lines, dismiss: { line in withMotion(.presence) { model.dismiss(line) } }) {
                    Composer(draft: $model.draft, attachments: $model.attachments,
                             send: { await model.send($0, attachments: $1) }, stop: { await model.stop($0) })
                }
            } else {
                SearchResults(query: query)
            }
        }
        .frame(minWidth: 440, minHeight: 420)
        .inspector(isPresented: $model.showsInspector) {
            Inspector().inspectorColumnWidth(min: 300, ideal: 360, max: 520)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Face(size: 24, online: model.conversation.connection == .online).padding(.horizontal, 4)
            }
            .sharedBackgroundVisibility(.hidden)
            if model.conversation.connection == .unpaired {
                ToolbarItem { Button("重新配对…", action: model.disconnectRemote) }
            }
            ToolbarItem {
                Button("定时任务", systemImage: "clock", action: model.toggleSchedule).help("定时任务")
            }
            // A field of its own width: the system's searchable field takes all the room a wide window has.
            ToolbarItem {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索说过的话", text: $model.search)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .onExitCommand { (model.search, searchFocused) = ("", false) }
                        .frame(width: 140)
                    if !model.search.isEmpty {
                        Button("清除", systemImage: "xmark.circle.fill") { model.search = "" }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
            }
        }
        .navigationTitle("Dou")
        .navigationSubtitle(state)
        .overlay {
            if let photo = model.viewing {
                ImageViewer(photo: photo) { model.viewing = nil }.transition(.opacity)
            }
        }
        .motion(.presence, value: model.viewing?.name)
        .environment(model.conversation)
        .environment(\.conversationActions, actions)
        .environment(\.textScale, model.textScale)
        .onChange(of: model.conversation.connection) { model.connectionChanged() }
        .onChange(of: model.searching) { _, asked in
            if asked { (searchFocused, model.searching) = (true, false) }
        }
    }

    /// Under Dou's name only when there is something to say: he cannot be reached, or he is busy elsewhere.
    private var state: String {
        switch model.conversation.connection {
        case .connecting: return "正在连接…"
        case .offline(let reason): return "连不上：" + reason
        case .unpaired: return "配对失效了"
        case .online:
            let background = model.conversation.items.count { $0.background && $0.isActive }
            return background > 0 ? "后台在做 \(background) 件事" : ""
        }
    }

    private var actions: ConversationActions {
        var actions = ConversationActions()
        actions.open = { [model] in model.open($0) }
        actions.viewPhoto = { [model] in model.viewing = $0 }
        actions.retry = { [model] in await model.retry($0) }
        actions.undo = { [model] in await model.undo($0) }
        actions.act = { [model] in await model.act(on: $0, $1) }
        return actions
    }
}

/// What is open beside the conversation, under its name, with the way back to what was open before it.
private struct Inspector: View {
    @Environment(Model.self) private var model

    var body: some View {
        let current = model.opened.last
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if model.opened.count > 1 {
                    Button("返回", systemImage: "chevron.left", action: model.back).labelStyle(.iconOnly)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title(current)).text(.headline).lineLimit(1)
                    if case .note(let reference) = current, !reference.path.noteFolder.isEmpty {
                        Text(reference.path.noteFolder).text(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                }
                Spacer(minLength: 8)
                Button("关闭", systemImage: "xmark") { model.showsInspector = false }.labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16)
            .frame(height: 44)
            Divider()
            Group {
                switch current {
                case .schedule, nil: ScheduleList()
                case .job(let id): JobDetail(id)
                case .note(let reference): NoteView(reference).id(model.inspection)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .id(current)
        }
    }

    private func title(_ opened: Opened?) -> String {
        switch opened {
        case .schedule, nil: "定时任务"
        case .job(let id): model.conversation.schedule?.jobs.first { $0.id == id }?.title ?? "定时任务"
        case .note(let reference): reference.path.noteName
        }
    }
}

/// What was found in everything said, newest first under a line per day, standing in for the conversation while the
/// toolbar's field holds words.
private struct SearchResults: View {
    @Environment(Model.self) private var model
    let query: String
    @State private var items: [Item] = []
    @State private var hasMore = false
    @State private var loading = true
    @State private var error: String?

    private var days: [(day: String, items: [Item])] {
        Dictionary(grouping: items) { $0.at.beijingDay }
            .sorted { $0.key > $1.key }
            .map { (day: $0.key, items: $0.value.sorted { $0.at > $1.at }) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Tokens.exchangeGap) {
                ForEach(days, id: \.day) { day in
                    let heading = day.items[0].at.dayHeading
                    Text("\(heading.name) \(heading.detail)")
                        .text(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(day.items) { ItemView(item: $0) }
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
        .overlay {
            if let error {
                ContentUnavailableView("没能搜索", systemImage: "exclamationmark.magnifyingglass", description: Text(error))
            } else if items.isEmpty {
                if loading { ProgressView().controlSize(.small) } else { ContentUnavailableView.search(text: query) }
            }
        }
        // Typing waits a moment before asking, and each new query drops the one before.
        .task(id: query) {
            loading = true
            try? await Task.sleep(for: .milliseconds(220))
            if !Task.isCancelled { await load(more: false) }
        }
        // An undo can change an archived result, which only a new search brings back.
        .onChange(of: model.conversation.historyChanges) { Task { await load(more: false) } }
        .onChange(of: model.conversation.connection) { _, connection in
            if connection == .online { Task { await load(more: false) } }
        }
    }

    private func load(more: Bool) async {
        let asked = query
        do {
            let page = try await model.conversation.fetchHistory(before: more ? items.map(\.at).min() : nil, query: asked, limit: 30)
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

/// A picture from the conversation over the window: fitted, magnified to look at a detail, and closed back onto the same
/// place by Escape or a click beside it.
private struct ImageViewer: View {
    let photo: ConversationPhoto
    let close: () -> Void
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.88)).ignoresSafeArea().onTapGesture(perform: close)
            ScrollView([.horizontal, .vertical]) {
                Image(platformImage: photo.image)
                    .resizable()
                    .scaledToFit()
                    .containerRelativeFrame([.horizontal, .vertical]) { length, _ in length * zoom * pinch }
                    .onTapGesture(count: 2) { withMotion(.panel) { zoom = zoom > 1 ? 1 : 2 } }
                    .gesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { zoom = min(max(zoom * $0.magnification, 1), 6) })
                    .accessibilityLabel("图片")
            }
            .scrollBounceBehavior(.basedOnSize)
            .padding(24)
        }
        .overlay(alignment: .topTrailing) {
            Button("关闭", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .keyboardShortcut(.cancelAction)
                .padding(16)
        }
    }
}
