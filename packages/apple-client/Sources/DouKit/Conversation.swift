import Foundation
import Observation
#if os(iOS)
import UIKit
#else
import CoreGraphics
#endif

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
    /// Counts archived items an undo changed, so a view showing history can ask for it again.
    public private(set) var historyChanges = 0
    /// Persistent topic channels (e.g. Mail), kept current by the stream.
    public private(set) var topics: [Topic] = []
    /// Installed plugins and connected mail accounts, loaded on connect and refreshed on demand.
    public private(set) var plugins: [PluginInfo] = []
    private var mail: MailAccounts?
    public var mailAccounts: [MailAccountInfo] { mail?.accounts ?? [] }
    public var gmailClientConfigured: Bool? { mail?.gmailClientConfigured }
    /// The scheduled jobs, read on connecting and kept current by the stream.
    public private(set) var schedule: Schedule?
    /// What the search page opens on, kept so it is there at once the next time.
    private(set) var recent: Recent?
    /// Whether Dou's Feishu entrance is on, as of the last snapshot.
    public private(set) var feishu = false
    /// The model Dou talks to, e.g. "deepseek-flash".
    public private(set) var model = ""
    /// What Dou has said that Max has not seen on any device; nil until Dou has told.
    public private(set) var unread: Unread?
    /// Whether Max is looking at the end of the conversation, so what Dou says there is seen as it is said.
    @ObservationIgnored var looking = false { didSet { see() } }
    @ObservationIgnored private var returning: Task<Void, Never>?
    /// The message the composer is answering, chosen with 回复 on it.
    public var replying: Replying?
    /// What this device has sent and Dou has not yet taken.
    public private(set) var outgoing: [Outgoing] = []
    public private(set) var connection = Connection.connecting
    public private(set) var client: DouClient?
    /// Every device Dou is reached from, kept current by the stream.
    public private(set) var devices: [Device] = []
    private var account: Account?
    /// Which of them this one is.
    public var device: String? { account?.device }
    /// Keeps the account Dou has just given this device a token of its own in.
    @ObservationIgnored public var enrolled: (Account) throws -> Void = { _ in }
    /// The token this device takes when it is next paired. One that has been removed never comes back.
    private var ownToken = ThisDevice.newToken()
    private var loop: Task<Void, Never>?
    private var imageCache: [String: Data] = [:]
    private var imageTasks: [String: Task<Data?, Never>] = [:]
    private var pushToken: (token: String, env: String)?

    public init() {}

    /// The task Dou is working on in the conversation now.
    public var current: Item? { items.last(where: \.isInConversation) }

    /// The task Dou is working on in a specific topic (or main Dou when nil).
    public func current(in topic: String?) -> Item? {
        items.last { $0.isInConversation && $0.topic == topic }
    }

    public func connect(_ account: Account) {
        // Already under way, unless it is waiting for its next attempt.
        if account == self.account {
            guard case .offline = connection else { return }
        }
        self.account = account
        loop?.cancel()
        client = nil
        connection = .connecting
        shown = Shown.key(account)
        if items.isEmpty, let last = Shown.load(shown) { show(last) }
        loop = Task { [weak self] in
            var account = account
            var wait = Duration.seconds(1)
            while !Task.isCancelled {
                let device = ThisDevice(home: account.device == Device.home)
                do {
                    // Each attempt chooses the way in again: home when it answers, the relay otherwise.
                    let (client, events) = try await DouClient.connect(account)
                    if account.device == nil, let device, let token = self?.ownToken, let own = try await client.enroll(device, token: token) {
                        guard let self, !Task.isCancelled else { return }
                        // One that could not be kept is asked for again the next time; until then the old one serves.
                        if (try? self.enrolled(own)) != nil {
                            account = own
                            self.account = own
                            continue
                        }
                    }
                    // Asked together: through the relay each request is a round trip of half a second or more.
                    async let snapshotReply = client.snapshot()
                    async let scheduleReply = client.schedule()
                    async let pluginsReply = try? client.plugins()
                    async let mailReply = try? client.mailStatus()
                    let (snapshot, schedule, plugins, mail) = try await (snapshotReply, scheduleReply, pluginsReply ?? [], mailReply)
                    guard let self, !Task.isCancelled else { return }
                    self.client = client
                    // The snapshot has every word said so far.
                    self.unshown = []
                    self.items = snapshot.items
                    self.letGoOfTaken()
                    self.exhaustedTopics = []
                    self.olderCursors = [:]
                    self.topics = snapshot.topics
                    self.plugins = plugins
                    self.mail = mail
                    self.schedule = schedule
                    self.feishu = snapshot.feishu
                    self.model = snapshot.model
                    self.connection = .online
                    self.unread = snapshot.unread
                    self.devices = snapshot.devices
                    if let device, account.device != nil { Task { try? await client.introduce(device) } }
                    self.see()
                    self.remember()
                    if let push = self.pushToken {
                        Task { try? await client.registerPush(token: push.token, env: push.env) }
                    }
                    wait = .seconds(1)
                    for try await event in events { self.apply(event) }
                    self.connection = .offline("连接断了。")
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    if (error as? DouError)?.unpaired == true {
                        self.client = nil
                        self.account = nil
                        self.ownToken = ThisDevice.newToken()
                        self.devices = []
                        self.connection = .unpaired
                        Shown.forget(self.shown)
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
        if let account, let device = account.device, device != Device.home {
            // Over a connection of its own, since this one ends here. Should it not get through, Dou goes on listing this device.
            Task {
                guard let (client, events) = try? await DouClient.connect(account) else { return }
                try? await client.remove(device: device)
                withExtendedLifetime(events) {}
            }
        }
        loop?.cancel()
        loop = nil
        account = nil
        ownToken = ThisDevice.newToken()
        devices = []
        client = nil
        // Called when the account is let go, so its words are not kept on this device.
        saving?.cancel()
        Shown.forget(shown)
        shown = nil
        replying = nil
        unread = nil
        recent = nil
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
        if case .text(let task, let text) = event {
            unshown.append((task, text))
            showing = showing ?? Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                self?.showUnshown()
            }
            return
        }
        // Before anything else, in the order said: an item that follows carries the words so far.
        showUnshown()
        switch event {
        case .item(let item):
            let previous = items.first { $0.id == item.id }
            if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item } else { items.append(item) }
            letGoOfTaken()
            haptic(from: previous, to: item)
        case .historyItem(let item):
            // Only replaced where already loaded: an archived row does not belong at the end of today's conversation.
            if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
            historyChanges += 1
        case .remove(let id):
            items.removeAll { $0.id == id }
        case .text:
            break
        case .schedule(let schedule):
            self.schedule = schedule
        case .topics(let topics):
            self.topics = topics
        case .devices(let devices):
            self.devices = devices
        case .unread(let unread):
            self.unread = unread
            see()
        }
        rememberSoon()
    }

    #if os(macOS)
    /// Whether a hand was on this Mac in the last minute.
    public static var attended: Bool {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!) < 60
    }
    #endif

    /// Tells Dou that what it has said is seen, when it is.
    private func see() {
        guard looking, connection == .online, let client, let seen = unread, seen.count > 0 else { return }
        #if os(macOS)
        // Dou can be left in front with nobody there, on the Mac mini for days: seen once a hand is on the Mac again.
        guard Self.attended else {
            returning?.cancel()
            returning = Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { self?.see() }
            }
            return
        }
        #endif
        unread?.count = 0
        Task {
            do { try await client.read(seen) }
            catch { if unread?.at == seen.at { unread = seen } }
        }
    }

    /// Shows the words streamed since the last time, all in one change.
    private func showUnshown() {
        showing?.cancel()
        showing = nil
        guard !unshown.isEmpty else { return }
        for (task, text) in unshown {
            if let index = items.lastIndex(where: { $0.task == task }) { items[index].text += text }
        }
        unshown = []
        rememberSoon()
    }

    private func rememberSoon() {
        // A reply streams as many pieces; what it came to is kept once it has been still for a moment.
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.remember() }
        }
    }

    /// The conversation as it was last shown, so the app opens on it while it connects rather than on a blank page.
    private struct Shown: Codable, Sendable {
        var items: [Item], topics: [Topic], schedule: Schedule?, feishu: Bool, model: String

        /// One file per Dou, so pairing another one never opens on the first one's words.
        static func key(_ account: Account) -> URL {
            let name = account.relay?.id ?? account.address?.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "dou"
            // The Mac app has no sandbox of its own, so its caches go in a folder named for it.
            return URL.cachesDirectory.appending(path: Bundle.main.bundleIdentifier ?? "Dou").appending(path: "conversation-\(name).json")
        }

        static func load(_ file: URL?) -> Shown? {
            guard let file, let data = try? Data(contentsOf: file) else { return nil }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .millisecondsSince1970
            return try? decoder.decode(Shown.self, from: data)
        }

        static func forget(_ file: URL?) {
            if let file { try? FileManager.default.removeItem(at: file) }
        }
    }

    private var shown: URL?
    private var saving: Task<Void, Never>?
    /// Words streamed and not shown yet. A model sends two or three characters at a time, dozens of times a second, and
    /// each change lays the whole conversation out again: shown one by one they held a core for as long as a reply streamed
    /// (2026-12-15), so they are shown together ten times a second.
    @ObservationIgnored private var unshown: [(task: Int, text: String)] = []
    @ObservationIgnored private var showing: Task<Void, Never>?

    private func show(_ last: Shown) {
        items = last.items
        topics = last.topics
        schedule = last.schedule
        feishu = last.feishu
        model = last.model
    }

    private func remember() {
        guard let shown, connection == .online else { return }
        let last = Shown(items: items, topics: topics, schedule: schedule, feishu: feishu, model: model)
        Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            try? FileManager.default.createDirectory(at: shown.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? encoder.encode(last).write(to: shown, options: .atomic)
        }
    }

    /// Sends a message with what was pasted or dropped beside it; returns a command's reply, or nil when it became a task.
    /// The message being answered goes with it and is let go once it has gone. Until Dou takes the message it is shown as
    /// said, faded: eight photos over a slow uplink took a minute, and with the composer emptied and nothing in the
    /// conversation, the message looked lost (2026-12-15). It stays until its task's item is here, not only until the send
    /// answers: the answer and the item come by different ways, the answer often first, and the message vanished for a
    /// moment before it stood again (2026-12-17).
    @discardableResult
    public func send(_ text: String, attachments: [Attachment] = [], topic: String? = nil) async throws -> String? {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        let quote = replying
        let message = Outgoing(text: text, attachments: attachments, quote: quote?.quote)
        outgoing.append(message)
        let sent: (task: Int?, reply: String?)
        do {
            sent = try await client.send(text, attachments: attachments, topic: topic, quote: quote)
        } catch {
            outgoing.removeAll { $0.id == message.id }
            throw error as? DouError ?? DouError(message: "连接断了，没发出去。")
        }
        if replying == quote { replying = nil }
        if let index = outgoing.firstIndex(where: { $0.id == message.id }) {
            if let task = sent.task { outgoing[index].task = task } else { outgoing.remove(at: index) }
        }
        letGoOfTaken()
        return sent.reply
    }

    /// Lets go of sent messages whose items are now in the conversation, in the same change that shows them.
    private func letGoOfTaken() {
        outgoing.removeAll { message in message.task.map { task in items.contains { $0.task == task } } ?? false }
    }

    public func registerPush(token: String, env: String) {
        pushToken = (token, env)
        guard let client else { return }
        Task { try? await client.registerPush(token: token, env: env) }
    }

    public func transcribe(audio: Data) async throws -> String {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        return try await client.transcribe(audio: audio)
    }

    private func haptic(from previous: Item?, to current: Item) {
        #if os(iOS)
        guard current.kind == .task else { return }
        if previous?.asking == nil && current.asking != nil {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        } else if previous?.status != .unfinished && current.status == .unfinished {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        } else if previous?.status == .running && current.status == .done {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        #endif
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
                let existingIds = Set(items.map(\.id))
                let fresh = page.items.filter { !existingIds.contains($0.id) }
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
        return try await client.history(before: before, query: query, day: day, topic: topic, limit: limit)
    }

    public func stop(_ item: Item) async throws {
        guard let task = item.task else { return }
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        _ = try await client.stop(task: task)
    }

    public func answer(_ item: Item, _ text: String) async throws {
        guard let task = item.task else { return }
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        guard try await client.answer(task: task, text) else { throw DouError(message: "这件事已经不在等你回答了。") }
    }

    public func retry(_ item: Item) async throws {
        guard let task = item.task else { return }
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        _ = try await client.retry(task: task)
    }

    public func undo(_ item: Item) async throws {
        guard let task = item.task else { return }
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        try await client.undo(task: task)
    }

    /// The result arrives as a schedule event.
    func tick(_ job: Schedule.Job, due: Date, done: Bool) async throws {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        try await client.tick(job.key, due: due, done: done)
    }

    /// Max has taken this device in hand, or put it away.
    @discardableResult public func hold(_ held: Bool) -> Task<Void, Never> {
        Task { try? await client?.hold(held) }
    }

    /// The result arrives as a devices event.
    func remove(_ device: Device) async throws {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        try await client.remove(device: device.id)
    }

    func pairingLink() async throws -> String? {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        return try await client.pairingLink()
    }

    /// A Dou from before it listed them has none to show.
    func refreshRecent() async {
        if let latest = try? await client?.recent() { recent = latest }
    }

    /// The result arrives as a schedule event and, for a change, an event line in the conversation.
    public func act(on job: Schedule.Job, _ action: JobAction) async throws {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        try await client.job(job.key, action)
    }
}
