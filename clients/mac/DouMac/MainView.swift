import DouKit
import SwiftUI

/// The one window: a rail of where to go at the leading edge (the conversation, the timetable, search, settings), the
/// page chosen there, and beside it, when something is opened from a page, a job or a note.
struct MainView: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        shell {
            Group {
                switch model.page {
                case .talk:
                    ConversationList(lines: model.lines, dismiss: { line in withMotion(.presence) { model.dismiss(line) } }) {
                        Composer(draft: $model.draft, attachments: $model.attachments,
                                 send: { await model.send($0, attachments: $1) }, stop: { await model.stop($0) })
                    }
                case .schedule: Page("定时任务") { ScheduleList().padding(.horizontal, -20) }
                case .search: SearchPage()
                case .settings: Page("设置") { SettingsPage() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Said over whatever page is open, and only when there is something to say: Dou cannot be reached, or he is
            // busy elsewhere.
            .overlay(alignment: .top) {
                if !state.isEmpty {
                    Text(state).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(Tokens.bubble, in: .capsule)
                        .padding(.top, 6)
                        .transition(.opacity)
                }
            }
            .motion(.presence, value: state)
        }
        .frame(minWidth: 520, minHeight: 420)
        .toolbar(removing: .title)
        .toolbar {
            // What is open beside the page closes from the trailing edge of the toolbar, where a Mac keeps the button for
            // its inspector.
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) {
                if model.showsInspector {
                    Button("收起", systemImage: "sidebar.trailing") { model.showsInspector = false }.help("收起")
                } else {
                    Color.clear.frame(width: 1, height: 1)
                }
            }
            .sharedBackgroundVisibility(model.showsInspector ? .automatic : .hidden)
        }
        .inspector(isPresented: $model.showsInspector) {
            Inspector().inspectorColumnWidth(min: 300, ideal: 360, max: 520)
        }
        .navigationTitle("Dou")
        .overlay {
            if let photo = model.viewing {
                ImageViewer(photo: photo) { model.viewing = nil }.transition(.opacity)
            }
        }
        .motion(.presence, value: model.viewing?.name)
        .toolbar(model.viewing == nil ? .automatic : .hidden, for: .windowToolbar)
        .environment(model.conversation)
        .environment(\.conversationActions, actions)
        .environment(\.textScale, model.textScale)
        .onChange(of: model.conversation.connection) { model.connectionChanged() }
        .onChange(of: model.searching) { _, asked in
            if asked { (model.page, model.searching) = (.search, false) }
        }
    }

    private static let variant = ProcessInfo.processInfo.environment["DOU_CAPTURE_RAIL"] ?? "labels"

    /// Prototype: three ways to hold the pages. "labels" and "icons" are the system's sidebar; "bare" is icons on the
    /// window with no panel behind them.
    @ViewBuilder private func shell(@ViewBuilder page: () -> some View) -> some View {
        @Bindable var model = model
        switch Self.variant {
        case "bare":
            HStack(spacing: 0) { Rail(); page() }
        case "icons":
            NavigationSplitView {
                Sidebar(labels: false).navigationSplitViewColumnWidth(76).toolbar(removing: .sidebarToggle)
            } detail: { page() }
        default:
            NavigationSplitView {
                Sidebar(labels: true).navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
            } detail: { page() }
        }
    }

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

/// Where to go: a narrow panel floating at the window's leading edge under its three buttons, as a Mac's sidebar floats.
/// Dou, then his pages, settings at the foot. It starts below the buttons because they are wider than it: on 2026-12-02 a
/// rail wide enough to hold them was 84 points, and Max's word for it was "太宽了".
/// The system's sidebar: Dou at its head, his pages as its rows, settings at its foot.
private struct Sidebar: View {
    let labels: Bool
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: Binding(get: { model.page }, set: { model.page = $0 ?? model.page })) {
            row("对话", "bubble.left").tag(Model.Page.talk)
            row("定时任务", "clock").tag(Model.Page.schedule)
            row("搜索", "magnifyingglass").tag(Model.Page.search)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 8) {
                Face(size: labels ? 28 : 32, online: model.conversation.connection == .online)
                if labels { Text("Dou").font(.headline); Spacer(minLength: 0) }
            }
            .padding(.horizontal, labels ? 16 : 0).padding(.vertical, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            List(selection: Binding(get: { model.page == .settings ? model.page : nil }, set: { model.page = $0 ?? model.page })) {
                row("设置", "gearshape").tag(Model.Page.settings)
            }
            .scrollDisabled(true)
            .frame(height: 44)
        }
    }

    @ViewBuilder private func row(_ name: String, _ symbol: String) -> some View {
        if labels { Label(name, systemImage: symbol) }
        else { Image(systemName: symbol).frame(maxWidth: .infinity).help(name).accessibilityLabel(name) }
    }
}

private struct Rail: View {
    @Environment(Model.self) private var model

    var body: some View {
        VStack(spacing: 6) {
            Face(size: 30, online: model.conversation.connection == .online).padding(.bottom, 10)
            item(.talk, "对话", "bubble.left")
            item(.schedule, "定时任务", "clock")
            item(.search, "搜索", "magnifyingglass")
            Spacer(minLength: 0)
            item(.settings, "设置", "gearshape")
        }
        .padding(.top, 4)
        .padding(.bottom, 14)
        .frame(width: 64)
        .frame(maxHeight: .infinity)
    }

    private func item(_ page: Model.Page, _ name: String, _ symbol: String) -> some View {
        let chosen = model.page == page
        return Button { model.page = page } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: chosen ? .semibold : .regular))
                .foregroundStyle(chosen ? .primary : .secondary)
                .frame(width: 36, height: 34)
                .background(.primary.opacity(chosen ? 0.09 : 0), in: .rect(cornerRadius: 10))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A page beside the rail: its name large at the head of one reading column.
private struct Page<Content: View>: View {
    private let title: String
    private let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(title).font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                content
            }
            .frame(maxWidth: Tokens.column, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Everything said, searched: the field at the head of the page, what it finds under it.
private struct SearchPage: View {
    @Environment(Model.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        let query = model.search.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                Text("搜索").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索说过的话", text: $model.search).textFieldStyle(.plain).font(.title3).focused($focused)
                        .onExitCommand { (model.search, model.page) = ("", .talk) }
                    if !model.search.isEmpty {
                        Button("清除", systemImage: "xmark.circle.fill") { model.search = "" }
                            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Tokens.bubble, in: .capsule)
            }
            .frame(maxWidth: Tokens.column, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            if query.isEmpty {
                Text("搜你和 Dou 说过的每一句话。").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: Tokens.column, alignment: .leading).padding(.horizontal, 20).padding(.top, 18)
                Spacer(minLength: 0)
            } else {
                SearchResults(query: query)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { focused = true }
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
                Spacer(minLength: 0)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 20)
            .frame(height: 44)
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
