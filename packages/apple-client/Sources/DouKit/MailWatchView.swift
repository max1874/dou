import SwiftUI

struct MailWatch: Decodable, Sendable {
    struct Subscription: Decodable, Sendable {
        let account: String
        let email: String?
        let active: Bool
        let status: String?
    }
    struct Message: Decodable, Identifiable, Sendable {
        let id: String
        let from: String
        let subject: String
    }
    let subscriptions: [Subscription]
    let messages: [Message]
    let next: String?
}

/// A place to read incoming mail notices and talk to Dou about this channel's subscriptions.
public struct MailWatchView: View {
    @Environment(Conversation.self) private var conversation
    @State private var selection: String?
    @State private var drafts: [String: String] = [:]
    @State private var naming = false
    @State private var name = ""
    @State private var creating = false
    @State private var error: String?

    public init() {}

    private var topic: Topic? { conversation.topics.first { $0.id == selection } }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let topic {
                Menu {
                    ForEach(conversation.topics) { entry in
                        Button { selection = entry.id } label: {
                            if entry.id == topic.id { Label(entry.name, systemImage: "checkmark") }
                            else { Text(entry.name) }
                        }
                    }
                    Divider()
                    Button("新建频道…", action: newTopic)
                } label: {
                    Label(topic.name, systemImage: "folder").font(.headline).lineLimit(1)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                Divider()
                MailChannel(topic: topic, draft: Binding(get: { drafts[topic.id] ?? "" }, set: { drafts[topic.id] = $0 }))
                    .id(topic.id)
            } else {
                List {
                    Section {
                        ForEach(conversation.topics) { entry in
                            Button { selection = entry.id } label: { Label(entry.name, systemImage: "folder") }
                        }
                        Button(action: newTopic) { Label("新建频道…", systemImage: "plus") }
                    } header: {
                        Text("选择频道")
                    } footer: {
                        Text("选好频道后，告诉 Dou 要留意哪个邮箱。")
                    }
                }
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red).padding(.horizontal) }
        }
        .onChange(of: conversation.topics, initial: true) { _, topics in
            if topics.count == 1 { selection = topics[0].id }
            else if !topics.contains(where: { $0.id == selection }) { selection = nil }
        }
        .alert("新建频道", isPresented: $naming) {
            TextField("频道名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("创建") { Task { await create() } }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || creating)
        }
        .navigationTitle("新邮件提醒")
    }

    private func newTopic() { name = ""; naming = true }

    private func create() async {
        guard !creating else { return }
        creating = true
        defer { creating = false }
        do {
            let new = try await conversation.createTopic(name: name, icon: "envelope", instructions: "")
            selection = new.id
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct MailChannel: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.scenePhase) private var phase
    let topic: Topic
    @Binding var draft: String
    @State private var watch: MailWatch?
    @State private var archived: [Item] = []
    @State private var historyError: String?
    @State private var sending = false
    @State private var failure: String?
    @State private var actionError: String?
    @State private var revision = 0
    @State private var pages: [String] = []

    private var exchanges: [Item] {
        let live = conversation.items.filter { $0.kind == .task && $0.topic == topic.id }
        let ids = Set(live.map(\.id))
        return Array((live + archived.filter { !ids.contains($0.id) }).sorted { $0.at > $1.at }.prefix(20))
    }

    private var connected: Bool { conversation.connection == .online }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("提醒的邮箱").font(.headline)
                    if let watch {
                        if watch.subscriptions.isEmpty { detail("还没有订阅邮箱。") }
                        ForEach(watch.subscriptions, id: \.account) { subscription in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(subscription.email ?? address(subscription.account)).textSelection(.enabled)
                                    Spacer()
                                    detail(subscription.active ? "已开启" : "已停用")
                                }
                                if let status = subscription.status, !status.isEmpty { detail(status) }
                            }
                        }
                    } else if failure == nil { ProgressView().controlSize(.small) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(pages.isEmpty ? "新邮件" : "较早的邮件").font(.headline)
                    if let watch, watch.messages.isEmpty { detail("这个频道还没有新邮件。") }
                    ForEach(watch?.messages ?? []) { message in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(message.subject.isEmpty ? "（无主题）" : message.subject).fontWeight(.medium)
                            Text(message.from).font(.callout).foregroundStyle(.secondary)
                        }
                        .textSelection(.enabled)
                        Divider()
                    }
                    if watch?.next != nil || !pages.isEmpty {
                        HStack {
                            if !pages.isEmpty { Button("返回上一页") { pages.removeLast(); watch = nil; revision += 1 } }
                            if let next = watch?.next { Button("更早的提醒") { pages.append(next); watch = nil; revision += 1 } }
                        }
                        .font(.callout)
                    }
                }
                if !exchanges.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("最近和 Dou 说过").font(.headline)
                        ForEach(exchanges) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.prompt).fontWeight(.medium)
                                Text(item.text.isEmpty ? item.status.rawValue : item.text).foregroundStyle(.secondary)
                            }
                            .textSelection(.enabled)
                        }
                    }
                }
                if let failure { detail(failure) }
                if let historyError { detail(historyError) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        Divider()
        VStack(alignment: .leading, spacing: 8) {
            if !conversation.mailAccounts.isEmpty {
                Menu("选择邮箱") {
                    ForEach(conversation.mailAccounts) { account in
                        let active = watch?.subscriptions.contains {
                            $0.active && $0.account == account.alias && ($0.email == nil || $0.email?.caseInsensitiveCompare(account.email) == .orderedSame)
                        } == true
                        Button(account.email) {
                            draft = active ? "请暂停在这里提醒我 \(account.email) 的新邮件。" : "请在这里提醒我 \(account.email) 的新邮件。"
                        }
                        .disabled(!account.authorized)
                    }
                }
                .fixedSize()
                .disabled(sending || watch == nil)
            }
            HStack(alignment: .center, spacing: 8) {
                TextField("在这个频道和 Dou 说…", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                Button { Task { await send() } } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                        #if os(iOS)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        #endif
                }
                .buttonStyle(.plain)
                .accessibilityLabel("发送")
                .disabled(!connected || sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let actionError { Text(actionError).font(.callout).foregroundStyle(.red) }
            else if !connected { detail("正在连接 Dou…") }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .task(id: connected) {
            guard connected, let client = conversation.client else { return }
            do {
                let history = try await client.history(topic: topic.id, limit: 20)
                try Task.checkCancellation()
                archived = history.items.filter { $0.kind == .task }
                historyError = nil
            } catch {
                if !Task.isCancelled { historyError = error.localizedDescription }
            }
        }
        .task(id: connected && phase != .background ? revision : -1) {
            guard connected, phase != .background, let client = conversation.client else { return }
            while !Task.isCancelled {
                do {
                    let inbox = try await client.mailWatch(topic: topic.id, before: pages.last)
                    try Task.checkCancellation()
                    watch = inbox
                    failure = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    failure = error.localizedDescription
                }
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
            }
        }
    }

    private func address(_ alias: String) -> String {
        conversation.mailAccounts.first { $0.alias == alias }?.email ?? alias
    }

    private func detail(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(.secondary) }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true
        defer { sending = false }
        do {
            _ = try await conversation.send(text, topic: topic.id)
            if draft.trimmingCharacters(in: .whitespacesAndNewlines) == text { draft = "" }
            actionError = nil
            revision += 1
        } catch { actionError = error.localizedDescription }
    }
}
