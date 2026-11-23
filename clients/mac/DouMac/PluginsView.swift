import DouKit
import SwiftUI

/// Installed Dou plugins and their live runtime status (`GET /v1/plugins` & `/v1/plugins/mail/accounts`).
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
                    Label("刷新", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 12))
                        .foregroundStyle(.sub)
                }
                .buttonStyle(.plain)
                .disabled(refreshing)
                .help("刷新插件状态")

                Button { model.showsInspector.toggle() } label: {
                    Label(model.showsInspector ? "隐藏检查器" : "显示检查器", systemImage: "sidebar.trailing")
                        .labelStyle(.iconOnly).font(.system(size: 11)).foregroundStyle(.sub)
                }
                .buttonStyle(.plain)
            }
            Rectangle().fill(.line).frame(height: 1)

            if plugins.isEmpty {
                ContentUnavailableView("没有已安装的插件", systemImage: "powerplug",
                                       description: Text("插件会在 Dou Core 启动时自动挂载。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(plugins) { plugin in
                            PluginCard(
                                plugin: plugin,
                                mailAccounts: plugin.name == "mail" ? accounts : []
                            )
                        }
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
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

    private var statusColor: Color {
        switch plugin.status {
        case "active": .ok
        case "error": .red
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                TopicBadge(icon: plugin.name == "mail" ? "envelope" : "powerplug", size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(plugin.name.capitalized).font(.system(size: 15, weight: .semibold))
                        HStack(spacing: 5) {
                            Circle().fill(statusColor).frame(width: 6, height: 6)
                            Text(statusLabel).font(.system(size: 11.5)).foregroundStyle(.sub)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(.selected, in: .capsule)
                    }
                    Text(plugin.description).font(.system(size: 12.5)).foregroundStyle(.sub)
                }
                Spacer()
            }

            if let error = plugin.error, !error.isEmpty {
                Text(error).font(.system(size: 12)).foregroundStyle(.red)
            }

            if !mailAccounts.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("已连接邮箱（\(mailAccounts.count)）")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.sub)
                        .padding(.bottom, 8)
                    VStack(spacing: 0) {
                        ForEach(Array(mailAccounts.enumerated()), id: \.element.id) { index, account in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(account.authorized ? .ok : .orange)
                                    .frame(width: 7, height: 7)
                                Text(account.email).font(.system(size: 13))
                                Text(account.provider.uppercased())
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.sub)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.selected, in: .capsule)
                                Spacer()
                                Text(account.authorized ? "已授权" : "未授权")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(account.authorized ? .sub : .orange)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            if index < mailAccounts.count - 1 {
                                Rectangle().fill(.line).frame(height: 1)
                            }
                        }
                    }
                    .background(.field, in: .rect(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line))
                }
            }

            if !plugin.actions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("能力（\(plugin.actions.count)）")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.sub)
                    FlowLayout(spacing: 6) {
                        ForEach(plugin.actions) { action in
                            Text(action.name)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.sub)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(.surface, in: .capsule)
                                .overlay(Capsule().strokeBorder(.line))
                                .help(action.description)
                        }
                    }
                }
            }
        }
        .padding(18)
        .background(.card, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.line))
    }
}
