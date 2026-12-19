import DouKit
import SwiftUI

/// The one window: a slim 56pt floating icon rail (after ChatGPT dot), the active page on a silk-white (or deep
/// charcoal) canvas, Dou's clickable floating avatar anchoring the conversation, and centered 480pt modals for
/// Connections and Settings so nothing ever blanks the conversation.
struct MainView: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            IconRail()
                .padding(.leading, 10)
                .padding(.top, 4)
                .padding(.bottom, 10)

            Group {
                switch model.page {
                case .talk:
                    ConversationList(lines: model.lines, dismiss: { line in withMotion(.presence) { model.dismiss(line) } }) {
                        ChatHeader(state: state, offline: offline) {
                            withMotion(.presence) { model.modal = .profile }
                        }
                    } composer: {
                        Composer(draft: $model.draft, attachments: $model.attachments,
                                 send: { await model.send($0, attachments: $1) }, stop: { await model.stop($0) })
                    }
                case .schedule: SchedulePage()
                case .search: SearchPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.canvas, ignoresSafeAreaEdges: .all)
        .blur(radius: model.modal == nil ? 0 : 4)
        .allowsHitTesting(model.modal == nil)
        .motion(.presence, value: model.modal != nil)
        .frame(minWidth: 680, minHeight: 460)
        .toolbar(removing: .title)
        .toolbar {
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
            if model.modal != nil {
                DouModalOverlay()
                    .transition(.opacity)
            }
        }
        .motion(.presence, value: model.modal)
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
            if asked {
                model.modal = nil
                (model.page, model.searching) = (.search, false)
            }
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

/// 56pt floating icon rail below the window traffic lights (after ChatGPT dot): zero empty 240pt sidebar void for a
/// single-conversation personal agent.
private struct IconRail: View {
    @Environment(Model.self) private var model
    @Environment(\.colorScheme) private var scheme

    private var connectorsOpen: Bool {
        switch model.modal {
        case .connectors, .gmail: true
        case .profile, nil: false
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            RailButton(name: "对话", icon: .talk, size: 16, chosen: !connectorsOpen && model.page == .talk) {
                model.modal = nil
                model.page = .talk
            }
            RailButton(name: "定时任务（⇧⌘T）", icon: .clock, size: 16, chosen: !connectorsOpen && model.page == .schedule) {
                model.modal = nil
                model.page = .schedule
            }
            RailButton(name: "连接", icon: .connectors, size: 16, chosen: connectorsOpen) {
                withMotion(.presence) { model.modal = .connectors(fromProfile: false) }
            }
            RailButton(name: "搜索（⌘F）", icon: .search, size: 15, chosen: !connectorsOpen && model.page == .search) {
                model.modal = nil
                model.page = .search
            }

            Spacer(minLength: 0)

            RailAvatarButton(online: model.conversation.connection == .online, chosen: model.modal == .profile) {
                withMotion(.presence) { model.modal = .profile }
            }
        }
        .padding(.vertical, 10)
        .frame(width: 56)
        .frame(maxHeight: .infinity)
        .background(Color(light: 0xF4F4F6, dark: 0x1D1D20).opacity(0.92), in: .rect(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(.primary.opacity(scheme == .dark ? 0.085 : 0.07), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0.22 : 0.05), radius: scheme == .dark ? 12 : 8, y: 3)
    }
}

private struct RailButton: View {
    let name: String
    let icon: Icon.Kind
    let size: CGFloat
    let chosen: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Icon(icon, size: size, filled: false)
                .foregroundStyle(.primary.opacity(chosen ? 1 : hovered ? 0.9 : 0.64))
                .frame(width: 36, height: 36)
                .background(pillBackground, in: .rect(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(pillBorder, lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(chosen ? (scheme == .dark ? 0.22 : 0.07) : 0), radius: 2, y: 1)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .motion(.press, value: chosen)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var pillBackground: Color {
        if chosen {
            return scheme == .dark ? .white.opacity(0.12) : .white
        }
        if hovered {
            return .primary.opacity(scheme == .dark ? 0.065 : 0.05)
        }
        return .clear
    }

    private var pillBorder: Color {
        guard chosen else { return .clear }
        return scheme == .dark ? .white.opacity(0.14) : .black.opacity(0.06)
    }
}

private struct RailAvatarButton: View {
    let online: Bool
    let chosen: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Face(size: 28, online: online)
                .frame(width: 38, height: 38)
                .background(
                    .primary.opacity(chosen ? 0.11 : hovered ? 0.065 : 0),
                    in: .rect(cornerRadius: 11, style: .continuous)
                )
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Dou · 设置（⌘,）")
        .accessibilityLabel("设置")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Floating conversation header anchored at top-center (after Meta Muse): Dou's clickable face and Liquid Glass name
/// pill sitting in the top safeAreaBar so messages scroll and refract smoothly beneath it.
private struct ChatHeader: View {
    let state: String
    let offline: String
    let openProfile: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: openProfile) {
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
            }
            .scaleEffect(hovered ? 1.02 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .motion(.press, value: hovered)
        .help(offline.isEmpty ? "Dou · 设置（⌘,）" : offline)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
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
