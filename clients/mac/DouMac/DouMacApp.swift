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
            CommandGroup(after: .appInfo) { PairButton() }
            CommandGroup(after: .sidebar) {
                Button(model.showsInspector ? "隐藏检查器" : "显示检查器") { model.showsInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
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

    var body: some View {
        ContentUnavailableView {
            Label("这台 Mac 上没有运行 Dou", systemImage: "bolt.horizontal.circle")
        } description: {
            Text("App 在 ~/.local/state/dou/ 下找 Dou 写的 app.json，没有找到。启动 Dou 之后再找一次。")
        } actions: {
            Button("再找一次") { model.findAccount() }
        }
        .frame(minWidth: 560, minHeight: 360)
    }
}
