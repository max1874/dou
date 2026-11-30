import DouKit
import SwiftUI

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
                ConnectGmail().padding(.leading, 48)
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
    @State private var failure: String?

    var body: some View {
        if model.isLocalAccount {
            HStack(spacing: 10) {
                // Grok's secondary button: 32 high, radius 8, a 9 per cent grey.
                Button { Task { await connect() } } label: {
                    Text("连接 Gmail 账号…")
                        .douFont(14)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(.frameBg, in: .rect(cornerRadius: 8))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                    .disabled(model.conversation.connection != .online)
                if let failure {
                    Text(failure).douFont(12.5).foregroundStyle(.dangerFg)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await model.conversation.refreshPlugins() }
            }
        } else {
            Text("要连接新的邮箱，在主 Mac 上打开 Dou。").douFont(13).foregroundStyle(.sub)
        }
    }

    private func connect() async {
        guard let client = model.conversation.client else { return }
        do {
            NSWorkspace.shared.open(try await client.connectGmail())
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}
