import DouKit
import SwiftUI
import UniformTypeIdentifiers

/// Dou's page on the Mac: what every device shows of him, then pairing another device and this Mac's few settings.
struct AboutPage: View {
    @Environment(Model.self) private var model
    @State private var replacingKey = false
    @State private var key = ""
    @State private var keyNote: String?
    @FocusState private var typingKey: Bool

    var body: some View {
        DouPage(connectsMail: model.isLocalAccount) { first in
            Button { model.open(.pairing) } label: {
                Line(first: first) {
                    LineIcon(.qr)
                    Text("连接其他设备")
                }
            }
            .buttonStyle(PressStyle())
            Color.clear.frame(height: 34)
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

/// The mailboxes Dou reads. The first one needs a Google client of Max's own, so until there is one the page is how to make it.
struct GmailPage: View {
    @Environment(Model.self) private var model
    @State private var choosingFile = false
    @State private var imported = false
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle("Gmail").padding(.bottom, 14)
                if let trouble = failure ?? mailPlugin?.error.flatMap({ $0.isEmpty ? nil : $0 }) {
                    Trouble(trouble.trimmingCharacters(in: ["。"])).padding(.vertical, 10)
                }
                Mailboxes {
                    if canConnect, !needsClient {
                        Button("重新授权") { Task { await connect() } }.buttonStyle(OutlineStyle()).foregroundStyle(Tokens.danger).disabled(resting)
                    } else {
                        Text("授权过期").text(.callout).foregroundStyle(Tokens.danger).fixedSize()
                    }
                }
                if mailPlugin.map({ $0.status != "active" }) == true, mailPlugin?.error?.isEmpty != false {
                    Trouble("Dou 的邮件没在运行")
                } else if canConnect, needsClient {
                    step(1, "在 Google 创建个人项目，选「桌面应用」，下载 JSON", "https://console.cloud.google.com/auth/overview/personal?clientType=desktop&isAgent=true")
                    step(2, "在同一个项目里启用 Gmail API", "https://console.cloud.google.com/flows/enableapi?apiid=gmail.googleapis.com")
                    Button("选择下载的 JSON", action: chooseFile).buttonStyle(PillStyle()).disabled(resting).padding(.top, 24)
                } else if canConnect {
                    Button { Task { await connect() } } label: {
                        Line(first: model.conversation.mailAccounts.isEmpty) {
                            Icon(.plus, size: 17)
                            Text("添加邮箱")
                        }
                    }
                    .buttonStyle(PressStyle())
                    .disabled(resting)
                }
            }
            .pageMargins()
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): Task { await importFile(url) }
            case .failure(let cause):
                if (cause as NSError).code != NSUserCancelledError { failure = "文件没能打开，请重新选择" }
            }
        }
        .task { await model.conversation.refreshPlugins() }
        // Back from the browser, where a mailbox is allowed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.conversation.refreshPlugins() }
        }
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
        guard model.isPrimary, let client = model.conversation.client, !busy else { return }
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
