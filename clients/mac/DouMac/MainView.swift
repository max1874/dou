import DouKit
import SwiftUI

/// The one window: Dou's mark and three icons down the side, the page they choose, and beside it whatever is opened, a job,
/// a note, a background task or Dou himself. Nothing ever covers the conversation but a picture, or that panel in a window
/// too narrow for both.
struct MainView: View {
    @Environment(Model.self) private var model
    @State private var width: CGFloat = 0
    private static let rail: CGFloat = 88
    private static let panel: CGFloat = 372

    private var wide: Bool { width >= Self.rail + Self.panel + 420 }

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            Rail().frame(width: Self.rail)
            Group {
                switch model.page {
                case .talk:
                    ConversationList(lines: model.lines, covered: model.viewing != nil || model.showsPanel && !wide,
                                     dismiss: { line in withMotion(.presence) { model.dismiss(line) } }, pairAgain: model.disconnectRemote) {
                        Composer(draft: $model.draft, attachments: $model.attachments,
                                 send: { await model.send($0, attachments: $1) }, stop: { await model.stop($0) })
                    }
                case .schedule: ScheduleList(selected: selectedJob).fadesUnderBar()
                case .search: SearchPage(text: $model.search, close: model.endSearch).fadesUnderBar().id(model.searches)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.trailing, model.showsPanel && wide ? Self.panel : 0)
            .overlay(alignment: .trailing) {
                if model.showsPanel {
                    Panel()
                        .fadesUnderBar()
                        .frame(maxWidth: wide ? Self.panel : .infinity, maxHeight: .infinity)
                        .background(Tokens.paper, ignoresSafeAreaEdges: .all)
                        .overlay(alignment: .leading) { if wide { Rectangle().fill(Tokens.line).frame(width: 1).ignoresSafeArea() } }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .background(Tokens.paper, ignoresSafeAreaEdges: .all)
        .frame(minWidth: 620, minHeight: 460)
        .motion(.panel, value: model.showsPanel)
        .toolbar(removing: .title)
        // In a wide window (1,626 pt, not 1,560) the system draws a blurred bar with a line under it.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar {
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 4) {
                    if model.showsPanel {
                        if model.opened.count > 1 { BarButton(icon: .back, name: "返回", action: model.back) }
                        BarButton(icon: .close, name: "关掉", action: model.closePanel)
                    } else {
                        // Keeps the bar, and with it the traffic lights, at one height.
                        Color.clear.frame(width: 1, height: 1)
                    }
                }
            }
            .sharedBackgroundVisibility(.hidden)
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
        .inked()
        .onChange(of: model.conversation.connection) { model.connectionChanged() }
    }

    private var selectedJob: Schedule.Job.ID? {
        if model.showsPanel, case .job(let id) = model.opened.last { id } else { nil }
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

/// Dou's mark, which opens him, and the three things the window can show.
private struct Rail: View {
    @Environment(Model.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Button(action: model.toggleDou) {
                VStack(spacing: 6) {
                    Face(size: 34)
                    if case .offline = model.conversation.connection {
                        Text("连不上").font(.system(size: 12)).foregroundStyle(Tokens.danger).fixedSize()
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .help(help)
            .accessibilityLabel("Dou")
            .padding(.top, 20)
            .padding(.bottom, 38)
            VStack(spacing: 14) {
                RailButton(name: "对话", icon: .talk, chosen: model.page == .talk) { model.show(.talk) }
                RailButton(name: "定时任务（⇧⌘T）", icon: .clock, chosen: model.page == .schedule) { model.show(.schedule) }
                RailButton(name: "搜索（⌘F）", icon: .search, chosen: model.page == .search) { model.show(.search) }
            }
            Spacer(minLength: 0)
        }
        .motion(.presence, value: model.conversation.connection)
    }

    /// Why Dou cannot be reached, given to the pointer.
    private var help: String {
        if case .offline(let reason) = model.conversation.connection { reason } else { "Dou（⌘,）" }
    }
}

private struct RailButton: View {
    let name: String
    let icon: Icon.Kind
    let chosen: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Icon(icon, size: 19)
                .foregroundStyle(chosen ? Tokens.ink : hovered ? Tokens.soft : Tokens.faint)
                .frame(width: 44, height: 35)
        }
        .buttonStyle(PressStyle())
        .onHover { hovered = $0 }
        .motion(.press, value: hovered)
        .motion(.press, value: chosen)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private struct BarButton: View {
    let icon: Icon.Kind
    let name: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Icon(icon, size: 15).foregroundStyle(hovered ? Tokens.ink : Tokens.soft).frame(width: 30, height: 30)
        }
        .buttonStyle(PressStyle())
        .onHover { hovered = $0 }
        .help(name)
        .accessibilityLabel(name)
    }
}

/// What is open beside the page.
private struct Panel: View {
    @Environment(Model.self) private var model

    var body: some View {
        let current = model.opened.last
        Group {
            switch current {
            case .job(let id): JobDetail(id)
            case .note(let reference): NoteView(reference).id(model.inspection)
            case .thread(let id): ThreadView(id)
            case .gmail: GmailPage()
            case .pairing: PairingPage()
            default: AboutPage()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .id(current)
    }
}

/// A picture from the conversation over the window: fitted, magnified to look at a detail, copied, and closed back onto the
/// same place by Escape or a click beside it.
private struct ImageViewer: View {
    let photo: ConversationPhoto
    let close: () -> Void
    @State private var zoom: CGFloat = 1
    @State private var copied = false
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        ZStack {
            Rectangle().fill(Color(light: 0x0A0B0E, dark: 0x0A0B0E)).ignoresSafeArea().onTapGesture(perform: close)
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
            .padding(.vertical, 28)
            .padding(.horizontal, 72)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 10) {
                control(copied ? .check : .copy, "拷贝图片", key: KeyboardShortcut("c")) {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.writeObjects([photo.image])
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                }
                control(.close, "关掉", key: .cancelAction, action: close)
            }
            .padding(18)
            .ignoresSafeArea()
        }
    }

    private func control(_ icon: Icon.Kind, _ name: String, key: KeyboardShortcut, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: 17).foregroundStyle(.white).frame(width: 40, height: 40)
                .background(.white.opacity(0.14), in: .circle).background(.black.opacity(0.35), in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key)
        .help(name)
        .accessibilityLabel(name)
    }
}
