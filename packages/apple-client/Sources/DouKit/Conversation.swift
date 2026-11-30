import Foundation
import Observation

/// Dou's one conversation as an app shows it: the snapshot, kept current by the event stream, reconnecting when it drops.
@Observable @MainActor
public final class Conversation {
    public enum Connection: Equatable, Sendable {
        case connecting
        case online
        /// Why the last attempt failed; another follows on its own.
        case offline(String)
        /// Dou no longer knows this device, so no attempt follows: only pairing again helps.
        case unpaired
    }

    public private(set) var items: [Item] = []
    /// Whether older archived history may still exist before the earliest loaded item per topic key ("" = main Dou).
    public private(set) var exhaustedTopics: Set<String> = []
    /// Where each thread's next older page starts; none yet means the latest page. It follows the pages themselves, because
    /// the snapshot keeps each 频道's recent items, so across every 频道 its earliest item can be far older than what it left out.
    private var olderCursors: [String: Date] = [:]
    /// Whether older history is currently being fetched.
    public private(set) var loadingOlder = false
    /// Available archived Beijing dates (`YYYY-MM-DD`, newest first).
    public private(set) var historyDays: [String] = []
    /// Cached latest page of full archived history so opening History (`⌘K`) renders immediately.
    public private(set) var cachedHistory: HistoryPage?
    /// Undo receipts can reach a search result or an outstanding history page before that row enters the conversation.
    private var historyEdits: [String: Item] = [:]
    /// Persistent topic channels (e.g. Mail), kept current by the stream.
    public private(set) var topics: [Topic] = []
    /// Installed plugins and connected mail accounts, loaded on connect and refreshed on demand.
    public private(set) var plugins: [PluginInfo] = []
    private var mail: MailAccounts?
    public var mailAccounts: [MailAccountInfo] { mail?.accounts ?? [] }
    public var gmailClientConfigured: Bool? { mail?.gmailClientConfigured }
    /// The scheduled jobs, read on connecting and kept current by the stream.
    public private(set) var schedule: Schedule?
    /// Whether Dou's Feishu entrance is on, as of the last snapshot.
    public private(set) var feishu = false
    /// The model Dou talks to, e.g. "deepseek-flash".
    public private(set) var model = ""
    public private(set) var connection = Connection.connecting
    public private(set) var client: DouClient?
    private var loop: Task<Void, Never>?
    private var imageCache: [String: Data] = [:]
    private var imageTasks: [String: Task<Data?, Never>] = [:]

    public init() {}

    /// The task Dou is working on in the conversation now.
    public var current: Item? { items.last(where: \.isInConversation) }

    /// The task Dou is working on in a specific topic (or main Dou when nil).
    public func current(in topic: String?) -> Item? {
        items.last { $0.isInConversation && $0.topic == topic }
    }

    public func connect(_ account: Account) {
        loop?.cancel()
        historyEdits = [:]
        client = nil
        connection = .connecting
        loop = Task { [weak self] in
            var wait = Duration.seconds(1)
            while !Task.isCancelled {
                do {
                    // Each attempt chooses the way in again: home when it answers, the relay otherwise.
                    let (client, events) = try await DouClient.connect(account)
                    let snapshot = try await client.snapshot()
                    let schedule = try await client.schedule()
                    let plugins = (try? await client.plugins()) ?? []
                    let mail = try? await client.mailStatus()
                    let initialHistory = try? await client.history(limit: 100)
                    guard let self, !Task.isCancelled else { return }
                    self.client = client
                    self.items = snapshot.items
                    self.exhaustedTopics = []
                    self.olderCursors = [:]
                    self.cachedHistory = initialHistory
                    self.historyDays = initialHistory?.days ?? []
                    self.topics = snapshot.topics
                    self.plugins = plugins
                    self.mail = mail
                    self.schedule = schedule
                    self.feishu = snapshot.feishu
                    self.model = snapshot.model
                    self.connection = .online
                    wait = .seconds(1)
                    for try await event in events { self.apply(event) }
                    self.connection = .offline("连接断了。")
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    if (error as? DouError)?.unpaired == true {
                        self.client = nil
                        self.connection = .unpaired
                        return
                    }
                    self.connection = .offline(error.localizedDescription)
                }
                try? await Task.sleep(for: wait)
                wait = min(wait * 2, .seconds(30))
            }
        }
    }

    public func disconnect() {
        loop?.cancel()
        loop = nil
        client = nil
        for task in imageTasks.values { task.cancel() }
        imageTasks.removeAll()
        connection = .connecting
    }

    /// Fetches an image attached to a message once and caches its bytes in memory.
    public func imageData(_ name: String) async -> Data? {
        if let cached = imageCache[name] { return cached }
        if let existing = imageTasks[name] { return await existing.value }
        guard let client else { return nil }
        let task = Task<Data?, Never> { try? await client.image(name) }
        imageTasks[name] = task
        let data = await task.value
        imageTasks[name] = nil
        if let data {
            if imageCache.count >= 64 { imageCache.removeAll(keepingCapacity: true) }
            imageCache[name] = data
        }
        return data
    }

    private func apply(_ event: Event) {
        switch event {
        case .item(let item):
            if let index = items.firstIndex(where: { $0.id == item.id }) {
                if items[index].undoable && !item.undoable { applyEdit(item) }
                else { items[index] = item }
            } else { items.append(item) }
        case .historyItem(let item):
            applyEdit(item)
        case .remove(let id):
            items.removeAll { $0.id == id }
        case .text(let task, let text):
            if let index = items.lastIndex(where: { $0.task == task }) { items[index].text += text }
        case .schedule(let schedule):
            self.schedule = schedule
        case .topics(let topics):
            self.topics = topics
        }
    }

    private func applyEdit(_ item: Item) {
        historyEdits[item.id] = item
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
        if let index = cachedHistory?.items.firstIndex(where: { $0.id == item.id }) { cachedHistory?.items[index] = item }
    }

    /// Keeps original messages shown outside the live feed in sync without adding archived rows to today's conversation.
    public func updatedHistory(_ item: Item) -> Item { historyEdits[item.id] ?? item }

    /// Sends a message with what was pasted or dropped beside it; returns a command's reply, or nil when it became a task.
    @discardableResult
    public func send(_ text: String, attachments: [Attachment] = [], topic: String? = nil) async throws -> String? {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        let last = items.last { topic == nil || ($0.topic == topic && $0.kind == .task) }
        let after = last.flatMap { $0.kind == .task && !$0.isActive ? $0.id : nil } ?? ""
        return try await client.send(text, attachments: attachments, topic: topic, after: after).reply
    }

    public func createTopic(name: String, icon: String, instructions: String) async throws -> Topic {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        let topic = try await client.createTopic(name: name, icon: icon, instructions: instructions)
        if !topics.contains(where: { $0.id == topic.id }) { topics.append(topic) }
        return topic
    }

    public func updateTopic(id: String, name: String, icon: String, instructions: String) async throws -> Topic {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        let topic = try await client.updateTopic(id: id, name: name, icon: icon, instructions: instructions)
        if let idx = topics.firstIndex(where: { $0.id == topic.id }) { topics[idx] = topic }
        return topic
    }

    public func deleteTopic(id: String) async throws {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        try await client.deleteTopic(id: id)
        topics.removeAll { $0.id == id }
    }

    public func refreshPlugins() async {
        guard let client else { return }
        if let list = try? await client.plugins() { plugins = list }
        if let mail = try? await client.mailStatus() { self.mail = mail }
    }

    /// Every 频道 at once, as the phones show the conversation; `nil` is Dou's main thread alone.
    public static let everywhere = "*"

    public func hasMoreHistory(in topic: String?) -> Bool {
        !exhaustedTopics.contains(topic ?? "")
    }

    /// Loads the next older page of archived conversation entries before the earliest loaded item in `topic` (or in all of
    /// them, for `everywhere`).
    @discardableResult
    public func loadOlder(in topic: String?) async -> Int {
        let key = topic ?? ""
        guard let client, !loadingOlder, !exhaustedTopics.contains(key) else { return 0 }
        let everywhere = key == Self.everywhere
        loadingOlder = true
        defer { loadingOlder = false }
        do {
            // Pages the snapshot already holds bring nothing new, so they are passed over until one does.
            while true {
                let page = try await client.history(before: olderCursors[key], topic: everywhere ? nil : key, limit: 30)
                historyDays = page.days
                let existingIds = Set(items.map(\.id))
                let fresh = page.items.filter { !existingIds.contains($0.id) }.map { historyEdits[$0.id] ?? $0 }
                if !fresh.isEmpty {
                    items = (fresh + items).sorted { $0.at < $1.at }
                }
                if let first = page.items.first { olderCursors[key] = first.at }
                if !page.hasMore || page.items.isEmpty { exhaustedTopics.insert(key) }
                if !fresh.isEmpty || exhaustedTopics.contains(key) { return fresh.count }
            }
        } catch {
            return 0
        }
    }

    /// Queries full archived + live conversation history for the dedicated History view.
    public func fetchHistory(
        before: Date? = nil, query: String? = nil, day: String? = nil, topic: String? = nil, limit: Int = 100
    ) async throws -> HistoryPage {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        let page = try await client.history(before: before, query: query, day: day, topic: topic, limit: limit)
        historyDays = page.days
        return page
    }

    public func stop(_ item: Item) async throws {
        guard let task = item.task else { return }
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        _ = try await client.stop(task: task)
    }

    public func retry(_ item: Item) async throws {
        guard let task = item.task else { return }
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        _ = try await client.retry(task: task)
    }

    public func undo(_ item: Item) async throws {
        guard let task = item.task else { return }
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        let session = loop
        if let updated = try await client.undo(task: task), loop == session { applyEdit(updated) }
    }

    /// The result arrives as a schedule event and, for a change, an event line in the conversation.
    public func act(on job: Schedule.Job, _ action: JobAction) async throws {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        try await client.job(job.key, action)
    }
}
