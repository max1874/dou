import DouKit
import SwiftUI

/// The one window: a native collapsible sidebar (Muse-style: Dou identity, pages, upcoming reminders, settings & search
/// footer), the chosen page filling the detail pane cleanly without dead margins, and an optional trailing inspector.
struct MainView: View {
    @Environment(Model.self) private var model
    @State private var visibility = NavigationSplitViewVisibility.all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $visibility) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 236, max: 280)
        } detail: {
            Group {
                switch model.page {
                case .talk:
                    ConversationList(lines: model.lines, dismiss: { line in withMotion(.presence) { model.dismiss(line) } }) {
                        Composer(draft: $model.draft, attachments: $model.attachments,
                                 send: { await model.send($0, attachments: $1) }, stop: { await model.stop($0) })
                    }
                case .schedule: SchedulePage()
                case .search: SearchPage()
                case .settings: SettingsPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(model.page == .settings ? AnyShapeStyle(settingsGround) : AnyShapeStyle(.windowBackground))
            // Said over whatever page is open, and only when there is something to say: Dou cannot be reached.
            .overlay(alignment: .top) {
                if !state.isEmpty {
                    Text(state).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        .help(offline)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(Tokens.bubble, in: .capsule)
                        .padding(.top, 6)
                        .transition(.opacity)
                }
            }
            .motion(.presence, value: state)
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

/// Native macOS sidebar (after Meta Muse's large-screen layout): Dou identity at top, primary pages, upcoming scheduled
/// reminders when present, and a quiet settings + search footer.
private struct Sidebar: View {
    @Environment(Model.self) private var model

    private var upcomingJobs: [Schedule.Job] {
        (model.conversation.schedule?.jobs ?? [])
            .filter { !$0.paused }
            .sorted { ($0.next ?? .distantFuture) < ($1.next ?? .distantFuture) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Face(size: 28, online: model.conversation.connection == .online)
                Text("Dou")
                    .font(.title3.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 14)

            VStack(spacing: 2) {
                SidebarRow(name: "对话", icon: .talk, chosen: model.page == .talk) {
                    model.page = .talk
                }
                SidebarRow(
                    name: "定时任务",
                    icon: .clock,
                    badge: upcomingJobs.isEmpty ? nil : "\(upcomingJobs.count)",
                    chosen: model.page == .schedule
                ) {
                    model.page = .schedule
                }
            }
            .padding(.horizontal, 10)

            if !upcomingJobs.isEmpty {
                Divider()
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                Text("即将提醒")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)

                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(upcomingJobs.prefix(6)) { job in
                            SidebarJobRow(
                                job: job,
                                selected: model.showsInspector && model.opened.last == .job(job.id)
                            ) {
                                model.open(.job(job.id))
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .scrollIndicators(.never)
            } else {
                Spacer(minLength: 0)
            }

            Spacer(minLength: 8)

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

private struct SidebarRow: View {
    let name: String
    let icon: Icon.Kind
    var badge: String? = nil
    let chosen: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Icon(icon, size: 15, filled: chosen)
                    .foregroundStyle(chosen ? .primary : .secondary)
                    .frame(width: 18)
                Text(name)
                    .font(.body.weight(chosen ? .medium : .regular))
                    .foregroundStyle(chosen ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(.primary.opacity(chosen ? 0.08 : hovered ? 0.04 : 0), in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .motion(.press, value: chosen)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private struct SidebarJobRow: View {
    let job: Schedule.Job
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title)
                    .font(.subheadline)
                    .foregroundStyle(.primary.opacity(selected ? 1 : 0.88))
                    .lineLimit(1)
                if let next = job.next {
                    Text(Self.coming(next))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.primary.opacity(selected ? 0.08 : hovered ? 0.04 : 0), in: .rect(cornerRadius: 8, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .motion(.press, value: hovered)
    }

    private static func coming(_ next: Date) -> String {
        let day = next.beijingDay
        if day == Date.now.beijingDay { return "今天 " + next.clock }
        if day == Date.now.addingTimeInterval(86_400).beijingDay { return "明天 " + next.clock }
        let date = Calendar.current.dateComponents([.month, .day], from: next)
        return "\(date.month!) 月 \(date.day!) 日 \(next.clock)"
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
            Icon(icon, size: 15, filled: chosen)
                .foregroundStyle(chosen ? .primary : .secondary)
                .frame(width: 32, height: 32)
                .background(.primary.opacity(chosen ? 0.10 : hovered ? 0.06 : 0.03), in: .circle)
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
            HStack(spacing: 6) {
                Icon(.search, size: 13)
                    .foregroundStyle(.secondary)
                Text("搜索")
                    .font(.subheadline)
                    .foregroundStyle(chosen ? .primary : .secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(.primary.opacity(chosen ? 0.10 : hovered ? 0.06 : 0.04), in: .capsule)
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
                .background(Tokens.bubble, in: .capsule)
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
