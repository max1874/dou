import DouKit
import SwiftUI

/// The one window: a native macOS Liquid Glass floating sidebar (quiet Muse-style: Dou title, primary pages, calm
/// whitespace, settings & search footer), the active page on a silk-white (or deep charcoal) canvas, and Dou's floating
/// avatar anchoring the top of the conversation.
struct MainView: View {
    @Environment(Model.self) private var model
    @State private var visibility = NavigationSplitViewVisibility.all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $visibility) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 244, max: 280)
        } detail: {
            Group {
                switch model.page {
                case .talk:
                    ConversationList(lines: model.lines, dismiss: { line in withMotion(.presence) { model.dismiss(line) } }) {
                        ChatHeader(state: state, offline: offline)
                    } composer: {
                        Composer(draft: $model.draft, attachments: $model.attachments,
                                 send: { await model.send($0, attachments: $1) }, stop: { await model.stop($0) })
                    }
                case .schedule: SchedulePage()
                case .search: SearchPage()
                case .settings: SettingsPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(model.page == .settings ? AnyShapeStyle(settingsGround) : AnyShapeStyle(Tokens.canvas), ignoresSafeAreaEdges: .all)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 680, minHeight: 460)
        .toolbar(removing: .title)
        .toolbar {
            // What is open beside the page closes from the trailing edge of the toolbar, where a Mac keeps the button for
            // its inspector.
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) {
                if model.showsInspector {
                    Button { model.showsInspector = false } label: { Label("收起", icon: .sidebar, size: 16) }.help("收起")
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
        .onChange(of: model.page) { _, next in
            if next == .schedule, case .job = model.opened.last { model.showsInspector = false }
        }
    }

    /// Why Dou cannot be reached, kept off the page and given to the pointer.
    private var offline: String {
        if case .offline(let reason) = model.conversation.connection { return reason }
        return ""
    }

    private var state: String {
        switch model.conversation.connection {
        case .connecting: return "正在连接…"
        case .offline: return "连不上"
        case .unpaired: return "配对失效了"
        // Each task in the background says how it stands under its own message.
        case .online: return ""
        }
    }

    private var actions: ConversationActions {
        var actions = ConversationActions()
        actions.open = { [model] in model.open($0) }
        actions.viewPhoto = { [model] in model.viewing = $0 }
        actions.retry = { [model] in await model.retry($0) }
        actions.stop = { [model] in await model.stop($0) }
        actions.answer = { [model] in await model.answer($0, $1) }
        actions.undo = { [model] in await model.undo($0) }
        actions.act = { [model] in await model.act(on: $0, $1) }
        return actions
    }
}

/// Quiet Muse-style sidebar inside macOS's floating Liquid Glass sidebar container: title, thin-line primary navigation,
/// calm whitespace, and settings + search footer. Zero side-panel clutter and no nested glass-on-glass.
private struct Sidebar: View {
    @Environment(Model.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Dou")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 14)

            VStack(spacing: 4) {
                SidebarRow(name: "对话", icon: .talk, chosen: model.page == .talk) {
                    model.page = .talk
                }
                SidebarRow(name: "定时任务", icon: .clock, chosen: model.page == .schedule) {
                    model.page = .schedule
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                SidebarFooterIcon(name: "设置", icon: .settings, chosen: model.page == .settings) {
                    model.page = .settings
                }
                SidebarSearchPill(chosen: model.page == .search) {
                    model.page = .search
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Floating conversation header anchored at top-center (after Meta Muse): Dou's face and Liquid Glass name pill
/// sitting in the top safeAreaBar so messages scroll and refract smoothly beneath it.
private struct ChatHeader: View {
    let state: String
    let offline: String

    var body: some View {
        VStack(spacing: -7) {
            Face(size: 42)
            Text(state.isEmpty ? "Dou" : state)
                .font(.caption.weight(.semibold))
                .foregroundStyle(state.isEmpty ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .padding(.horizontal, 11)
                .padding(.vertical, 3)
                .glassEffect(.regular, in: .capsule)
                .overlay(Capsule().strokeBorder(.primary.opacity(0.075), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
                .help(offline)
        }
        .padding(.top, 6)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
    }
}

private struct SidebarRow: View {
    let name: String
    let icon: Icon.Kind
    let chosen: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                // Keep every sidebar icon in the same crisp outline weight (after Meta Muse).
                Icon(icon, size: 16, filled: false)
                    .foregroundStyle(.primary.opacity(chosen ? 1 : 0.75))
                    .frame(width: 18)
                Text(name)
                    .font(.body.weight(chosen ? .medium : .regular))
                    .foregroundStyle(.primary.opacity(chosen ? 1 : 0.85))
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(.primary.opacity(chosen ? 0.055 : hovered ? 0.03 : 0), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .motion(.press, value: chosen)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private struct SidebarFooterIcon: View {
    let name: String
    let icon: Icon.Kind
    let chosen: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Icon(icon, size: 15, filled: false)
                .foregroundStyle(.primary.opacity(chosen ? 1 : 0.78))
                .frame(width: 38, height: 38)
                .background(.primary.opacity(chosen ? 0.1 : hovered ? 0.065 : 0.045), in: .circle)
                .overlay(Circle().strokeBorder(.primary.opacity(0.07), lineWidth: 0.5))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private struct SidebarSearchPill: View {
    let chosen: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Icon(.search, size: 13)
                    .foregroundStyle(.secondary)
                Text("搜索")
                    .font(.subheadline)
                    .foregroundStyle(chosen ? .primary : .secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(.primary.opacity(chosen ? 0.1 : hovered ? 0.065 : 0.045), in: .capsule)
            .overlay(Capsule().strokeBorder(.primary.opacity(0.07), lineWidth: 0.5))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("搜索说过的话（⌘F）")
        .accessibilityLabel("搜索")
        .accessibilityAddTraits(chosen ? .isSelected : [])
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
                    Icon(.search, size: 17).foregroundStyle(.secondary)
                    TextField("搜索说过的话", text: $model.search).textFieldStyle(.plain).font(.title3).focused($focused)
                        .onExitCommand { (model.search, model.page) = ("", .talk) }
                    if !model.search.isEmpty {
                        Button { model.search = "" } label: { Icon(.clear, size: 16, filled: true) }
                            .accessibilityLabel("清除").buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .glassEffect(.regular, in: .capsule)
            }
            .frame(maxWidth: Tokens.column, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            if query.isEmpty {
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
                    Button(action: model.back) { Label("返回", icon: .back, size: 16) }.labelStyle(.iconOnly)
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
            // A job's page names it itself; its head is there only to go back.
            .frame(height: title(current).isEmpty && model.opened.count <= 1 ? 8 : 44)
            Group {
                switch current {
                case .schedule, nil: ScheduleList()
                case .job(let id): JobDetail(id)
                case .note(let reference): NoteView(reference).id(model.inspection)
                case .thread(let id): ThreadView(id)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .id(current)
        }
    }

    private func title(_ opened: Opened?) -> String {
        switch opened {
        case .schedule, nil: "定时任务"
        case .job: ""
        case .thread: "话题"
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
                Icon(.close, size: 14, filled: true).foregroundStyle(.white)
                    .frame(width: 32, height: 32).glassEffect(.clear.interactive(), in: .circle).contentShape(.circle)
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
