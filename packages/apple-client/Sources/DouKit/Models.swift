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
    /// The web pages the answer cites.
    public var links: [WebLink]
    /// The message this one replies to, on Feishu.
    public var quote: Quote?
    /// Notes the task changed, workspace-relative.
    public var changes: [String]
    /// What became of the changes in git, as the service words it.
    public var commit: String
    public var background: Bool
    /// What the changes did, as event lines, e.g. "已加定时任务 · 每月 5 日 08:00 · …".
    public var events: [String]
    /// Whether the changes can still be undone.
    public var undoable: Bool
    /// How long the last attempt took, in milliseconds.
    public var took: Double?

    /// What the steps did, as "查了 2 处笔记 · 搜了 1 次网页": the model's own web steps (src/model.ts) are named 搜索, 打开 and 查找.
    public var stepCounts: String {
        let notes = steps.count { !["搜索", "打开", "查找", "recall"].contains($0.name) }
        let searches = steps.count { $0.name == "搜索" }, pages = steps.count { $0.name == "打开" }, recalls = steps.count { $0.name == "recall" }
        return [notes > 0 ? "查了 \(notes) 处笔记" : nil, recalls > 0 ? "回想了 \(recalls) 次" : nil,
                searches > 0 ? "搜了 \(searches) 次网页" : nil, pages > 0 ? "看了 \(pages) 个网页" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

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

public struct Quote: Codable, Hashable, Sendable {
    public enum Sender: String, Codable, Sendable { case dou, user }
    public var from: Sender
    public var text: String
    public var images: Int
    /// One line above the message, the way Feishu shows a reply: "回复 Dou：…".
    public var line: String {
        "回复\(from == .dou ? " Dou" : "自己")：" + (images > 0 ? "[\(images) 张图] " : "") + text.replacingOccurrences(of: "\n", with: " ")
    }
}

public struct WebLink: Codable, Hashable, Identifiable, Sendable {
    public var url: String
    public var title: String
    public var id: String { url }
    /// The site, as "raycast.com".
    public var site: String {
        guard let host = URL(string: url)?.host() else { return url }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

public struct Snapshot: Codable, Sendable {
    public var feishu: Bool
    /// The model's name as the provider knows it, e.g. "deepseek-flash".
    public var model: String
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
        /// The latest runs, oldest first.
        public var runs: [Run]
        public var id: String { key }
    }

    public struct Run: Codable, Hashable, Sendable {
        public var at: Date
        /// When it was due; later than `at` means it ran late.
        public var due: Date
        /// A test run asked for from an app.
        public var test: Bool?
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
    /// The scheduled jobs, whole, whenever they may have changed.
    case schedule(Schedule)
}

/// What an app can do to one scheduled job. Its time and text change by asking Dou in the conversation.
public enum JobAction: String, Sendable {
    case pause, resume, delete
    /// Sends it now, marked as a test run.
    case run
}

public struct DouError: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
}
