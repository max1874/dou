import DouKit
import SwiftUI

/// Grok Bot's window (`DESIGN.md`, 2026-11-30) behind Codex's rail: the sidebar, the conversation (or a page in its place),
/// and on the right Dou himself, or whatever Max opened from either, a note or a job, until it is closed.
struct MainView: View {
    @Environment(Model.self) private var model
    static let sidebarWidth: CGFloat = 280
    static let sideWidth: CGFloat = 320

    var body: some View {
        HStack(spacing: 0) {
            Rail()
            Rectangle().fill(.line).frame(width: 1)
            if model.showsSidebar {
                Sidebar()
                    .frame(width: Self.sidebarWidth)
                    .background(.sidebar)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Rectangle().fill(.line).frame(width: 1)
            }
            VStack(spacing: 0) {
                Head()
                Group {
                    switch model.section {
                    case .dou: ConversationView()
                    case .schedule: ScheduleView()
                    case .plugins: PluginsView()
                    case .search: SearchView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if model.showsPanel {
                Rectangle().fill(.inputLine).frame(width: 1)
                ZStack {
                    if model.showsInspector {
                        Inspector().transition(.opacity)
                    } else {
                        DouPanel().transition(.opacity)
                    }
                }
                .frame(width: Self.sideWidth)
                .background(.sidePanel)
                .motion(.swap, value: model.showsInspector)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .motion(.panel, value: [model.showsSidebar, model.showsPanel])
        .background(TrafficLights())
        .ignoresSafeArea()
        .onChange(of: model.conversation.connection) { model.connectionChanged() }
        .environment(\.douScale, model.textScale)
        .foregroundStyle(.ink)
        .douFont(14)
        .background(.surface)
        .frame(minWidth: 860, minHeight: 560)
    }
}

/// Grok Bot's head over the middle column: 44 high, with Dou's face at 20 points and his name over the conversation, and at
/// either end the button that brings back a column once it has been put away. The traffic lights stand over the rail and
/// end before it does.
private struct Head: View {
    @Environment(Model.self) private var model

    var body: some View {
        Bar {
            if !model.showsSidebar {
                SidebarButton().padding(.leading, 6).transition(.opacity)
            }
            if model.section == .dou {
                Logo(size: 20)
                Text("Dou").douFont(13, weight: .medium)
                // With both columns away, the head is the one place left to say Dou cannot be reached.
                if let trouble {
                    Button(trouble) { if model.conversation.connection == .unpaired { model.disconnectRemote() } else { model.showsPanel = true } }
                        .buttonStyle(.plain)
                        .douFont(13)
                        .foregroundStyle(.dangerFg)
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            Spacer()
            if !model.showsPanel {
                Button { model.showsPanel = true } label: { Image(systemName: "display").douFont(14) }
                    .buttonStyle(.coss(.ghost, size: .icon))
                    .help("看 Dou 在做什么")
                    .padding(.trailing, -8)
                    .transition(.opacity)
            }
        }
    }
}

extension Head {
    private var trouble: String? {
        switch model.conversation.connection {
        case .online, .connecting: nil
        case .offline: "连不上"
        case .unpaired: "配对失效了，点这里重新配对"
        }
    }
}

/// Sets the traffic lights on the 44-point line every head's icons sit on, centred over the rail, as Grok draws them; macOS
/// puts them higher and further left, and lays them out again on every resize, so this follows each layout.
private struct TrafficLights: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Placer() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Placer: NSView {
        override func viewDidMoveToWindow() { place() }
        override func layout() {
            super.layout()
            place()
        }

        private func place() {
            guard let window, let container = window.standardWindowButton(.closeButton)?.superview?.superview else { return }
            container.frame = NSRect(x: 0, y: window.frame.height - 44, width: window.frame.width, height: 44)
            let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            for (index, type) in types.enumerated() {
                guard let button = window.standardWindowButton(type), let bar = button.superview else { continue }
                let size = button.frame.size
                button.setFrameOrigin(NSPoint(x: (Rail.width - 54) / 2 + CGFloat(index) * 20, y: (bar.bounds.height - size.height) / 2))
            }
        }
    }
}

/// Puts the sidebar away, or brings it back (⌃⌘S).
struct SidebarButton: View {
    @Environment(Model.self) private var model

    var body: some View {
        Button { model.showsSidebar.toggle() } label: { Image(systemName: "sidebar.left").douFont(14) }
            .buttonStyle(.coss(.ghost, size: .icon))
            .help(model.showsSidebar ? "隐藏边栏（⌃⌘S）" : "显示边栏（⌃⌘S）")
    }
}
