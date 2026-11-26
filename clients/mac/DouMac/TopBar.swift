import AppKit
import DouKit
import SwiftUI

/// The window's one bar, in words (`DESIGN.md`, "划线"): Dou and each 频道 on the left, then + for a new one; 定时任务,
/// 聊天记录 and 插件 on the right. The traffic lights sit in the same row, and the bar drags the window.
struct TopBar: View {
    static let height: CGFloat = 52

    @Environment(Model.self) private var model
    /// The selected tab's tile is one shape that slides to whatever is selected.
    @Namespace private var selection

    var body: some View {
        let conversation = model.conversation
        let jobCount = conversation.schedule?.jobs.count ?? 0
        let scheduleErrors = conversation.schedule?.errors.count ?? 0

        HStack(spacing: 2) {
            Tab(isSelected: model.section == .dou, help: connectionHelp, leading: 4, selection: selection) {
                model.select(.dou)
            } label: {
                Logo(size: 22, online: conversation.connection == .online)
                Text("Dou")
            }

            ForEach(conversation.topics) { topic in
                Tab(isSelected: model.section == .topic(topic.id), help: topic.name, selection: selection) {
                    model.select(.topic(topic.id))
                } label: {
                    Text(topic.name)
                }
                .contextMenu {
                    Button("频道设置…") {
                        model.select(.topic(topic.id))
                        model.inspect(.topic(topic.id))
                    }
                }
                .transition(.opacity)
            }

            Button { model.showingNewTopic = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.faint)
                    .frame(width: 30, height: 30)
                    .contentShape(.rect)
            }
            .buttonStyle(TabHover())
            .help("新建频道")
            .accessibilityLabel("新建频道")

            Spacer(minLength: 12)

            // The pane narrows at once when the inspector opens; these travel there beside it.
            HStack(spacing: 2) {
                Tab(
                    isSelected: model.section == .schedule,
                    help: jobCount > 0 ? "定时任务 · \(jobCount) 件" : "定时任务",
                    selection: selection
                ) {
                    model.select(.schedule)
                } label: {
                    Text("定时任务")
                    if scheduleErrors > 0 {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.warning)
                            .transition(.opacity)
                    }
                }
                .motion(.swap, value: scheduleErrors > 0)
                Tab(isSelected: model.section == .history, help: "聊天记录（⌘K）", selection: selection) {
                    model.select(.history)
                } label: {
                    Text("聊天记录")
                }
                Tab(isSelected: model.section == .plugins, help: "插件", selection: selection) {
                    model.select(.plugins)
                } label: {
                    Text("插件")
                }
            }
            .glide(open: model.showsInspector, distance: MainView.inspectorWidth + 1)
        }
        .padding(.leading, TrafficLights.width)
        .padding(.trailing, 14)
        .frame(height: Self.height)
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
        .background(TrafficLights())
        .motion(.slide, value: model.section)
        .motion(.presence, value: conversation.topics.map(\.id))
    }

    private var connectionHelp: String {
        let conversation = model.conversation
        return switch conversation.connection {
        case .connecting: "Dou · 正在连接…"
        case .online: "Dou · 在线 · " + (conversation.feishu ? "飞书已开" : "飞书没开")
        case .offline(let reason): "Dou · 连不上：\(reason)"
        case .unpaired: "Dou · 这台 Mac 的配对失效了"
        }
    }
}

/// A place in the bar, named in words. The selected one is ink on a soft tile.
private struct Tab<Label: View>: View {
    let isSelected: Bool
    let help: String
    /// Less beside Dou's face, which is round and carries its own margin.
    var leading: CGFloat = 11
    let selection: Namespace.ID
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) { label }
                .douFont(13.5, weight: isSelected ? .semibold : .regular)
                .foregroundStyle(isSelected ? .ink : .sub)
                .lineLimit(1)
                .padding(.leading, leading)
                .padding(.trailing, 11)
                .frame(height: 30)
                .background { SelectionTile(isSelected: isSelected, in: selection) }
                .contentShape(.rect)
        }
        .buttonStyle(TabHover())
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The one tile under whatever is selected in the bar, so a new selection slides it there.
private struct SelectionTile: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    let isSelected: Bool
    let namespace: Namespace.ID

    init(isSelected: Bool, in namespace: Namespace.ID) {
        self.isSelected = isSelected
        self.namespace = namespace
    }

    var body: some View {
        if isSelected {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.frameBg)
                // With motion reduced the tile does not travel; it fades where it stands.
                .matchedGeometryEffect(id: "selection", in: namespace, properties: reduced ? [] : .frame)
        }
    }
}

/// A bar item's hover: a faint tile that fades in under the pointer.
private struct TabHover: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hoverable(configuration: configuration)
    }

    private struct Hoverable: View {
        @State private var hovered = false
        let configuration: Configuration

        var body: some View {
            configuration.label
                .background(hovered || configuration.isPressed ? .frameBg : .clear, in: .rect(cornerRadius: 9, style: .continuous))
                .onHover { hovered = $0 }
                .motion(.press, value: hovered)
                .motion(.press, value: configuration.isPressed)
        }
    }
}

/// Puts the window's close, minimise and zoom buttons on the bar's centre line. macOS lays them out for a 28-point title
/// bar and does so again after a resize, a full-screen exit or a change of key window, so they are placed again each time.
private struct TrafficLights: NSViewRepresentable {
    /// The bar's leading space the buttons take, up to where the first tab starts.
    static let width: CGFloat = 92

    func makeNSView(context: Context) -> NSView { Hook() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Hook: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            observers.forEach(NotificationCenter.default.removeObserver)
            guard let window else { return }
            observers = [
                NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification,
                NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
            ].map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.place() }
                }
            }
            DispatchQueue.main.async { self.place() }
        }

        private func place() {
            guard let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let titleBar = close.superview, let container = titleBar.superview else { return }
            var frame = container.frame
            frame.size.height = TopBar.height
            frame.origin.y = window.frame.height - TopBar.height
            container.frame = frame
            titleBar.frame = container.bounds
            let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap(window.standardWindowButton)
            for (index, button) in buttons.enumerated() {
                button.setFrameOrigin(NSPoint(x: 20 + CGFloat(index) * 20, y: (TopBar.height - button.frame.height) / 2))
            }
        }
    }
}
