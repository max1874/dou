import Foundation

public extension Schedule {
    /// A reminder at its place on the list of what comes next.
    struct Row: Identifiable, Sendable {
        public let job: Job
        public let due: Date
        public let done: Bool
        /// The hour it is still to come at. A day that is only marked has none, and neither has one whose hour is over.
        public let time: String
        public var id: Schedule.Job.ID { job.id }
    }

    struct Day: Identifiable, Sendable {
        /// The Beijing day, YYYY-MM-DD.
        public let id: String
        /// 今天, 明天, 周六, 1 月 8 日.
        public let name: String
        public let rows: [Row]
    }

    /// The schedule as Max sees it: what comes next by day, what Dou keeps an eye on, latest news first, and what is paused.
    struct Things: Sendable {
        public let days: [Day]
        public let watched: [Job]
        public let paused: [Job]

        public init(_ jobs: [Job], now: Date = .now) {
            let rows = jobs.filter { $0.reminds && !$0.paused }.compactMap { job -> Row? in
                // A Dou from before Max could tick says only when it comes next.
                guard let at = job.stands ?? job.next.map({ Standing(due: $0, done: false) }) else { return nil }
                let hour = at.due.clock
                return Row(job: job, due: at.due, done: at.done, time: hour == "00:00" || at.due < now ? "" : hour)
            }
            days = Dictionary(grouping: rows) { $0.due.beijingDay }.sorted { $0.key < $1.key }.map { day, rows in
                Day(id: day, name: rows[0].due.dayName, rows: rows.sorted { ($0.due, $0.job.line) < ($1.due, $1.job.line) })
            }
            watched = jobs.filter { !$0.reminds && !$0.paused }.sorted { ($0.lookedAt ?? .distantPast) > ($1.lookedAt ?? .distantPast) }
            paused = jobs.filter(\.paused)
        }
    }
}

public extension Schedule.Job {
    /// Whether the job says its text to Max, rather than being Dou's to do or to watch.
    var reminds: Bool { action == "发" }

    /// Whether the job sends its text as a reminder, rather than giving it to Dou to do.
    var sends: Bool { action != "做" }

    /// Whether the job looks at something every so often and speaks only when it has changed.
    var watches: Bool { action == "看" }

    /// When a job of Dou's last had something to show for itself.
    var lookedAt: Date? { found?.at ?? fired }

    /// The hour it comes at: as written, or of its next time for one that comes every few minutes, whose only written hour is
    /// when it ends.
    var time: String {
        guard !watches, let written = when.matches(of: /(\d{1,2})[:：](\d{2})/).last else { return next?.clock ?? "" }
        return String(repeating: "0", count: 2 - written.1.count) + written.1 + ":" + written.2
    }

    /// How often it comes, without the hour: "每天", "12 月 4 日 周五".
    var rule: String {
        var rule = shown.when.replacing("\u{00a0}", with: " ")
        if !watches, let clock = rule.range(of: time) { rule.removeSubrange(clock) }
        rule.replace(" ，", with: "，")
        return rule.trimmingCharacters(in: .whitespaces)
    }
}
