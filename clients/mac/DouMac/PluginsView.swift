import DouKit
import SwiftUI

/// Installed Dou plugins and their live runtime status: single clean flat cards, no nested frames.
struct PluginsView: View {
    @Environment(Model.self) private var model

    var body: some View {
        let plugins = model.conversation.plugins
        let accounts = model.conversation.mailAccounts

        VStack(spacing: 0) {
            Bar {
                Text("插件").douFont(15, weight: .semibold)
                Spacer()
            }
            CossSeparator()

            if plugins.isEmpty {
                CossEmpty(
                    title: "没有已安装的插件",
                    icon: "powerplug",
                    description: "Dou 现在没有装任何插件。"
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(plugins) { plugin in
                            PluginCard(
                                plugin: plugin,
                                mailAccounts: plugin.name == "mail" ? accounts : []
                            )
                        }
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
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

    private var statusVariant: CossBadgeVariant {
        switch plugin.status {
        case "active": .success
        case "error": .destructive
        default: .secondary
        }
    }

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
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                TopicBadge(icon: plugin.name == "mail" ? "envelope" : "powerplug", size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(plugin.title ?? plugin.name).douFont(15.5, weight: .semibold)
                        CossBadge(text: statusLabel, dot: statusDot, variant: statusVariant)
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
                CossSeparator()
                VStack(alignment: .leading, spacing: 8) {
                    Text("已连接邮箱（\(mailAccounts.count)）")
                        .douFont(12.5, weight: .medium)
                        .foregroundStyle(.sub)
                    VStack(spacing: 0) {
                        ForEach(Array(mailAccounts.enumerated()), id: \.element.id) { index, account in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(account.authorized ? .ok : .warning)
                                    .frame(width: 6.5, height: 6.5)
                                Text(account.email).douFont(13.5)
                                Spacer()
                                Text(account.authorized ? "已连接" : "需要授权")
                                    .douFont(12.5)
                                    .foregroundStyle(account.authorized ? .okFg : .warningFg)
                            }
                            .padding(.vertical, 8)
                            if index < mailAccounts.count - 1 {
                                CossSeparator()
                            }
                        }
                    }
                }
            }

            if plugin.name == "mail" && plugin.status == "active" {
                ConnectGmail()
            }
        }
        .padding(18)
        .background(.card, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.line, lineWidth: 0.75))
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
                Button("连接 Gmail 账号…") { Task { await connect() } }
                    .buttonStyle(.coss(.outline, size: .sm))
                    .disabled(model.conversation.connection != .online)
                if let failure {
                    Text(failure).douFont(12.5).foregroundStyle(.dangerFg)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await model.conversation.refreshPlugins() }
            }
        } else {
            Text("要连接新的邮箱，在主 Mac 上打开 Dou。").douFont(12.5).foregroundStyle(.sub)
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
