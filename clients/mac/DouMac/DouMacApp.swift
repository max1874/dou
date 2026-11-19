import DouKit
import SwiftUI

@main
struct DouMacApp: App {
    @State private var model = Model()

    init() { Capture.configure() }

    var body: some Scene {
        // One window: there is one Dou and one conversation.
        Window("Dou", id: "main") {
            Group {
                if model.account == nil { NotRunningView() } else { MainView() }
            }
            .capture()
            .environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1428, height: 848)
        .commands {
            // The phone app is given the token once; copying it here keeps it out of chats and screenshots.
            CommandGroup(after: .appInfo) {
                Button("拷贝 iPhone 连接口令") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.account?.token ?? "", forType: .string)
                }
                .disabled(model.account == nil)
            }
            CommandGroup(after: .sidebar) {
                Button(model.showsInspector ? "隐藏检查器" : "显示检查器") { model.showsInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }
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
