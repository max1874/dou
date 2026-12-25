import SwiftUI

/// Dou himself: his mark, what he has been doing in the background, what he is connected to, and then what each platform
/// adds for its own device.
public struct DouPage<More: View>: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    /// Whether a mailbox can be connected from here, so Gmail is listed before there is one.
    private let connectsMail: Bool
    /// Told whether anything is listed above it.
    private let more: (Bool) -> More

    public init(connectsMail: Bool = false, @ViewBuilder more: @escaping (_ first: Bool) -> More) {
        self.connectsMail = connectsMail
        self.more = more
    }

    /// The latest few, those still going first.
    private var tasks: [Item] {
        let all = conversation.items.filter { $0.threaded && $0.task != nil }.sorted { $0.at > $1.at }
        return Array((all.filter(\.isActive) + all.filter { !$0.isActive }).prefix(3))
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                #if os(macOS)
                Face(size: 174).padding(.top, 28).padding(.bottom, 56)
                #else
                Face(size: 220).padding(.top, 20).padding(.bottom, 64)
                #endif
                if !tasks.isEmpty {
                    ForEach(Array(tasks.enumerated()), id: \.element.id) { index, item in
                        TaskRow(item: item, first: index == 0)
                    }
                    Color.clear.frame(height: 34)
                }
                services
                more(!listsMail && !conversation.feishu && plugins.isEmpty)
            }
            .pageMargins()
        }
        .task { await conversation.refreshPlugins() }
        .motion(.presence, value: tasks.map(\.id))
    }

    private var listsMail: Bool { connectsMail || !conversation.mailAccounts.isEmpty }
    private var plugins: [PluginInfo] { conversation.plugins.filter { $0.name != "mail" } }

    @ViewBuilder private var services: some View {
        if listsMail {
            Button { actions.open(.gmail) } label: {
                Line(first: true) {
                    ServiceIcon(.gmail)
                    Text("Gmail")
                    Spacer(minLength: 12)
                    if conversation.mailAccounts.contains(where: { !$0.authorized }) {
                        Text("授权过期").text(.callout).foregroundStyle(Tokens.danger)
                    }
                }
            }
            .buttonStyle(PressStyle())
        }
        if conversation.feishu {
            Line(first: !listsMail) {
                ServiceIcon(.feishu)
                Text("飞书")
            }
        }
        ForEach(plugins) { plugin in
            Line(first: !listsMail && !conversation.feishu && plugin.id == plugins.first?.id) {
                LineIcon(.connectors)
                Text(plugin.title ?? plugin.name)
                Spacer(minLength: 12)
                if plugin.status == "error" {
                    Text("出错了").text(.callout).foregroundStyle(Tokens.danger)
                } else if plugin.status != "active" {
                    Text("停用").text(.callout).foregroundStyle(.tertiary)
                }
            }
        }
    }
}

private struct TaskRow: View {
    @Environment(\.conversationActions) private var actions
    let item: Item
    let first: Bool
    @State private var stopping = false

    var body: some View {
        Button { item.task.map { actions.open(.thread($0)) } } label: {
            Line(first: first) {
                Text(item.headline).lineLimit(1)
                Spacer(minLength: 12)
                if item.isActive {
                    Color.clear.frame(width: 20, height: 1)
                } else {
                    let at = item.ended ?? item.at
                    Text(at.dayName == "今天" ? at.clock : at.dayName).text(.callout).monospacedDigit().foregroundStyle(.tertiary).fixedSize()
                }
            }
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .trailing) {
            if item.isActive {
                Button {
                    stopping = true
                    Task {
                        await actions.stop(item)
                        stopping = false
                    }
                } label: {
                    Icon(.stop, size: 19).frame(width: 44, height: 44)
                }
                .buttonStyle(PressStyle())
                .disabled(stopping)
                .accessibilityLabel("停下")
                .padding(.trailing, -12)
            }
        }
    }
}

/// The mailboxes Dou reads, and beside one whose permission ran out, what can be done about it here.
public struct Mailboxes<Fix: View>: View {
    @Environment(Conversation.self) private var conversation
    private let fix: Fix

    public init(@ViewBuilder fix: () -> Fix) { self.fix = fix() }

    public var body: some View {
        ForEach(Array(conversation.mailAccounts.enumerated()), id: \.element.id) { index, account in
            let parts = account.email.split(separator: "@", maxSplits: 1)
            Line(first: index == 0) {
                Text("\(Text(parts.first ?? ""))\(Text(parts.count > 1 ? "@" + parts[1] : "").foregroundStyle(.tertiary))")
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer(minLength: 12)
                if !account.authorized { fix }
            }
        }
    }
}
