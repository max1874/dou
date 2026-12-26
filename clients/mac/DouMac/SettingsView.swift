import DouKit
import SwiftUI
import UniformTypeIdentifiers

/// The settings, a small window of their own: this Mac's few choices, what Dou is connected to, and the devices he is reached from.
struct SettingsView: View {
    @Environment(Model.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 2) {
                row("通用", .settings, .general)
                row("连接", .connectors, .connections)
                row("设备", .devices, .devices)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.top, 62)
            .frame(width: 196)
            .frame(maxHeight: .infinity)
            .background(Tokens.field.opacity(0.7))
            if model.settings == .devices {
                DevicesView(disconnect: model.disconnectRemote)
            } else {
                ScrollView {
                    Group {
                        if model.settings == .general { GeneralSettings() } else { ConnectionSettings() }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 32)
                    .padding(.top, 56)
                    .padding(.bottom, 32)
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(model.settings)
            }
        }
        .ignoresSafeArea()
        .frame(width: 750, height: 560)
        .background(Tokens.paper, ignoresSafeAreaEdges: .all)
        .inked()
        .environment(model.conversation)
        .windowMinimizeBehavior(.disabled)
        .task { await model.conversation.refreshPlugins() }
        // Without a Dou there is nothing here to set.
        .onChange(of: model.account == nil) { _, gone in if gone { dismissWindow(id: "settings") } }
    }

    private func row(_ name: String, _ icon: Icon.Kind, _ settings: Model.Settings) -> some View {
        let chosen = model.settings == settings
        return Button { model.settings = settings } label: {
            HStack(spacing: 12) {
                Icon(icon, size: 16)
                Text(name).text(.body)
                Spacer(minLength: 0)
            }
            .foregroundStyle(chosen ? Tokens.ink : Tokens.soft)
            .padding(.horizontal, 13)
            .frame(height: 40)
            .background(chosen ? Tokens.ink.opacity(0.075) : .clear, in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private struct GeneralSettings: View {
    @Environment(Model.self) private var model
    @State private var replacingKey = false
    @State private var key = ""
    @State private var keyNote: String?
    @FocusState private var typingKey: Bool

    var body: some View {
        VStack(spacing: 0) {
            Line(first: true) {
                Text("字号")
                Spacer(minLength: 12)
                HStack(spacing: 8) {
                    size(.textSmaller, 15, "缩小字体", at: Model.fontSizes.first!, action: model.zoomOut)
                    size(.textLarger, 19, "放大字体", at: Model.fontSizes.last!, action: model.zoomIn)
                }
                .padding(.trailing, -6)
            }
            if model.isLocalAccount, let notes = model.primaryWorkspace {
                Button { NSWorkspace.shared.activateFileViewerSelecting([notes]) } label: {
                    Line {
                        Text("笔记文件夹")
                        Spacer(minLength: 12)
                        Text((notes.path as NSString).abbreviatingWithTildeInPath).text(.callout).foregroundStyle(.tertiary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .buttonStyle(PressStyle())
            }
            if model.isLocalAccount, model.canReplaceModelKey { modelKey }
            Button(action: Updater.shared.checkForUpdates) {
                Line {
                    Text("版本")
                    Spacer(minLength: 12)
                    Text(Updater.versionText).text(.callout).monospacedDigit().foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(PressStyle())
            .help("检查更新")
            if !model.isLocalAccount {
                DisconnectButton(title: "断开连接", disconnect: model.disconnectRemote)
                    .buttonStyle(PressStyle())
                    .foregroundStyle(Tokens.danger)
                    .text(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 34)
            }
            if let notice = model.loginNotice { Trouble(notice).padding(.top, 24) }
        }
    }

    private func size(_ icon: Icon.Kind, _ side: CGFloat, _ name: String, at end: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(icon, size: side).frame(width: 30, height: 26) }
            .buttonStyle(PressStyle())
            .disabled(model.fontSize == end)
            .help(name)
            .accessibilityLabel(name)
    }

    @ViewBuilder private var modelKey: some View {
        Line {
            Text("模型密钥")
            Spacer(minLength: 12)
            if replacingKey {
                SecureField("新密钥", text: $key, prompt: Text(verbatim: ""))
                    .textFieldStyle(.plain)
                    .focused($typingKey)
                    .onSubmit(saveKey)
                    .onExitCommand { (replacingKey, key) = (false, "") }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Tokens.field, in: .rect(cornerRadius: 12, style: .continuous))
                    .onAppear { typingKey = true }
                Button("保存", action: saveKey).buttonStyle(OutlineStyle())
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                Button("更换") { (keyNote, replacingKey) = (nil, true) }.buttonStyle(OutlineStyle())
            }
        }
        if let keyNote { Trouble(keyNote).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 13) }
    }

    private func saveKey() {
        do {
            try model.replaceModelKey(key)
            (key, replacingKey, keyNote) = ("", false, "重启 Dou 后换成新的")
        } catch {
            keyNote = error.localizedDescription
        }
    }
}

/// What Dou is connected to. Each mailbox stands under Gmail; the first one needs a Google client of Max's own, so until there
/// is one its place is how to make it.
private struct ConnectionSettings: View {
    @Environment(Model.self) private var model
    @State private var choosingFile = false
    @State private var imported = false
    @State private var busy = false
    @State private var failure: String?

    /// A mailbox can only be connected on the Mac Dou runs on, so elsewhere Gmail is listed once there is one.
    private var listsMail: Bool { model.isLocalAccount || !model.conversation.mailAccounts.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if listsMail { gmail }
            OtherServices(first: !listsMail)
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): Task { await importFile(url) }
            case .failure(let cause):
                if (cause as NSError).code != NSUserCancelledError { failure = "文件没能打开，请重新选择" }
            }
        }
        // Back from the browser, where a mailbox is allowed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.conversation.refreshPlugins() }
        }
    }

    @ViewBuilder private var gmail: some View {
        ServiceLine("Gmail", first: true) { ServiceIcon(.gmail) } trailing: {
            if canConnect, !needsClient {
                Button("添加邮箱") { Task { await connect() } }.buttonStyle(OutlineStyle()).disabled(resting)
            }
        }
        VStack(alignment: .leading, spacing: 0) {
            if let trouble = failure ?? mailPlugin?.error.flatMap({ $0.isEmpty ? nil : $0 }) {
                Trouble(trouble.trimmingCharacters(in: ["。"])).padding(.vertical, 10)
            } else if mailPlugin.map({ $0.status != "active" }) == true {
                Trouble("Dou 的邮件没在运行").padding(.vertical, 10)
            }
            Mailboxes(ruled: false) {
                if canConnect, !needsClient {
                    Button("重新授权") { Task { await connect() } }.buttonStyle(OutlineStyle()).foregroundStyle(Tokens.danger).disabled(resting)
                } else {
                    Text("授权过期").text(.callout).foregroundStyle(Tokens.danger).fixedSize()
                }
            }
            if canConnect, needsClient {
                step(1, "在 Google 创建个人项目，选「桌面应用」，下载 JSON", "https://console.cloud.google.com/auth/overview/personal?clientType=desktop&isAgent=true")
                step(2, "在同一个项目里启用 Gmail API", "https://console.cloud.google.com/flows/enableapi?apiid=gmail.googleapis.com")
                Button("选择下载的 JSON", action: chooseFile).buttonStyle(OutlineStyle()).disabled(resting).padding(.vertical, 14)
            }
        }
        .padding(.leading, 57)
        .padding(.bottom, 12)
    }

    private func step(_ number: Int, _ words: String, _ address: String) -> some View {
        Link(destination: URL(string: address)!) {
            Line(first: number == 1 && model.conversation.mailAccounts.isEmpty, alignment: .firstTextBaseline) {
                Text("\(number)").monospacedDigit().foregroundStyle(.tertiary)
                Text(words).lineSpacing(4).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Icon(.forward, size: 14).foregroundStyle(.secondary).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            }
        }
        .buttonStyle(PressStyle())
    }

    private var mailPlugin: PluginInfo? { model.conversation.plugins.first { $0.name == "mail" } }

    private var canConnect: Bool {
        (mailPlugin?.status ?? "active") == "active" && model.isLocalAccount && (model.runsDou || !needsClient)
    }

    private var needsClient: Bool { !imported && model.conversation.gmailClientConfigured == false }
    private var resting: Bool { busy || model.conversation.connection != .online }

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
        guard model.runsDou, let client = model.conversation.client, !busy else { return }
        busy = true
        defer { busy = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count <= 65536 else {
            failure = "请选择从 Google 下载的桌面客户端 JSON 文件"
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
            failure = NSWorkspace.shared.open(try await client.connectGmail()) ? nil : "没能打开浏览器，请再点一次"
        } catch {
            failure = error.localizedDescription
        }
    }
}
