import DouKit
import SwiftUI

@main
enum DouEntry {
    @MainActor static func main() {
        if CommandLine.arguments == [CommandLine.arguments[0], "--supervise-primary"] {
            do { try PrimaryMac.superviseSelectedNotes() }
            catch {
                FileHandle.standardError.write(Data(("Dou: " + error.localizedDescription + "\n").utf8))
                exit(1)
            }
        } else { DouMacApp.main() }
    }
}

struct DouMacApp: App {
    @State private var model = Model()
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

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
                if model.account == nil { SetupView() } else { MainView() }
            }
            .transition(.opacity)
            .motion(.presence, value: model.account == nil)
            .capture()
            .environment(model)
            .onAppear {
                delegate.model = model
                Updater.shared.start(with: model)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.conversation.hold(true)
            }
        }
        .defaultSize(width: 1180, height: 800)
        // On the scene, so the number stays right with the window closed.
        .onChange(of: model.conversation.unread?.count ?? 0, initial: true) { _, count in
            NSApplication.shared.dockTile.badgeLabel = count > 0 ? String(count) : nil
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                SettingsButton(model: model)
            }
            CommandGroup(after: .appInfo) {
                Button("检查更新…") { Updater.shared.checkForUpdates() }
                Divider()
                if model.account != nil { PairButton(model: model) }
                if !model.isLocalAccount && model.account != nil {
                    DisconnectButton(disconnect: model.disconnectRemote)
                }
            }
            CommandGroup(after: .sidebar) {
                Button("搜索") { model.show(.search) }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(model.account == nil || model.viewing != nil)
                Button("事情") { model.show(model.page == .things ? .talk : .things) }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                    .disabled(model.account == nil || model.viewing != nil)
                Divider()
                Button("放大字体") { model.zoomIn() }
                    .keyboardShortcut("=", modifiers: .command)
                Button("缩小字体") { model.zoomOut() }
                    .keyboardShortcut("-", modifiers: .command)
                Button("默认字号") { model.resetZoom() }
                    .keyboardShortcut("0", modifiers: .command)
            }
        }

        Window("设置", id: "settings") {
            SettingsView().capture(settings: true).environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        MenuBarExtra("Dou", isInserted: .constant(showsMenuBarItem)) {
            PrimaryMenu(model: model)
        }
    }

    private var showsMenuBarItem: Bool {
        #if DEBUG
        if Capture.mode != nil { return false }
        #endif
        return model.isPrimary
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: Model?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model?.reopenPrimary()
        return true
    }
}

private struct PrimaryMenu: View {
    let model: Model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("打开 Dou") { openWindow(id: "main") }
        PairButton(model: model)
        Button("检查更新…") { Updater.shared.checkForUpdates() }
        Divider()
        Button("退出 Dou") { NSApp.terminate(nil) }
    }
}

/// Forgetting the pairing means pasting a link from the primary Mac again, so it asks first. Menu commands sit outside the
/// window's environment, so the action comes in as a closure.
struct DisconnectButton: View {
    var title = "断开与主 Mac 的连接…"
    let disconnect: () -> Void

    var body: some View {
        Button(title) {
            let alert = NSAlert()
            alert.messageText = "断开与主 Mac 的连接？"
            alert.informativeText = "之后要用别的设备上的配对链接才能再连上。"
            alert.addButton(withTitle: "断开").hasDestructiveAction = true
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn { disconnect() }
        }
    }
}

private struct SettingsButton: View {
    let model: Model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("设置…") {
            openWindow(id: "settings")
        }
        .keyboardShortcut(",", modifiers: .command)
        .disabled(model.account == nil)
    }
}

private struct PairButton: View {
    let model: Model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("连接其他设备") {
            model.settings = .devices
            openWindow(id: "settings")
        }
        .disabled(model.account == nil)
    }
}
