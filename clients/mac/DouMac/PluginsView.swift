import DouKit
import SwiftUI
import UniformTypeIdentifiers

/// Installed Dou plugins and their live status, each a card in Grok Bot's widget language (`DESIGN.md`, 2026-11-30).
struct PluginsView: View {
    @Environment(Model.self) private var model

    var body: some View {
        let plugins = model.conversation.plugins
        let accounts = model.conversation.mailAccounts

        VStack(spacing: 0) {
            if plugins.isEmpty {
                CossEmpty(
                    title: "没有已安装的插件",
                    icon: "powerplug.portrait",
                    description: "Dou 现在没有装任何插件。"
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        PageTitle(title: "插件").padding(.bottom, 4)
                        ForEach(plugins) { plugin in
                            PluginCard(
                                plugin: plugin,
                                mailAccounts: plugin.name == "mail" ? accounts : []
                            )
                        }
                    }
                    .frame(maxWidth: 640, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, 20)
                    .padding(.bottom, 36)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
        .task { await model.conversation.refreshPlugins() }
    }
}

private struct PluginCard: View {
    @Environment(Model.self) private var model
    @State private var showingMailWatch = false
    let plugin: PluginInfo
    let mailAccounts: [MailAccountInfo]

    private var statusDot: Color {
        switch plugin.status {
        case "active": .ok
        case "error": .danger
        default: .faint
        }
    }

    private var statusLabel: String {
        switch plugin.status {
        case "active": "运行中"
        case "disabled": "已停用"
        case "error": "异常"
        default: "未知"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                TopicBadge(icon: plugin.name == "mail" ? "envelope" : "powerplug.portrait", size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(plugin.title ?? plugin.name).douFont(14, weight: .medium)
                        // Grok's status pill: 22 high, 13 points, a 9 per cent grey.
                        HStack(spacing: 6) {
                            Circle().fill(statusDot).frame(width: 6, height: 6)
                            Text(statusLabel)
                        }
                        .douFont(13, weight: .medium)
                        .foregroundStyle(.neutral)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(.frameBg, in: .capsule)
                    }
                    Text(plugin.description).douFont(13).foregroundStyle(.sub)
                }
                Spacer()
            }

            if let error = plugin.error, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(.dangerFg)
            }

            if !mailAccounts.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("已连接的邮箱 · \(mailAccounts.count)")
                        .douFont(12)
                        .foregroundStyle(.sub)
                        .padding(.bottom, 4)
                    ForEach(mailAccounts) { account in
                        HStack(spacing: 10) {
                            Text(account.email).douFont(13)
                            Spacer()
                            Text(account.authorized ? "已连接" : "需要授权")
                                .douFont(13)
                                .foregroundStyle(account.authorized ? .okFg : .warningFg)
                        }
                        .frame(height: 36)
                        .overlay(alignment: .top) { Rectangle().fill(.line).frame(height: 0.5) }
                    }
                }
                .padding(.leading, 48)
            }

            if plugin.name == "mail" && plugin.status == "active" {
                VStack(alignment: .leading, spacing: 10) {
                    Button("新邮件提醒…") { showingMailWatch = true }
                        .buttonStyle(.coss(.secondary, size: .sm))
                    ConnectGmail()
                }
                .padding(.leading, 48)
                .sheet(isPresented: $showingMailWatch) {
                    VStack(spacing: 0) {
                        HStack {
                            Text("新邮件提醒").font(.title3.bold())
                            Spacer()
                            Button("完成") { showingMailWatch = false }.keyboardShortcut(.cancelAction)
                        }
                        .padding(20)
                        Divider()
                        MailWatchView()
                    }
                    .environment(model.conversation)
                    .frame(width: 510, height: 580)
                }
            }
        }
        .padding(16)
        .background(.surface, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.inputLine, lineWidth: 0.5))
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
        if model.isLocalAccount {
            VStack(alignment: .leading, spacing: 9) {
                if !imported && model.conversation.gmailClientConfigured == false {
                    if model.isPrimary {
                        Text("首次连接 Gmail").douFont(15, weight: .medium)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("在 Google [创建个人项目](https://console.cloud.google.com/auth/overview/personal?clientType=desktop&isAgent=true)，选择仅本人可用的「桌面应用」，下载客户端 JSON 文件。")
                            Text("在同一项目[启用 Gmail API](https://console.cloud.google.com/flows/enableapi?apiid=gmail.googleapis.com)，再把文件导入 Dou。")
                        }
                        .douFont(14)
                        .foregroundStyle(.neutral)
                        .fixedSize(horizontal: false, vertical: true)
                        Button("选择客户端 JSON 文件…", action: chooseFile)
                            .buttonStyle(.coss(.secondary, size: .sm))
                    } else {
                        primaryHint
                    }
                } else {
                    if imported {
                        Text("已导入客户端。接下来用创建它的 Google 账号授权。")
                            .douFont(13).foregroundStyle(.sub)
                    }
                    Button("连接 Gmail 账号…") { Task { await connect() } }
                        .buttonStyle(.coss(.secondary, size: .sm))
                }
                if let failure {
                    Text(failure).douFont(12.5).foregroundStyle(.dangerFg)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
        } else {
            primaryHint
        }
    }

    private var primaryHint: some View {
        Text("要连接新的邮箱，在主 Mac 上打开 Dou。").douFont(13).foregroundStyle(.sub)
    }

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
        guard let file = try? FileHandle(forReadingFrom: url) else {
            failure = "文件没能打开，请重新选择。"
            return
        }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 65537), data.count <= 65536 else {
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
            let opened = NSWorkspace.shared.open(try await client.connectGmail())
            failure = opened ? nil : "没能打开浏览器，请再点一次连接。"
        } catch {
            failure = error.localizedDescription
        }
    }
}
