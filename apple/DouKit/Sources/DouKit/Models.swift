import Foundation

/// One entry of Dou's conversation: a message Dou works on, or a scheduled message it sent (docs/apps.md).
public struct Item: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case task, notice }
    public enum Entrance: String, Codable, Sendable { case app, feishu, terminal, schedule }
    public enum Status: String, Codable, Sendable {
        case queued = "排队中", running = "进行中", done = "已完成", stopped = "已停止", unfinished = "未完成"
    }

    public var id: String
    /// The task number, or nil for a notice.
    public var task: Int?
    public var kind: Kind
    public var entrance: Entrance
    public var at: Date
    /// What was asked; empty for a notice.
    public var prompt: String
    public var status: Status
    /// The reply so far, or the reason it did not finish.
    public var text: String
    public var steps: [Step]
    public var citations: [Citation]
    /// Notes the task changed, workspace-relative.
    public var changes: [String]
    /// What became of the changes in git, as the service words it.
    public var commit: String
    public var background: Bool

    /// The task Dou is working on in the conversation now; the composer can stop it or send it to the background.
    public var isInConversation: Bool { status == .running && !background }
    public var isActive: Bool { status == .running || status == .queued }
}

public struct Step: Codable, Hashable, Sendable {
    public var name: String
    public var subject: String
}

public struct Citation: Codable, Hashable, Identifiable, Sendable {
    public var path: String
    public var line: Int
    public var quote: String
    public var id: String { "\(path):\(line)" }
}

public struct Snapshot: Codable, Sendable {
    public var feishu: Bool
    public var items: [Item]
}

public struct Schedule: Codable, Sendable {
    /// Whether this Dou sends the jobs (its Feishu entrance is on).
    public var sends: Bool
    /// Lines of the note the program cannot read, which will never be sent.
    public var errors: [String]
    public var jobs: [Job]

    public struct Job: Codable, Hashable, Identifiable, Sendable {
        public var key: String
        /// The job's line in 定时任务.md.
        public var line: Int
        /// The time as written, e.g. "每月 5 日 08:00".
        public var when: String
        /// "发" sends the text as written; "做" gives it to Dou as a message.
        public var action: String
        public var text: String
        public var paused: Bool
        public var next: Date?
        public var fired: Date?
        public var id: String { key }
    }
}

public struct Note: Codable, Hashable, Sendable {
    public var path: String
    public var text: String
}

/// A change in the conversation, as the service streams it.
public enum Event: Sendable {
    /// One item, whole.
    case item(Item)
    /// The next piece of a reply being written.
    case text(task: Int, text: String)
}

public struct DouError: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
}
