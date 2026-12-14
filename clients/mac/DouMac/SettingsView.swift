import DouKit
import SwiftUI
import UniformTypeIdentifiers

/// Subtle window ground behind Settings cards: alabaster in light, deep charcoal in dark.
let settingsGround = Color(light: 0xF7F7F8, dark: 0x171719)
private let cardSurface = Color(light: 0xFFFFFF, dark: 0x242426)

/// 设置 as a calm macOS page: borderless identity header, hairline cards on soft ground, borderless controls, no helper essays.
struct SettingsPage: View {
    @Environment(Model.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                IdentityHeader()
                AppearanceSection()
                if model.isLocalAccount { ThisMacSection() }
                PluginsSection()
                AboutSection()
            }
            .frame(maxWidth: 580, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 30)
            .padding(.bottom, 52)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(QuietPillButtonStyle())
    }
}

private struct IdentityHeader: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 14) {
            Face(size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text("Dou").font(.system(size: 17, weight: .semibold))
                StatusDot(text: statusText, good: isOnline, bad: isBad)
            }
            Spacer(minLength: 12)
            if model.isLocalAccount {
                Button("连接其他设备…") { openWindow(id: "pair") }
            } else if model.account != nil {
                DisconnectButton(title: "断开连接", disconnect: model.disconnectRemote)
                    .buttonStyle(QuietPillButtonStyle(destructive: true))
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
    }

    private var isOnline: Bool { model.conversation.connection == .online }

    private var isBad: Bool {
        switch model.conversation.connection {
        case .offline, .unpaired: true
        case .online, .connecting: false
        }
    }

    private var statusText: String {
        switch model.conversation.connection {
        case .online: "在线 · " + (model.isLocalAccount ? "本机运行" : "主 Mac")
        case .connecting: "正在连接…"
        case .offline: "连不上"
        case .unpaired: "配对失效了"
        }
    }
}

private struct AppearanceSection: View {
    @Environment(Model.self) private var model

    var body: some View {
        SettingsCard("外观") {
            CardRow("对话字号", first: true) {
                FontSizeMenu(size: model.fontSize) { model.setFontSize($0) }
            }
        }
    }
}

private struct FontSizeMenu: View {
    let size: Int
    let choose: (Int) -> Void
    @State private var hovered = false

    var body: some View {
        Menu {
            ForEach(Model.fontSizes, id: \.self) { pt in
                Button {
                    choose(pt)
                } label: {
                    Text(pt == size ? "\(pt) pt  ✓" : "\(pt) pt")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text("\(size) pt")
                    .font(.system(size: 13))
                    .foregroundStyle(hovered ? .primary : .secondary)
                    .monospacedDigit()
                Icon(.chevrons, size: 11)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(.primary.opacity(hovered ? 0.05 : 0), in: .rect(cornerRadius: 7, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.trailing, -8)
        .onHover { hovered = $0 }
        .accessibilityLabel("对话字号")
    }
}

private struct ThisMacSection: View {
    private enum KeyChange: Equatable { case idle, saved, failed(String) }
    @Environment(Model.self) private var model
    @State private var newKey = ""
    @State private var keyChange = KeyChange.idle

    var body: some View {
        let hasWorkspace = model.primaryWorkspace != nil
        if hasWorkspace || model.canReplaceModelKey || model.loginNotice != nil {
            VStack(alignment: .leading, spacing: 8) {
                if hasWorkspace || model.canReplaceModelKey {
                    SettingsCard("本机") {
                        if let notes = model.primaryWorkspace {
                            CardRow("笔记目录", first: true) {
                                Text((notes.path as NSString).abbreviatingWithTildeInPath)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([notes]) }
                            }
                        }
                        if model.canReplaceModelKey {
                            CardRow("模型密钥", detail: keyFeedback, detailIsError: isKeyError, first: !hasWorkspace) {
                                SecureField("新密钥", text: Binding(get: { newKey }, set: { newKey = $0; keyChange = .idle }), prompt: Text("输入新密钥"))
                                    .labelsHidden()
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5))
                                    .padding(.horizontal, 9)
                                    .frame(width: 148, height: 26)
                                    .background(Tokens.bubble.opacity(0.7), in: .rect(cornerRadius: 7, style: .continuous))
                                    .onSubmit(replaceKey)
                                Button("更换", action: replaceKey)
                                    .disabled(newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                    }
                }
                if let notice = model.loginNotice {
                    Text(notice).font(.footnote).foregroundStyle(.secondary).padding(.leading, 6)
                }
            }
            .onDisappear { (newKey, keyChange) = ("", .idle) }
        }
    }

    private var keyFeedback: String? {
        switch keyChange {
        case .idle: nil
        case .saved: "已保存，重新启动后生效"
        case .failed(let message): message
        }
    }

    private var isKeyError: Bool {
        if case .failed = keyChange { return true }
        return false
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

private struct PluginsSection: View {
    @Environment(Model.self) private var model

    var body: some View {
        let plugins = model.conversation.plugins
        if !plugins.isEmpty {
            SettingsCard("插件") {
                ForEach(Array(plugins.enumerated()), id: \.element.id) { index, plugin in
                    if plugin.name == "mail" {
                        MailPluginRows(plugin: plugin, first: index == 0)
                    } else {
                        CardRow(
                            plugin.title ?? plugin.name,
                            detail: plugin.error.flatMap { $0.isEmpty ? nil : $0 },
                            detailIsError: plugin.status == "error",
                            first: index == 0
                        ) {
                            StatusDot(text: pluginStatus(plugin), good: plugin.status == "active", bad: plugin.status == "error")
                        }
                    }
                }
            }
            .task { await model.conversation.refreshPlugins() }
        }
    }
}

private struct MailPluginRows: View {
    @Environment(Model.self) private var model
    let plugin: PluginInfo
    let first: Bool
    @State private var choosingFile = false
    @State private var imported = false
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        CardRow(
            plugin.title ?? plugin.name,
            detail: failure ?? plugin.error.flatMap { $0.isEmpty ? nil : $0 },
            detailIsError: failure != nil || plugin.status == "error",
            first: first
        ) {
            StatusDot(text: pluginStatus(plugin), good: plugin.status == "active", bad: plugin.status == "error")
            if canConnect {
                if needsClient {
                    Button("导入客户端…", action: chooseFile).disabled(actionDisabled)
                } else {
                    Button("连接 Gmail…") { Task { await connect() } }.disabled(actionDisabled)
                }
            }
        }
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

        if canConnect && needsClient {
            VStack(alignment: .leading, spacing: 4) {
                Text("在 Google [创建个人项目](https://console.cloud.google.com/auth/overview/personal?clientType=desktop&isAgent=true) 选「桌面应用」下载 JSON，并在同项目 [启用 Gmail API](https://console.cloud.google.com/flows/enableapi?apiid=gmail.googleapis.com) 后导入。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 32)
            .padding(.trailing, 16)
            .padding(.bottom, 12)
        }

        ForEach(model.conversation.mailAccounts) { account in
            CardRow(account.email, nested: true) {
                StatusDot(text: account.authorized ? "已连接" : "需要授权", good: account.authorized, bad: !account.authorized)
            }
        }
    }

    private var canConnect: Bool {
        plugin.status == "active" && model.isLocalAccount && (model.isPrimary || !needsClient)
    }

    private var needsClient: Bool { !imported && model.conversation.gmailClientConfigured == false }
    private var actionDisabled: Bool { busy || model.conversation.connection != .online }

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

private struct AboutSection: View {
    var body: some View {
        SettingsCard("关于") {
            CardRow("版本", first: true) {
                Text(Updater.versionText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button("检查更新…") { Updater.shared.checkForUpdates() }
            }
        }
    }
}

private func pluginStatus(_ plugin: PluginInfo) -> String {
    switch plugin.status {
    case "active": "运行中"
    case "disabled": "已停用"
    case "error": "异常"
    default: "未知"
    }
}

private struct StatusDot: View {
    let text: String
    let good: Bool
    let bad: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(good ? AnyShapeStyle(Tokens.ok) : bad ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.tertiary))
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
    }
}

/// Hairline card holding grouped rows, title outside the card (Orca SettingsGroup rhythm).
private struct SettingsCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                content
            }
            .background(cardSurface, in: .rect(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.primary.opacity(scheme == .dark ? 0.09 : 0.075), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(scheme == .dark ? 0.22 : 0.03), radius: 2, y: 1)
        }
    }
}

private struct CardRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var detailIsError = false
    var nested = false
    var first = false
    @ViewBuilder let trailing: Trailing

    init(
        _ title: String,
        detail: String? = nil,
        detailIsError: Bool = false,
        nested: Bool = false,
        first: Bool = false,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.detail = detail
        self.detailIsError = detailIsError
        self.nested = nested
        self.first = first
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 0) {
            if !first {
                Rectangle()
                    .fill(.primary.opacity(0.07))
                    .frame(height: 0.5)
                    .padding(.leading, nested ? 32 : 16)
                    .padding(.trailing, 16)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: nested ? 13 : 13.5, weight: nested ? .regular : .regular))
                        .foregroundStyle(nested ? .secondary : .primary)
                        .lineLimit(1)
                    if let detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(detailIsError ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.secondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 10) { trailing }
            }
            .padding(.leading, nested ? 32 : 16)
            .padding(.trailing, 16)
            .padding(.vertical, nested ? 9 : 10)
            .frame(minHeight: nested ? 40 : 46)
        }
    }
}

/// Borderless quiet capsule matching Dou's monochrome language (no white box inside white card).
private struct QuietPillButtonStyle: ButtonStyle {
    var destructive = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(destructive ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.primary))
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(.primary.opacity(configuration.isPressed ? 0.1 : 0.05), in: .capsule)
            .opacity(enabled ? 1 : 0.4)
    }
}
