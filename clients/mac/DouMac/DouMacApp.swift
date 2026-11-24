import DouKit
import SwiftUI

@main
struct DouMacApp: App {
    @State private var model = Model()

    init() { Capture.configure() }

    var body: some Scene {
        // One conversation window: there is one Dou and one conversation.
        Window("Dou", id: "main") {
            Group {
                if model.account == nil { NotRunningView() } else { MainView() }
            }
            .capture(.main)
            .environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1428, height: 848)
        .commands {
            CommandGroup(after: .appInfo) {
                PairButton()
                if !model.isLocalAccount && model.account != nil {
                    Button("断开远程连接…") { model.disconnectRemote() }
                }
            }
            CommandGroup(after: .sidebar) {
                Button("聊天记录与搜索…") { model.openHistory() }
                    .keyboardShortcut("k", modifiers: .command)
                Button(model.showsInspector ? "隐藏检查器" : "显示检查器") { model.showsInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
                Divider()
                Button("放大字体") { model.zoomIn() }
                    .keyboardShortcut("=", modifiers: .command)
                Button("缩小字体") { model.zoomOut() }
                    .keyboardShortcut("-", modifiers: .command)
                Button("默认字号") { model.resetZoom() }
                    .keyboardShortcut("0", modifiers: .command)
            }
        }

        // A phone is paired by scanning this on the Mac mini's own screen, so the link never passes through a chat.
        Window("连接手机", id: "pair") {
            PairView().capture(.pair).environment(model)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
    }
}

private struct PairButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("连接手机…") { openWindow(id: "pair") }
    }
}

struct NotRunningView: View {
    @Environment(Model.self) private var model
    @State private var link = ""
    @State private var error: String?

    var body: some View {
        VStack(spacing: 18) {
            Logo(size: 56)
            VStack(spacing: 6) {
                Text("连接到你的 Dou")
                    .font(.system(size: 18, weight: .semibold))
                Text("在这台 Mac 上粘贴配对链接，即可直连你的 Dou（在家局域网直连，出门自动走端到端加密中转）。")
                    .font(.system(size: 13))
                    .foregroundStyle(.sub)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
            }
            HStack(spacing: 8) {
                TextField("粘贴 dou://pair?... 配对链接", text: $link)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .cossInputChrome(radius: 8)
                    .onSubmit(connectRemote)
                Button("连接", action: connectRemote)
                    .buttonStyle(.coss(.primary, size: .md))
                    .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .frame(maxWidth: 420)

            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(.dangerFg)
            }

            Button("重新检测本机 Dou") { model.findAccount() }
                .buttonStyle(.coss(.outline, size: .sm))
        }
        .padding(36)
        .frame(minWidth: 560, minHeight: 380)
        .background(.surface)
        .foregroundStyle(.ink)
    }

    private func connectRemote() {
        error = model.pair(with: link)
    }
}
