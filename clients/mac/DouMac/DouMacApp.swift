import DouKit
import SwiftUI

@main
struct DouMacApp: App {
    @State private var model = Model()

    init() {
        // The window comes back where it was left through its saved frame alone. macOS's own restored window state is keyed
        // by the bundle identifier, so a development build that had moved its window off-screen left the installed app
        // opening off-screen too.
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])
        Capture.configure()
    }

    var body: some Scene {
        // One conversation window: there is one Dou and one conversation.
        Window("Dou", id: "main") {
            Group {
                if model.account == nil { NotRunningView() } else { MainView() }
            }
            .transition(.opacity)
            .motion(.presence, value: model.account == nil)
            .capture(.main)
            .environment(model)
        }
        // No title bar: as in Grok Bot, the traffic lights sit in the sidebar and each column draws its own 44-point head.
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1024, height: 768)
        .commands {
            CommandGroup(after: .appInfo) {
                PairButton()
                if !model.isLocalAccount && model.account != nil {
                    DisconnectButton(disconnect: model.disconnectRemote)
                }
            }
            CommandGroup(after: .sidebar) {
                Button(model.showsSidebar ? "隐藏边栏" : "显示边栏") { withMotion(.panel) { model.showsSidebar.toggle() } }
                    .keyboardShortcut("s", modifiers: [.command, .control])
                Button("搜索说过的话") { model.find() }
                    .keyboardShortcut("f", modifiers: .command)
                // The right column shows Dou unless a note or job is open there.
                if model.showsInspector || model.focus != nil {
                    Button(model.showsInspector ? "回到 Dou" : "显示刚才看的") { model.showsInspector.toggle() }
                        .keyboardShortcut("i", modifiers: [.command, .option])
                }
                Divider()
                Button("放大字体") { model.zoomIn() }
                    .keyboardShortcut("=", modifiers: .command)
                Button("缩小字体") { model.zoomOut() }
                    .keyboardShortcut("-", modifiers: .command)
                Button("默认字号") { model.resetZoom() }
                    .keyboardShortcut("0", modifiers: .command)
            }
        }

        // A phone or another Mac is paired by scanning or copying from this window on the primary Mac, so the link never
        // passes through a chat.
        Window("连接其他设备", id: "pair") {
            PairView().capture(.pair).environment(model)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView().environment(model)
        }
    }
}

/// Forgetting the pairing means pasting a link from the primary Mac again, so it asks first. Menu commands sit outside the
/// window's environment, so the action comes in as a closure.
struct DisconnectButton: View {
    let disconnect: () -> Void

    var body: some View {
        Button("断开与主 Mac 的连接…") {
            let alert = NSAlert()
            alert.messageText = "断开与主 Mac 的连接？"
            alert.informativeText = "之后要在主 Mac 上重新拷贝配对链接才能再连上。"
            alert.addButton(withTitle: "断开").hasDestructiveAction = true
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn { disconnect() }
        }
    }
}

private struct PairButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("连接其他设备…") { openWindow(id: "pair") }
    }
}

struct NotRunningView: View {
    @Environment(Model.self) private var model
    @State private var link = ""
    @State private var error: String?
    @State private var connecting = false

    var body: some View {
        VStack(spacing: 18) {
            Logo(size: 56)
            VStack(spacing: 6) {
                Text("连接到你的 Dou")
                    .font(.system(size: 18, weight: .semibold))
                Text("在主 Mac 的 Dou 菜单里选「连接其他设备…」，拷贝配对链接，粘贴到这里。在家走家里的网络，出门也能连。")
                    .font(.system(size: 13))
                    .foregroundStyle(.sub)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            }
            HStack(spacing: 8) {
                TextField("粘贴配对链接", text: $link)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .cossInputChrome(radius: 8)
                    .onSubmit(connectRemote)
                Button(connecting ? "正在连接…" : "连接", action: connectRemote)
                    .buttonStyle(.coss(.primary, size: .md))
                    .disabled(connecting || link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .frame(maxWidth: 420)

            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(.dangerFg)
            }
        }
        // A Dou starting on this Mac is found by itself; there is nothing to press.
        .task {
            while model.account == nil, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                model.findAccount()
            }
        }
        .padding(36)
        .frame(minWidth: 560, minHeight: 380)
        .background(.surface)
        .foregroundStyle(.ink)
    }

    private func connectRemote() {
        connecting = true
        Task {
            error = await model.pair(with: link)
            connecting = false
        }
    }
}
