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
    }

    public private(set) var items: [Item] = []
    /// The scheduled jobs, read on connecting and kept current by the stream.
    public private(set) var schedule: Schedule?
    /// Whether Dou's Feishu entrance is on, as of the last snapshot.
    public private(set) var feishu = false
    /// The model Dou talks to, e.g. "deepseek-flash".
    public private(set) var model = ""
    public private(set) var connection = Connection.connecting
    public private(set) var client: DouClient?
    private var loop: Task<Void, Never>?

    public init() {}

    /// The task Dou is working on in the conversation now.
    public var current: Item? { items.last(where: \.isInConversation) }

    public func connect(_ account: Account) {
        loop?.cancel()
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
                    guard let self, !Task.isCancelled else { return }
                    self.client = client
                    self.items = snapshot.items
                    self.schedule = schedule
                    self.feishu = snapshot.feishu
                    self.model = snapshot.model
                    self.connection = .online
                    wait = .seconds(1)
                    for try await event in events { self.apply(event) }
                    self.connection = .offline("连接断了。")
                } catch {
                    guard let self, !Task.isCancelled else { return }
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
        connection = .connecting
    }

    private func apply(_ event: Event) {
        switch event {
        case .item(let item):
            if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item } else { items.append(item) }
        case .text(let task, let text):
            if let index = items.lastIndex(where: { $0.task == task }) { items[index].text += text }
        case .schedule(let schedule):
            self.schedule = schedule
        }
    }

    /// Sends a message; returns a command's reply, or nil when the message became a task.
    @discardableResult
    public func send(_ text: String) async throws -> String? {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        return try await client.send(text).reply
    }

    public func stop(_ item: Item) async throws {
        guard let client, let task = item.task else { return }
        _ = try await client.stop(task: task)
    }

    public func undo(_ item: Item) async throws {
        guard let client, let task = item.task else { return }
        try await client.undo(task: task)
    }

    /// The result arrives as a schedule event and, for a change, an event line in the conversation.
    public func act(on job: Schedule.Job, _ action: JobAction) async throws {
        guard let client else { throw DouError(message: "还没连上 Dou。") }
        try await client.job(job.key, action)
    }

    /// Returns false when the background already holds as much as it can.
    public func background(_ item: Item) async throws -> Bool {
        guard let client, let task = item.task else { return false }
        return try await client.background(task: task)
    }
}
