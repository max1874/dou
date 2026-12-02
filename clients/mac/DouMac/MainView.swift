import DouKit
import SwiftUI

/// The one window: the conversation, and beside it, when asked for, the timetable, a job or a note. Everything around it
/// is the system's: its toolbar, its search field, its inspector.
struct MainView: View {
    @Environment(Model.self) private var model

    @FocusState private var searchFocused: Bool
    /// Whether the search field is out: searching is rare, so at rest it is a magnifier beside the clock.
    @State private var searchOpen = false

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
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Face(size: 24, online: model.conversation.connection == .online).padding(.horizontal, 4)
            }
            .sharedBackgroundVisibility(.hidden)
            if model.conversation.connection == .unpaired {
                ToolbarItem { Button("重新配对…", action: model.disconnectRemote) }
            }
            // Search and the timetable sit together at the trailing edge, where a Mac toolbar keeps search (HIG, Search
            // fields). The field comes out of its magnifier when asked for, and goes back when left empty. Both icons are
            // gone while the panel is open: the panel's own head takes this row, and closes it.
            if searchOpen {
                ToolbarItem {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索说过的话", text: $model.search)
                            .textFieldStyle(.plain)
                            .focused($searchFocused)
                            .onExitCommand { (model.search, searchOpen) = ("", false) }
                            .frame(width: 200)
                        if !model.search.isEmpty {
                            Button("清除", systemImage: "xmark.circle.fill") { model.search = "" }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                }
            } else if !model.showsInspector {
                ToolbarItem {
                    Button("搜索说过的话", systemImage: "magnifyingglass") { model.searching = true }.help("搜索说过的话")
                }
            }
            if !model.showsInspector {
                ToolbarItem {
                    Button("定时任务", systemImage: "clock", action: model.toggleSchedule).help("定时任务")
                }
            }
        }
        .inspector(isPresented: $model.showsInspector) {
            Inspector().inspectorColumnWidth(min: 300, ideal: 360, max: 520)
        }
        .navigationTitle("Dou")
        .navigationSubtitle(state)
        .overlay {
            if let photo = model.viewing {
                ImageViewer(photo: photo) { model.viewing = nil }.transition(.opacity)
            }
        }
        .motion(.presence, value: model.viewing?.name)
        // The picture has the window to itself: a search field left lit above it outshines it.
        .toolbar(model.viewing == nil ? .automatic : .hidden, for: .windowToolbar)
        .environment(model.conversation)
        .environment(\.conversationActions, actions)
        .environment(\.textScale, model.textScale)
        .onChange(of: model.conversation.connection) { model.connectionChanged() }
        .onChange(of: model.searching) { _, asked in
            guard asked else { return }
            (searchOpen, model.searching) = (true, false)
            Task { searchFocused = true }
        }
        .onChange(of: searchFocused) { _, focused in
            if !focused, model.search.isEmpty { searchOpen = false }
        }
        .onChange(of: model.search) { _, text in
            if !text.isEmpty { searchOpen = true }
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
                    Text(title(current)).font(.title3.weight(.semibold)).lineLimit(1)
                    if case .note(let reference) = current, !reference.path.noteFolder.isEmpty {
                        Text(reference.path.noteFolder).text(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                }
                Spacer(minLength: 8)
                Button("关闭", systemImage: "xmark") { model.showsInspector = false }.labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 20)
            .frame(height: 52)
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
        .ignoresSafeArea(.container, edges: .top)
    }

    private func title(_ opened: Opened?) -> String {
        switch opened {
        case .schedule, nil: "定时任务"
        case .job(let id): model.conversation.schedule?.jobs.first { $0.id == id }?.title ?? "定时任务"
        case .note(let reference): reference.path.noteName
        }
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
            Rectangle().fill(.black.opacity(0.92)).ignoresSafeArea().onTapGesture(perform: close)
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
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30).background(.white.opacity(0.16), in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("关闭")
            .accessibilityLabel("关闭")
            .padding(14)
            .ignoresSafeArea()
        }
    }
}
