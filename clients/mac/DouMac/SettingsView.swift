import DouKit
import SwiftUI
import UniformTypeIdentifiers

/// 设置 (⌘,): how this Mac reaches Dou and how large the words are, and what Dou is plugged into.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("通用", systemImage: "gearshape") { General() }
            Tab("插件", systemImage: "powerplug") { Plugins() }
        }
        .frame(width: 500)
        .capture(.settings)
    }
}

private struct General: View {
    private enum KeyChange: Equatable { case idle, saved, failed(String) }
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var newKey = ""
    @State private var keyChange = KeyChange.idle

    var body: some View {
        Form {
            Section {
                LabeledContent("字号") {
                    ControlGroup {
                        Button("缩小", systemImage: "minus", action: model.zoomOut).disabled(model.textScale <= 0.85)
                        Button("\(Int((model.textScale * 100).rounded()))%", action: model.resetZoom).monospacedDigit()
                        Button("放大", systemImage: "plus", action: model.zoomIn).disabled(model.textScale >= 1.35)
                    }
                    .fixedSize()
                }
            }
            Section {
                if model.isLocalAccount {
                    LabeledContent("Dou 在这台 Mac 上") { Button("连接其他设备…") { openWindow(id: "pair") } }
                    if let notice = model.loginNotice { Text(notice).foregroundStyle(.secondary) }
                } else if model.account != nil {
                    LabeledContent("这台 Mac 连着主 Mac 上的 Dou") { DisconnectButton(disconnect: model.disconnectRemote) }
                } else {
                    Text("这台 Mac 还没连上 Dou").foregroundStyle(.secondary)
                }
            }
            if model.canReplaceModelKey {
                Section {
                    LabeledContent("模型 API 密钥") {
                        HStack {
                            SecureField("新的模型 API 密钥", text: Binding(get: { newKey }, set: { newKey = $0; keyChange = .idle }), prompt: Text("输入新密钥"))
                                .labelsHidden()
                                .frame(width: 170)
                                .onSubmit(replaceKey)
                            Button("更换", action: replaceKey).disabled(newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    switch keyChange {
                    case .saved: Text("新密钥已保存，Dou 重新启动后就用它。").foregroundStyle(.secondary)
                    case .failed(let message): Text(message).foregroundStyle(Tokens.danger)
                    case .idle: EmptyView()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear {
            newKey = ""
            keyChange = .idle
        }
    }

    private func replaceKey() {
        do {
            try model.replaceModelKey(newKey)
            newKey = ""
            keyChange = .saved
        } catch {
            keyChange = .failed(error.localizedDescription)
        }
    }
}

/// The plugins Dou has and whether each is running; for mail, the mailboxes connected and the way to connect another.
private struct Plugins: View {
    @Environment(Model.self) private var model

    var body: some View {
        let plugins = model.conversation.plugins
        Form {
            if plugins.isEmpty {
                Text(model.account == nil ? "这台 Mac 还没连上 Dou" : "Dou 现在没有装任何插件。").foregroundStyle(.secondary)
            }
            ForEach(plugins) { plugin in
                Section {
                    LabeledContent {
                        Text(status(plugin)).foregroundStyle(plugin.status == "error" ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.secondary))
                    } label: {
                        Text(plugin.title ?? plugin.name)
                        Text(plugin.description)
                    }
                    if let error = plugin.error, !error.isEmpty {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Tokens.danger)
                    }
                    if plugin.name == "mail" {
                        ForEach(model.conversation.mailAccounts) { account in
                            LabeledContent(account.email) {
                                Text(account.authorized ? "已连接" : "需要授权").foregroundStyle(account.authorized ? AnyShapeStyle(.secondary) : AnyShapeStyle(Tokens.danger))
                            }
                        }
                        if plugin.status == "active" { ConnectGmail() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .task { await model.conversation.refreshPlugins() }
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
            Text("要连接新的邮箱，在主 Mac 上打开 Dou。").foregroundStyle(.secondary)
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
