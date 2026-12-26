import Foundation

/// One entry of Dou's conversation: a message Dou works on, or a scheduled message it sent (docs/apps.md).
public struct Item: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case task, notice }
    public enum Entrance: String, Codable, Sendable {
        case app, feishu, terminal, schedule, unknown

        /// A place named beside the time in the conversation.
        public var place: String? {
            switch self {
            case .feishu: "飞书"
            case .terminal: "终端"
            case .app, .schedule, .unknown: nil
            }
        }
    }
    public enum Status: String, Codable, Sendable {
        case queued = "排队中", running = "进行中", done = "已完成", stopped = "已停止", unfinished = "未完成"
    }

    public var id: String
    /// The task number, or nil for a notice.
    public var task: Int?
    public var kind: Kind
    public var entrance: Entrance
    /// Persistent topic id (e.g. "mail"); nil means the main Dou thread.
    public var topic: String?
    public var at: Date
    /// What was asked; empty for a notice.
    public var prompt: String
    /// What Max typed, when the prompt is only the service's stand-in for attachments ("（发了 2 张图）"); empty when he typed nothing.
    private var caption: String?
    public var status: Status
    /// The reply so far, or the reason it did not finish.
    public var text: String
    /// Whether `text` is exact tool output, such as a mail draft, to show as written rather than as Markdown.
    public var verbatim: Bool
    public var steps: [Step]
    public var citations: [Citation]
    /// The web pages the answer cites.
    public var links: [WebLink]
    /// The message this one replies to, from Feishu or an app.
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
    /// Why it stopped unfinished, apart from what it had written; nil from a core that still put the reason in `text`.
    public var failure: String?
    /// Why a running task is waiting instead of working (model service unreachable); nil during normal work.
    public var waiting: String?
    /// Whether sending the same words again is safe: the core says so only when nothing was changed or sent yet.
    public var retryable: Bool
    /// How long the last attempt took, in milliseconds.
    public var took: Double?
    /// When it ended; older tasks have only how long their last attempt took.
    public var endedAt: Date?
    /// Image filenames stored on the service; quoted images lead the array (docs/apps.md).
    public var images: [String] = []
    /// The files sent with the message.
    public var files: [SentFile] = []
    /// What Dou and Max said about it while it ran in the background.
    public var thread: [ThreadEntry] = []

    /// What Max said, which the bubble shows beside the pictures and files themselves.
    public var words: String { caption ?? prompt }
    /// Them in one line, or what came without any: "（发了 1 张图）".
    var headline: String { words.isEmpty ? prompt : words }

    /// Images attached directly to this message (excluding images carried by a quoted Feishu message).
    public var ownImages: [String] {
        let quoted = min(quote?.images ?? 0, images.count)
        return Array(images.dropFirst(quoted))
    }

    enum CodingKeys: String, CodingKey {
        case id, task, kind, entrance, topic, at, prompt, status, text, failure, waiting, verbatim, steps, citations, links, quote, changes, commit, background, events, undoable, retryable, took, endedAt, images, files, thread
        case caption = "words"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        task = try c.decodeIfPresent(Int.self, forKey: .task)
        kind = try c.decode(Kind.self, forKey: .kind)
        // Null for exchanges remembered before they recorded their entrance.
        entrance = try c.decodeIfPresent(Entrance.self, forKey: .entrance) ?? .unknown
        topic = try c.decodeIfPresent(String.self, forKey: .topic)
        at = try c.decode(Date.self, forKey: .at)
        prompt = try c.decode(String.self, forKey: .prompt)
        caption = try c.decodeIfPresent(String.self, forKey: .caption)
        status = try c.decode(Status.self, forKey: .status)
        text = try c.decode(String.self, forKey: .text)
        verbatim = try c.decode(Bool.self, forKey: .verbatim)
        steps = try c.decodeIfPresent([Step].self, forKey: .steps) ?? []
        citations = try c.decodeIfPresent([Citation].self, forKey: .citations) ?? []
        links = try c.decodeIfPresent([WebLink].self, forKey: .links) ?? []
        quote = try c.decodeIfPresent(Quote.self, forKey: .quote)
        changes = try c.decodeIfPresent([String].self, forKey: .changes) ?? []
        commit = try c.decodeIfPresent(String.self, forKey: .commit) ?? ""
        background = try c.decodeIfPresent(Bool.self, forKey: .background) ?? false
        events = try c.decodeIfPresent([String].self, forKey: .events) ?? []
        undoable = try c.decodeIfPresent(Bool.self, forKey: .undoable) ?? false
        retryable = try c.decodeIfPresent(Bool.self, forKey: .retryable) ?? false
        failure = try c.decodeIfPresent(String.self, forKey: .failure)
        waiting = try c.decodeIfPresent(String.self, forKey: .waiting)
        took = try c.decodeIfPresent(Double.self, forKey: .took)
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        images = try c.decodeIfPresent([String].self, forKey: .images) ?? []
        files = try c.decodeIfPresent([SentFile].self, forKey: .files) ?? []
        thread = try c.decodeIfPresent([ThreadEntry].self, forKey: .thread) ?? []
    }

    /// Something Max said and Dou answers, rather than something Dou says by himself.
    var isExchange: Bool { kind == .task && entrance != .schedule }

    /// Gone to the background: from here on it is a thread, and what it says comes later in the conversation.
    public var threaded: Bool { background && task != nil }

    /// The question Dou is waiting on Max to answer, if he is.
    public var asking: ThreadEntry? {
        guard status == .running, let last = thread.last, last.from == .dou, last.said != true else { return nil }
        return last
    }

    /// When a background task ended, so its outcome takes its place in the conversation then.
    public var ended: Date? {
        guard background, !isActive else { return nil }
        return endedAt ?? at.addingTimeInterval((took ?? 0) / 1000)
    }

    /// The notes to list under an answer: a schedule change is already told by its events.
    public var listedChanges: [String] { events.isEmpty ? changes : changes.filter { $0 != "定时任务.md" } }

    /// What the steps did, as "查了 2 处笔记 · 查了 1 次邮件 · 搜了 1 次网页".
    public var stepCounts: String {
        let notes: Set<String> = ["read", "locate", "find", "grep", "cite", "write", "edit"]
        func count(_ test: (Step) -> Bool) -> Int { steps.count(where: test) }
        let mail = count { $0.name.hasPrefix("mail.") }
        let plugins = count { $0.name.contains(".") } - mail
        return [
            (count { notes.contains($0.name) }, "查了 %d 处笔记"), (count { $0.name == "recall" }, "回想了 %d 次"),
            (mail, "查了 %d 次邮件"), (plugins, "用了 %d 次插件"),
            (count { $0.name == "skill" }, "读了 %d 个技能"), (count { $0.name == "exec" }, "运行了 %d 次命令"),
            (count { $0.name == "delegate" }, "委派了 %d 次"),
            (count { $0.name == "搜索" }, "搜了 %d 次网页"), (count { $0.name == "打开" }, "看了 %d 个网页"),
        ]
        .compactMap { $0.0 > 0 ? String(format: $0.1, $0.0) : nil }
        .joined(separator: " · ")
    }

    /// The fold above a reply: "查了 3 处笔记 · 13.7 秒".
    public var stepsLine: String {
        stepCounts + (took.map { " · " + ($0 / 1000).formatted(.number.precision(.fractionLength(1))) + " 秒" } ?? "")
    }

    /// The task Dou is working on in the conversation now; the composer can stop it or send it to the background.
    public var isInConversation: Bool { status == .running && !background }
    /// Whether Max said something in its thread, which the conversation does not repeat.
    var answeredInThread: Bool { thread.contains { $0.from == .max } }

    public var isActive: Bool { status == .running || status == .queued }

    /// Whether Max ran this scheduled task by hand; before 2026-12-04 such a run was called 试跑.
    public var isScheduledTest: Bool { entrance == .schedule && (prompt.hasPrefix("定时任务手动运行") || prompt.hasPrefix("定时任务试跑")) }

    /// The scheduled instruction without its `"定时任务到点了（…）："` wrapper.
    public var scheduleInstruction: String {
        guard entrance == .schedule else { return prompt }
        if let range = prompt.range(of: "）：") ?? prompt.range(of: "：") ?? prompt.range(of: ":") {
            return String(prompt[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return prompt
    }
}

/// One thing said about a background task: Dou asking or telling, Max answering, in its thread or in the conversation.
public struct ThreadEntry: Codable, Hashable, Sendable {
    public enum Speaker: String, Codable, Sendable { case dou, max }

    public var at: Date
    public var from: Speaker
    public var text: String
    /// How many of the task's steps came before it.
    public var after: Int
    /// Dou told Max something, such as a link to sign in with, and went on working: nothing waits for an answer.
    public var said: Bool?
}

public struct Step: Codable, Hashable, Sendable {
    public var name: String
    public var subject: String

    /// Compact display subject: strips scheme, `www.` and query parameters from URLs so tool timelines stay scannable.
    public var displaySubject: String {
        guard subject.hasPrefix("http://") || subject.hasPrefix("https://"),
              let url = URL(string: subject),
              let host = url.host()
        else { return subject }
        let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.isEmpty { return cleanHost }
        let combined = "\(cleanHost)/\(path)"
        return combined.count > 44 ? String(combined.prefix(43)) + "…" : combined
    }

    /// SF Symbol name representing the tool action for the activity timeline.
    public var symbolName: String {
        switch name {
        case "搜索", "grep", "locate", "find", "查找": "magnifyingglass"
        case "打开": "globe"
        case "read", "cite": "doc.text"
        case "write", "edit": "pencil"
        case "recall": "clock.arrow.circlepath"
        case "skill": "book.closed"
        case "exec": "terminal"
        case "delegate": "arrow.triangle.branch"
        case "stop": "stop.circle"
        case "answer": "arrowshape.turn.up.right"
        default: name.hasPrefix("mail.") ? "envelope" : "sparkles"
        }
    }

    /// The step as one line, in words: the tool's verb, then what it worked on ("读 投资.md", "查邮件 收件箱").
    public var line: String {
        let verb = Self.verbs[name] ?? (name.hasPrefix("mail.") ? Self.mailVerbs[String(name.dropFirst(5))] ?? "查邮件" : "用插件")
        let target = displaySubject
        return target.isEmpty ? verb : "\(verb) \(target)"
    }

    private static let verbs = [
        "read": "读", "locate": "找笔记", "find": "找笔记", "grep": "搜笔记", "cite": "引用", "write": "写", "edit": "改",
        "recall": "回想", "skill": "技能", "exec": "运行", "delegate": "委派", "stop": "停止", "answer": "转告",
        "搜索": "搜网页", "打开": "看网页", "查找": "在网页里找",
    ]
    private static let mailVerbs = [
        "accounts": "看邮箱", "drafts": "看草稿", "list": "看邮件", "search": "搜邮件", "read": "读邮件",
        "draft-reply": "起草回复", "draft-new": "起草邮件", "update-draft": "改草稿", "send-draft": "发邮件",
    ]
}

public struct Citation: Codable, Hashable, Identifiable, Sendable {
    public var path: String
    public var line: Int
    public var quote: String
    public var source: String?
    public var id: String { "\(path):\(line):\(quote)" }
}

public struct Quote: Codable, Hashable, Sendable {
    public enum Sender: String, Codable, Sendable { case dou, user }
    public var from: Sender
    public var text: String
    public var images: Int
    /// For an answer of Dou's, what Max had said that it answered; `images` are then that message's pictures.
    public var to: String?
    /// One line above the message, the way Feishu shows a reply: "回复 Dou：…".
    public var line: String {
        "回复\(from == .dou ? " Dou" : "自己")：" + (images > 0 && to == nil ? "[\(images) 张图] " : "") + Markdown.inlinePlain(text)
    }
}

/// A message Max is answering from the composer. Dou is sent only which one it is, the item's ID and whose words there, and
/// looks it up in what it keeps, as an IM app finds a message by its ID (2026-12-13 Max: "应该像 im 程序一样，每个消息有 id",
/// after a copy of a bare 好 was read as another 好). The words and pictures are for the bar above the field.
public struct Replying: Encodable, Hashable, Sendable {
    public var id: String
    public var from: Quote.Sender
    public var text: String
    public var images: [String]

    public init(id: String, from: Quote.Sender, text: String, images: [String] = []) {
        (self.id, self.from, self.text, self.images) = (id, from, text, images)
    }

    public var quote: Quote { Quote(from: from, text: text, images: images.count) }

    enum CodingKeys: String, CodingKey { case id, from }
}

public extension Item {
    /// Max's message, to answer.
    var asked: Replying { Replying(id: id, from: .user, text: words, images: ownImages) }
    /// Dou's answer, to answer.
    var answered: Replying { Replying(id: id, from: .dou, text: text) }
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

/// A persistent topic channel on Dou (e.g. Mail), sharing Dou's memory and workspace with its own conversation feed.
public struct Topic: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var icon: String
    public var instructions: String
    public var createdAt: Date?

    public init(id: String, name: String, icon: String = "folder", instructions: String = "", createdAt: Date? = nil) {
        self.id = id
        self.name = name
        self.icon = icon
        self.instructions = instructions
        self.createdAt = createdAt
    }
}

/// Summary of an installed Dou plugin from `GET /v1/plugins`.
public struct PluginInfo: Codable, Hashable, Identifiable, Sendable {
    public struct Action: Codable, Hashable, Identifiable, Sendable {
        public var name: String
        public var usage: String
        public var description: String
        public var readonly: Bool
        public var id: String { name }
    }

    public var name: String
    /// What Max calls it, e.g. 邮件; a service from before titles has none.
    public var title: String?
    public var description: String
    public var enabled: Bool
    public var status: String
    public var error: String?
    public var actions: [Action]
    public var id: String { name }
}

/// One mailbox configured in the `mail` plugin (`GET /v1/plugins/mail/accounts`).
public struct MailAccountInfo: Codable, Hashable, Identifiable, Sendable {
    public var alias: String
    public var email: String
    public var provider: String
    public var authorized: Bool
    public var id: String { alias }
}

struct MailAccounts: Decodable, Sendable {
    let accounts: [MailAccountInfo]
    let gmailClientConfigured: Bool?
}

/// How many things Dou has said that Max has not seen in any app, and when the last of them was said, in the service's own
/// milliseconds: it is sent back as it came to say they are seen.
public struct Unread: Codable, Hashable, Sendable {
    public var count: Int
    public var at: Double
}

public struct Snapshot: Codable, Sendable {
    public var feishu: Bool
    /// The model's name as the provider knows it, e.g. "deepseek-flash".
    public var model: String
    public var topics: [Topic]
    /// Nil from a Dou that does not count it yet.
    public var unread: Unread?
    public var devices: [Device]
    public var items: [Item]

    enum CodingKeys: String, CodingKey { case feishu, model, topics, unread, devices, items }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        feishu = try c.decode(Bool.self, forKey: .feishu)
        model = try c.decode(String.self, forKey: .model)
        topics = try c.decodeIfPresent([Topic].self, forKey: .topics) ?? []
        unread = try c.decodeIfPresent(Unread.self, forKey: .unread)
        devices = try c.decodeIfPresent([Device].self, forKey: .devices) ?? []
        items = try c.decode([Item].self, forKey: .items)
    }
}

/// Paginated or searched conversation history from `GET /v1/history`.
public struct HistoryPage: Codable, Sendable {
    public var items: [Item]
    public var hasMore: Bool
    public var days: [String]
    public var total: Int

    public init(items: [Item] = [], hasMore: Bool = false, days: [String] = [], total: Int = 0) {
        self.items = items
        self.hasMore = hasMore
        self.days = days
        self.total = total
    }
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
        /// "发" sends the text as written; "做" gives it to Dou as a message; "看" runs a script and tells Max what is new.
        public var action: String
        /// What lists call the job, when it has been given a name.
        public var name: String?
        /// Its name, or the first line of its text, as it reads at the time it stands at; nil from an older Dou.
        private var heading: String?
        /// The emoji its name begins with: a reminder that has one marks a day, one without is something for Max to do.
        public var emoji: String?
        public var text: String
        public var paused: Bool
        /// The job as Max reads it, worded by the Core.
        public var shown: Shown
        public var next: Date?
        public var fired: Date?
        /// The latest runs, oldest first.
        public var runs: [Run]
        /// Where a reminder stands on the list of what comes next; nil when it is paused or over.
        public var stands: Standing?
        /// How things stood when a job of Dou's last looked, in one line.
        public var found: Finding?
        public var id: String { key }

        /// The job in one line: its name, or without one the first line of its text.
        public var title: String { heading ?? name ?? Markdown.plainSummary(shown.text) }

        enum CodingKeys: String, CodingKey {
            case key, line, when, action, name, emoji, text, paused, shown, next, fired, runs, stands, found
            case heading = "title"
        }
    }

    public struct Standing: Codable, Hashable, Sendable {
        public var due: Date
        /// Ticked off by Max, today.
        public var done: Bool
    }

    public struct Finding: Codable, Hashable, Sendable {
        public var at: Date
        public var text: String
    }

    public struct Shown: Codable, Hashable, Sendable {
        /// "2024 年 3 月 16 日起每 100 天 00:00", "12 月 4 日 周五 22:00"; a time written in words already, as written.
        public var when: String
        /// The text as the next message will say it: "已经 1000 天" where the note has "已经 {天数} 天". Of a 看 job, what it last
        /// told Max, empty before it has.
        public var text: String
    }

    public struct Run: Codable, Hashable, Sendable {
        public var at: Date
        /// When it was due; later than `at` means it ran late.
        public var due: Date
        /// A test run asked for from an app.
        public var test: Bool?
        /// What a look of a 看 job came to: "told", "same" or "failed".
        public var result: String?
    }
}

/// One run of a job, with what it said in the conversation; empty when it said nothing.
struct JobRun: Decodable, Hashable, Sendable {
    var at: Date
    var due: Date
    var test: Bool?
    var result: String?
    var said: String
}

/// A note a search found, at the first line that says it.
struct FoundNote: Decodable, Hashable, Sendable {
    var path: String
    var line: Int?
}

/// What Dou last wrote down, and the last pictures Max sent, newest first.
struct Recent: Decodable, Hashable, Sendable {
    struct Written: Decodable, Hashable, Sendable {
        var path: String
        var line: Int
        var title: String
        var text: String
        var at: Date
    }

    var notes: [Written]
    var images: [String]
}

public struct Note: Codable, Hashable, Sendable {
    public var unavailable: String?
    public var path: String
    public var text: String
}

/// A change in the conversation, as the service streams it.
public enum Event: Sendable {
    /// One item, whole.
    case item(Item)
    /// An archived item changed in place.
    case historyItem(Item)
    /// One item that should leave the feed (e.g. a silent NO_ALERT scheduled monitor).
    case remove(id: String)
    /// The next piece of a reply being written.
    case text(task: Int, text: String)
    /// The scheduled jobs, whole, whenever they may have changed.
    case schedule(Schedule)
    /// The topic list, whole, whenever a topic was created, edited or removed.
    case topics([Topic])
    /// What Max has not seen, whenever it changes, on this device or another.
    case unread(Unread)
    /// The devices, whole, whenever one comes, goes or is taken in hand.
    case devices([Device])
}

/// What an app can do to one scheduled job. Its time and text change by asking Dou in the conversation.
public enum JobAction: String, Sendable {
    case pause, resume, delete
    /// Sends it now, marked as a test run.
    case run
}

public struct DouError: LocalizedError, Sendable {
    public let message: String
    /// Dou no longer knows this device: trying again cannot help, only pairing again can.
    public var unpaired = false
    var status: Int?
    public var errorDescription: String? { message }
}

public extension DouError {
    init(message: String) { self.init(message: message, unpaired: false, status: nil) }
}
