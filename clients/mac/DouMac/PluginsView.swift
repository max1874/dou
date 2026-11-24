import DouKit
import SwiftUI

/// Installed Dou plugins and their live runtime status: single clean flat cards, no nested frames.
struct PluginsView: View {
    @Environment(Model.self) private var model
    @State private var refreshing = false

    var body: some View {
        @Bindable var model = model
        let plugins = model.conversation.plugins
        let accounts = model.conversation.mailAccounts

        VStack(spacing: 0) {
            Bar {
                Text("插件").font(.system(size: 14, weight: .semibold))
                Text("共 \(plugins.count) 个").font(.system(size: 12)).foregroundStyle(.faint)
                Spacer()
                Button {
                    refreshing = true
                    Task {
                        await model.conversation.refreshPlugins()
                        refreshing = false
                    }
                } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.coss(.ghost, size: .icon))
                .disabled(refreshing)
                .help("刷新插件状态")

                Button { model.showsInspector.toggle() } label: {
                    Image(systemName: "sidebar.trailing").font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.coss(.ghost, size: .icon))
                .help(model.showsInspector ? "隐藏检查器" : "显示检查器")
            }
            CossSeparator()

            if plugins.isEmpty {
                CossEmpty(
                    title: "没有已安装的插件",
                    icon: "powerplug",
                    description: "插件会在 Dou Core 启动时自动挂载。"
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
        default: plugin.status
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                TopicBadge(icon: plugin.name == "mail" ? "envelope" : "powerplug", size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(plugin.name.capitalized).font(.system(size: 14.5, weight: .semibold))
                        CossBadge(text: statusLabel, dot: statusDot, variant: statusVariant)
                    }
                    Text(plugin.description).font(.system(size: 12.5)).foregroundStyle(.sub)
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
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.sub)
                    VStack(spacing: 0) {
                        ForEach(Array(mailAccounts.enumerated()), id: \.element.id) { index, account in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(account.authorized ? .ok : .warning)
                                    .frame(width: 6.5, height: 6.5)
                                Text(account.email).font(.system(size: 13))
                                Text(account.provider.uppercased())
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.faint)
                                Spacer()
                                Text(account.authorized ? "已授权" : "未授权")
                                    .font(.system(size: 11.5))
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

            if !plugin.actions.isEmpty {
                CossSeparator()
                VStack(alignment: .leading, spacing: 8) {
                    Text("能力（\(plugin.actions.count)）")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.sub)
                    FlowLayout(spacing: 6) {
                        ForEach(plugin.actions) { action in
                            CossBadge(text: action.name, variant: .secondary, monospaced: true)
                                .help(action.description)
                        }
                    }
                }
            }
        }
        .padding(18)
        .background(.card, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.line, lineWidth: 0.75))
    }
}
