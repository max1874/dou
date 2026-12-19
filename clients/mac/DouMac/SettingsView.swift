import DouKit
import SwiftUI
import UniformTypeIdentifiers

private let sheetSurface = Color(light: 0xF6F6F8, dark: 0x1E1E22)
private let groupSurface = Color(light: 0xFFFFFF, dark: 0x252529)

/// Centered 480pt modal sheet floating over the live conversation (after Meta Muse + Manus 2.0 + ChatGPT):
/// holds Dou's Profile/Settings, Connections overview, and Gmail 4-mailbox drill-down without ever clearing the window.
struct DouModalOverlay: View {
    @Environment(Model.self) private var model
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.black.opacity(scheme == .dark ? 0.46 : 0.18))
                .ignoresSafeArea()
                .onTapGesture { close() }

            if let route = model.modal {
                VStack(spacing: 0) {
                    switch route {
                    case .profile:
                        ProfileSheet(close: close)
                    case .connectors(let fromProfile):
                        ConnectorsSheet(fromProfile: fromProfile, close: close)
                    case .gmail(let fromProfile):
                        GmailSheet(fromProfile: fromProfile, close: close)
                    }
                }
                .frame(width: 480)
                .background(sheetSurface, in: .rect(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(.primary.opacity(scheme == .dark ? 0.11 : 0.08), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(scheme == .dark ? 0.58 : 0.18), radius: 34, y: 16)
                .padding(24)
                .task { await model.conversation.refreshPlugins() }
            }
        }
    }

    private func close() {
        withMotion(.presence) { model.modal = nil }
    }
}

// MARK: - 1. Dou Profile / Settings Sheet

private struct ProfileSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow
    let close: () -> Void

    @State private var replacingKey = false
    @State private var newKey = ""
    @State private var keyFeedback: String?
    @State private var keyError = false

    var body: some View {
        SheetHeader(title: "设置", back: nil, close: close)

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Face(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dou").font(.system(size: 14.5, weight: .semibold))
                    StatusDot(text: statusText, good: isOnline, bad: isBad)
                }
                Spacer(minLength: 8)
                if model.isLocalAccount {
                    Button("连接其他设备") {
                        close()
                        openWindow(id: "pair")
                    }
                    .buttonStyle(OutlinedActionButtonStyle())
                } else if model.account != nil {
                    DisconnectButton(title: "断开连接", disconnect: {
                        close()
                        model.disconnectRemote()
                    })
                    .buttonStyle(OutlinedActionButtonStyle(destructive: true))
                }
            }
            .padding(.horizontal, 2)

            SheetGroup {
                SheetButtonRow(first: true, inset: 14) {
                    withMotion(.presence) { model.modal = .connectors(fromProfile: true) }
                } label: {
                    Text("已连接").font(.system(size: 13.5))
                    Spacer(minLength: 8)
                    Text(connectedSummary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Icon(.forward, size: 11)
                        .foregroundStyle(.tertiary)
                }

                SheetRow(inset: 14) {
                    Text("对话字号").font(.system(size: 13.5))
                    Spacer(minLength: 8)
                    FontSizeMenu(size: model.fontSize) { model.setFontSize($0) }
                }

                if model.isLocalAccount, let notes = model.primaryWorkspace {
                    SheetButtonRow(inset: 14) {
                        NSWorkspace.shared.activateFileViewerSelecting([notes])
                    } label: {
                        Text("笔记目录").font(.system(size: 13.5))
                        Spacer(minLength: 8)
                        Text((notes.path as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Icon(.forward, size: 11)
                            .foregroundStyle(.tertiary)
                    }
                }

                if model.isLocalAccount && model.canReplaceModelKey {
                    SheetRow(inset: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("模型密钥").font(.system(size: 13.5))
                            if let keyFeedback {
                                Text(keyFeedback)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(keyError ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.secondary))
                            }
                        }
                        Spacer(minLength: 8)
                        if replacingKey {
                            SecureField("新密钥", text: $newKey, prompt: Text("输入新密钥"))
                                .labelsHidden()
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 8)
                                .frame(width: 140, height: 26)
                                .background(Tokens.bubble.opacity(0.7), in: .rect(cornerRadius: 7, style: .continuous))
                                .onSubmit(saveKey)
                            Button("保存", action: saveKey)
                                .buttonStyle(OutlinedActionButtonStyle(compact: true))
                                .disabled(newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        } else {
                            Button("更换") {
                                keyFeedback = nil
                                replacingKey = true
                            }
                            .buttonStyle(OutlinedActionButtonStyle(compact: true))
                        }
                    }
                }

                SheetRow(inset: 14) {
                    Text("版本").font(.system(size: 13.5))
                    Spacer(minLength: 8)
                    Text(Updater.versionText)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Button("检查更新") { Updater.shared.checkForUpdates() }
                        .buttonStyle(OutlinedActionButtonStyle(compact: true))
                }
            }

            if let notice = model.loginNotice {
                Text(notice)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 20)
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

    private var connectedSummary: String {
        var names: [String] = []
        if !model.conversation.mailAccounts.isEmpty { names.append("Gmail") }
        if model.conversation.feishu { names.append("飞书") }
        return names.isEmpty ? "管理" : names.joined(separator: " · ")
    }

    private func saveKey() {
        do {
            try model.replaceModelKey(newKey)
            newKey = ""
            replacingKey = false
            keyError = false
            keyFeedback = "已保存，重启后生效"
        } catch {
            keyError = true
            keyFeedback = error.localizedDescription
        }
    }
}

// MARK: - 2. Connections Overview Sheet (Meta Muse 480px drill-down)

private struct ConnectorsSheet: View {
    @Environment(Model.self) private var model
    let fromProfile: Bool
    let close: () -> Void

    var body: some View {
        SheetHeader(
            title: "连接",
            back: fromProfile ? { withMotion(.presence) { model.modal = .profile } } : nil,
            close: close
        )

        VStack(alignment: .leading, spacing: 8) {
            Text("已连接")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            SheetGroup {
                SheetButtonRow(first: true, height: 52, inset: 56) {
                    withMotion(.presence) { model.modal = .gmail(fromProfile: fromProfile) }
                } label: {
                    ServiceIcon(.gmail, size: 30)
                    Text("Gmail").font(.system(size: 13.5, weight: .medium))
                    Spacer(minLength: 8)
                    Text(gmailSummary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(gmailNeedsAttention ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.secondary))
                    Icon(.forward, size: 11)
                        .foregroundStyle(.tertiary)
                }

                SheetRow(height: 52, inset: 56) {
                    ServiceIcon(.feishu, size: 30)
                    Text("飞书").font(.system(size: 13.5, weight: .medium))
                    Spacer(minLength: 8)
                    Text(model.conversation.feishu ? "在线" : "未启用")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }

                ForEach(extraPlugins) { plugin in
                    SheetRow(height: 52, inset: 14) {
                        Text(plugin.title ?? plugin.name).font(.system(size: 13.5, weight: .medium))
                        Spacer(minLength: 8)
                        Text(pluginStatus(plugin))
                            .font(.system(size: 12.5))
                            .foregroundStyle(plugin.status == "error" ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.secondary))
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 20)
    }

    private var extraPlugins: [PluginInfo] {
        model.conversation.plugins.filter { $0.name != "mail" }
    }

    private var gmailNeedsAttention: Bool {
        model.conversation.mailAccounts.contains { !$0.authorized }
    }

    private var gmailSummary: String {
        let accounts = model.conversation.mailAccounts
        if accounts.isEmpty { return "未连接" }
        let expired = accounts.filter { !$0.authorized }.count
        if expired > 0 { return "\(expired) 个需授权" }
        return "\(accounts.count) 个邮箱"
    }
}

// MARK: - 3. Gmail 4-Mailbox Drill-Down Sheet (Zero rainbow circles, zero "• 已连接" spam)

private struct GmailSheet: View {
    @Environment(Model.self) private var model
    let fromProfile: Bool
    let close: () -> Void

    @State private var choosingFile = false
    @State private var imported = false
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        SheetHeader(
            back: { withMotion(.presence) { model.modal = .connectors(fromProfile: fromProfile) } },
            close: close,
            titleView: {
                HStack(spacing: 8) {
                    ServiceIcon(.gmail, size: 22)
                    Text("Gmail").font(.system(size: 14.5, weight: .semibold))
                }
            },
            trailing: {
                if canConnect {
                    if needsClient {
                        Button("导入配置", action: chooseFile)
                            .buttonStyle(OutlinedActionButtonStyle())
                            .disabled(actionDisabled)
                    } else {
                        Button {
                            Task { await connect() }
                        } label: {
                            HStack(spacing: 4) {
                                Icon(.plus, size: 11)
                                Text("添加")
                            }
                        }
                        .buttonStyle(OutlinedActionButtonStyle())
                        .disabled(actionDisabled)
                    }
                }
            }
        )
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

        VStack(alignment: .leading, spacing: 12) {
            if let errorMessage = failure ?? mailPlugin?.error.flatMap({ $0.isEmpty ? nil : $0 }) {
                Text(errorMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(Tokens.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }

            if canConnect && needsClient {
                Text("在 Google [创建个人项目](https://console.cloud.google.com/auth/overview/personal?clientType=desktop&isAgent=true) 选「桌面应用」下载 JSON，并在同项目 [启用 Gmail API](https://console.cloud.google.com/flows/enableapi?apiid=gmail.googleapis.com) 后导入。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }

            let accounts = model.conversation.mailAccounts
            SheetGroup {
                if accounts.isEmpty {
                    SheetRow(first: true, height: 48, inset: 14) {
                        Text("尚未连接邮箱")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                } else {
                    ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                        SheetRow(first: index == 0, height: 44, inset: 50) {
                            ServiceIcon(.gmail, size: 24)
                            SplitEmailText(account.email, size: 13.5)
                            Spacer(minLength: 8)
                            if !account.authorized {
                                if canConnect && !needsClient {
                                    Button("重新授权") { Task { await connect() } }
                                        .buttonStyle(OutlinedActionButtonStyle(destructive: true, compact: true))
                                        .disabled(actionDisabled)
                                } else {
                                    Text("需重新授权")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Tokens.danger)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 20)
    }

    private var mailPlugin: PluginInfo? {
        model.conversation.plugins.first { $0.name == "mail" }
    }

    private var canConnect: Bool {
        (mailPlugin?.status ?? "active") == "active" && model.isLocalAccount && (model.isPrimary || !needsClient)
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
            failure = NSWorkspace.shared.open(try await client.connectGmail()) ? nil : "没能打开浏览器，请再点一次添加。"
        } catch {
            failure = error.localizedDescription
        }
    }
}

// MARK: - Shared Modal Building Blocks

private struct SheetHeader<TitleView: View, Trailing: View>: View {
    let back: (() -> Void)?
    let close: () -> Void
    @ViewBuilder let titleView: TitleView
    @ViewBuilder let trailing: Trailing

    init(
        back: (() -> Void)?,
        close: @escaping () -> Void,
        @ViewBuilder titleView: () -> TitleView,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.back = back
        self.close = close
        self.titleView = titleView()
        self.trailing = trailing()
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                titleView
                HStack(spacing: 8) {
                    if let back {
                        CircleChromeButton(icon: .back, size: 12, label: "返回", action: back)
                    }
                    Spacer(minLength: 0)
                    trailing
                    CircleChromeButton(icon: .close, size: 11, label: "关闭", action: close)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            Rectangle()
                .fill(.primary.opacity(0.07))
                .frame(height: 0.5)
        }
    }
}

private extension SheetHeader where TitleView == Text, Trailing == EmptyView {
    init(title: String, back: (() -> Void)?, close: @escaping () -> Void) {
        self.init(back: back, close: close) {
            Text(title).font(.system(size: 14.5, weight: .semibold))
        }
    }
}

private struct CircleChromeButton: View {
    let icon: Icon.Kind
    let size: CGFloat
    let label: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Icon(icon, size: size)
                .foregroundStyle(.primary.opacity(hovered ? 1 : 0.78))
                .frame(width: 28, height: 28)
                .background(
                    .primary.opacity(hovered ? (scheme == .dark ? 0.13 : 0.1) : (scheme == .dark ? 0.075 : 0.055)),
                    in: .circle
                )
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct SheetGroup<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(groupSurface, in: .rect(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(.primary.opacity(scheme == .dark ? 0.08 : 0.065), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.03), radius: 2, y: 1)
    }
}

private struct SheetRow<Content: View>: View {
    var first = false
    var height: CGFloat = 44
    var inset: CGFloat = 14
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            if !first {
                Rectangle()
                    .fill(.primary.opacity(0.065))
                    .frame(height: 0.5)
                    .padding(.leading, inset)
            }
            HStack(spacing: 12) {
                content
            }
            .padding(.horizontal, 14)
            .frame(minHeight: height)
        }
    }
}

private struct SheetButtonRow<Label: View>: View {
    var first = false
    var height: CGFloat = 44
    var inset: CGFloat = 14
    let action: () -> Void
    @ViewBuilder let label: Label
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            SheetRow(first: first, height: height, inset: inset) {
                label
            }
            .background(.primary.opacity(hovered ? (scheme == .dark ? 0.04 : 0.025) : 0))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct FontSizeMenu: View {
    let size: Int
    let choose: (Int) -> Void
    @State private var hovered = false

    var body: some View {
        Menu {
            ForEach(Model.fontSizes, id: \.self) { pt in
                Button { choose(pt) } label: {
                    Text(pt == size ? "\(pt) pt  ✓" : "\(pt) pt")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text("\(size) pt")
                    .font(.system(size: 12.5))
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
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

/// 8pt-radius 1px hairline outlined action button (after Claude Desktop / Manus 2.0 / Notion): crisp and quiet.
private struct OutlinedActionButtonStyle: ButtonStyle {
    var destructive = false
    var compact = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(destructive ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.primary.opacity(0.92)))
            .padding(.horizontal, compact ? 9 : 11)
            .frame(height: compact ? 25 : 28)
            .background(background(pressed: configuration.isPressed), in: shape)
            .overlay(shape.strokeBorder(borderColor, lineWidth: 0.75))
            .opacity(enabled ? 1 : 0.4)
    }

    private func background(pressed: Bool) -> Color {
        if destructive {
            return Tokens.danger.opacity(pressed ? 0.16 : 0)
        }
        if scheme == .light {
            return pressed ? .black.opacity(0.06) : .white
        }
        return pressed ? .white.opacity(0.1) : .clear
    }

    private var borderColor: Color {
        if destructive { return Tokens.danger.opacity(scheme == .dark ? 0.36 : 0.3) }
        return .primary.opacity(scheme == .dark ? 0.15 : 0.14)
    }
}

private func pluginStatus(_ plugin: PluginInfo) -> String {
    switch plugin.status {
    case "active": "在线"
    case "disabled": "已停用"
    case "error": "异常"
    default: "未知"
    }
}
