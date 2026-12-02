import DouKit
import SwiftUI
import UniformTypeIdentifiers

/// 设置 (⌘,): one page about Dou. Who he is and whether he is there, how large his words are, what this Mac holds for him,
/// and what he is plugged into.
struct SettingsView: View {
    @Environment(Model.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            DouHeader(place: model.isLocalAccount ? "在这台 Mac 上" : "在主 Mac 上")
            Display()
            if model.isLocalAccount { ThisMac() } else if model.account != nil { Remote() }
            Plugins()
        }
        .padding(.horizontal, 36)
        .padding(.top, 30)
        .padding(.bottom, 34)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .environment(model.conversation)
        .navigationTitle("设置")
        .capture(.settings)
    }
}

private struct Display: View {
    @Environment(Model.self) private var model

    var body: some View {
        Part("显示") {
            Row("字号", detail: "对话里的字，⌘+ 和 ⌘- 也能调") {
                HStack(spacing: 10) {
                    Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { model.textScale }, set: { model.setTextScale($0) }), in: 0.85...1.35)
                        .frame(width: 150)
                        .accessibilityLabel("字号")
                    Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// What the Mac that runs Dou holds for him: the notes, the way in for other devices, the model's key.
private struct ThisMac: View {
    private enum KeyChange: Equatable { case idle, saved, failed(String) }
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var newKey = ""
    @State private var keyChange = KeyChange.idle

    var body: some View {
        Part("这台 Mac") {
            if let notes = model.primaryWorkspace {
                Row("笔记", detail: (notes.path as NSString).abbreviatingWithTildeInPath) {
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([notes]) }
                }
            }
            Row("其他设备", detail: "手机或另一台 Mac 扫码，就连上这个 Dou") {
                Button("连接…") { openWindow(id: "pair") }
            }
            if model.canReplaceModelKey {
                Row("模型密钥", detail: keyNote) {
                    SecureField("新的模型 API 密钥", text: Binding(get: { newKey }, set: { newKey = $0; keyChange = .idle }), prompt: Text("输入新密钥"))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 8)
                        .frame(width: 150, height: 24)
                        .background(Tokens.bubble, in: .rect(cornerRadius: 6))
                        .onSubmit(replaceKey)
                    Button("更换", action: replaceKey).disabled(newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if let notice = model.loginNotice {
                Text(notice).font(.subheadline).foregroundStyle(.secondary).padding(.top, 10)
            }
        }
        .onDisappear { (newKey, keyChange) = ("", .idle) }
    }

    private var keyNote: String {
        switch keyChange {
        case .idle: "存在这台 Mac 的钥匙串里"
        case .saved: "已保存，Dou 重新启动后就用它"
        case .failed(let message): message
        }
    }

    private func replaceKey() {
        do {
            try model.replaceModelKey(newKey)
            (newKey, keyChange) = ("", .saved)
        } catch {
            keyChange = .failed(error.localizedDescription)
        }
    }
}

private struct Remote: View {
    @Environment(Model.self) private var model

    var body: some View {
        Part("这台 Mac") {
            Row("连着主 Mac 上的 Dou", detail: "笔记、定时任务和插件都在主 Mac 上") {
                DisconnectButton(disconnect: model.disconnectRemote)
            }
        }
    }
}

/// The plugins Dou has and whether each is running; for mail, the mailboxes connected and the way to connect another.
private struct Plugins: View {
    @Environment(Model.self) private var model

    var body: some View {
        let plugins = model.conversation.plugins
        if !plugins.isEmpty {
            Part("插件") {
                ForEach(plugins) { plugin in
                    Row(plugin.title ?? plugin.name, detail: plugin.error.flatMap { $0.isEmpty ? nil : $0 } ?? plugin.description) {
                        Status(text: status(plugin), good: plugin.status == "active", bad: plugin.status == "error")
                    }
                    if plugin.name == "mail" {
                        ForEach(model.conversation.mailAccounts) { account in
                            Row(account.email) {
                                Status(text: account.authorized ? "已连接" : "需要授权", good: account.authorized, bad: !account.authorized)
                            }
                            .padding(.leading, 18)
                        }
                        if plugin.status == "active" {
                            VStack(alignment: .leading, spacing: 8) { ConnectGmail() }.padding(.leading, 18).padding(.vertical, 11)
                            Divider()
                        }
                    }
                }
            }
            .task { await model.conversation.refreshPlugins() }
        }
    }

    private func status(_ plugin: PluginInfo) -> String {
        switch plugin.status {
        case "active": "运行中"
        case "disabled": "已停用"
        case "error": "异常"
        default: "未知"
        }
    }
}

private struct Status: View {
    let text: String
    let good: Bool
    let bad: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(good ? AnyShapeStyle(Tokens.ok) : bad ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.tertiary)).frame(width: 7, height: 7)
            Text(text).foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }
}

/// Adds a Gmail account, or authorizes one again: Google's consent page opens in the browser, and the list refreshes when
/// Max comes back to Dou. Google sends the browser back to the Mac that runs Dou, so only that Mac offers it.
private struct ConnectGmail: View {
    @Environment(Model.self) private var model
    @State private var choosingFile = false
    @State private var imported = false
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        if !model.isLocalAccount || (!model.isPrimary && needsClient) {
            Text("要连接新的邮箱，在主 Mac 上打开 Dou。").font(.subheadline).foregroundStyle(.secondary)
        } else {
            Group {
                if needsClient {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("首次连接 Gmail")
                        Group {
                            Text("在 Google [创建个人项目](https://console.cloud.google.com/auth/overview/personal?clientType=desktop&isAgent=true)，选择仅本人可用的「桌面应用」，下载客户端 JSON 文件。")
                            Text("在同一项目[启用 Gmail API](https://console.cloud.google.com/flows/enableapi?apiid=gmail.googleapis.com)，再把文件导入 Dou。")
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("选择客户端 JSON 文件…", action: chooseFile)
                } else {
                    if imported { Text("已导入客户端。接下来用创建它的 Google 账号授权。").foregroundStyle(.secondary) }
                    Button("连接 Gmail 账号…") { Task { await connect() } }
                }
                if let failure { Text(failure).foregroundStyle(Tokens.danger).fixedSize(horizontal: false, vertical: true) }
            }
            .disabled(busy || model.conversation.connection != .online)
            .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url): Task { await importFile(url) }
                case .failure(let cause):
                    if (cause as NSError).code != NSUserCancelledError { failure = "文件没能打开，请重新选择。" }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await model.conversation.refreshPlugins() }
            }
        }
    }

    private var needsClient: Bool { !imported && model.conversation.gmailClientConfigured == false }

    private func chooseFile() {
        failure = nil
        #if DEBUG
        if Capture.mode != nil, let file = Capture.environment["DOU_CAPTURE_GMAIL_FILE"] {
            Task { await importFile(URL(filePath: file)) }
            return
        }
        #endif
        choosingFile = true
    }

    private func importFile(_ url: URL) async {
        guard model.isPrimary, let client = model.conversation.client, !busy else { return }
        busy = true
        defer { busy = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count <= 65536 else {
            failure = "请选择从 Google 下载的桌面客户端 JSON 文件。"
            return
        }
        do {
            try await client.importGmailClient(data)
            imported = true
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
        await model.conversation.refreshPlugins()
    }

    private func connect() async {
        guard let client = model.conversation.client, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            failure = NSWorkspace.shared.open(try await client.connectGmail()) ? nil : "没能打开浏览器，请再点一次连接。"
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// 设置 as a page of the window: who Dou is and whether he is there, then what can be changed, in the page's own controls.
struct SettingsPage: View {
    @Environment(Model.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            HStack(spacing: 16) {
                Face(size: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Dou").font(.title2.weight(.semibold))
                    Text(model.conversation.connection == .online ? "在线 · " + (model.isLocalAccount ? "在这台 Mac 上" : "在主 Mac 上") : "连不上")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Display()
            if model.isLocalAccount { ThisMac() } else if model.account != nil { Remote() }
            Plugins()
        }
        .buttonStyle(SmallCapsuleButtonStyle())
    }
}

/// A button in a row: the quiet capsule, small.
private struct SmallCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background(Tokens.bubble.opacity(configuration.isPressed ? 0.6 : 1), in: .capsule)
            .opacity(enabled ? 1 : 0.4)
    }
}
