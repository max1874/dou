import SwiftUI

/// A service Dou is connected to: its mark on a tile, its name, and what stands at the end of the row.
public struct ServiceLine<Mark: View, Trailing: View>: View {
    private let name: String
    private let first: Bool
    private let mark: Mark
    private let trailing: Trailing

    public init(_ name: String, first: Bool, @ViewBuilder mark: () -> Mark, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        (self.name, self.first, self.mark, self.trailing) = (name, first, mark(), trailing())
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !first { Rule() }
            HStack(spacing: 15) {
                mark
                    .frame(width: 42, height: 42)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Tokens.line))
                Text(name)
                Spacer(minLength: 12)
                trailing
            }
            .text(.body)
            .padding(.vertical, 10)
        }
        .contentShape(.rect)
    }
}

/// What Dou is connected to besides the mail, whose row each platform makes its own.
public struct OtherServices: View {
    @Environment(Conversation.self) private var conversation
    private let first: Bool

    /// Whether nothing stands above them.
    public init(first: Bool) { self.first = first }

    public var body: some View {
        let plugins = conversation.plugins.filter { $0.name != "mail" }
        if conversation.feishu { ServiceLine("飞书", first: first) { ServiceIcon(.feishu) } }
        ForEach(plugins) { plugin in
            ServiceLine(plugin.title ?? plugin.name, first: first && !conversation.feishu && plugin.id == plugins.first?.id) { Icon(.connectors, size: 21) } trailing: {
                if plugin.status == "error" {
                    Text("出错了").text(.callout).foregroundStyle(Tokens.danger)
                } else if plugin.status != "active" {
                    Text("停用").text(.callout).foregroundStyle(.tertiary)
                }
            }
        }
    }
}

/// The mailboxes Dou reads, and beside one whose permission ran out, what can be done about it here.
public struct Mailboxes<Fix: View>: View {
    @Environment(Conversation.self) private var conversation
    private let ruled: Bool
    private let fix: Fix

    /// `ruled` where they are a page of their own rather than lines under their service.
    public init(ruled: Bool = true, @ViewBuilder fix: () -> Fix) { (self.ruled, self.fix) = (ruled, fix()) }

    public var body: some View {
        ForEach(Array(conversation.mailAccounts.enumerated()), id: \.element.id) { index, account in
            if ruled { Line(first: index == 0) { row(account) } } else { HStack(spacing: 14) { row(account) }.text(.body).frame(minHeight: 40) }
        }
    }

    @ViewBuilder private func row(_ account: MailAccountInfo) -> some View {
        let parts = account.email.split(separator: "@", maxSplits: 1)
        Text("\(Text(parts.first ?? ""))\(Text(parts.count > 1 ? "@" + parts[1] : "").foregroundStyle(.tertiary))")
            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        Spacer(minLength: 12)
        if !account.authorized { fix }
    }
}
