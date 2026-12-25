import Foundation

public extension Schedule {
    /// A job's place on the page of what comes when.
    struct Row: Identifiable, Sendable {
        public let job: Job
        /// The hour today or tomorrow, the day further off.
        public let time: String
        public var id: String { job.id + time }
    }

    /// Everything on Dou's schedule as days: what already went out today, what still comes, tomorrow, later, and what is paused.
    struct Timetable: Sendable {
        public var past: [Row] = [], today: [Row] = [], tomorrow: [Row] = [], later: [Row] = [], paused: [Row] = []

        public init(_ jobs: [Job], now: Date = .now) {
            let day = now.beijingDay, next = now.addingTimeInterval(86_400).beijingDay
            past = jobs.filter { !$0.watches }
                .flatMap { job in job.runs.filter { $0.at.beijingDay == day && $0.test != true }.map { (job, $0.due) } }
                .sorted { $0.1 < $1.1 }
                .map { Row(job: $0.0, time: $0.1.clock) }
            for job in jobs.sorted(by: { ($0.next ?? .distantFuture) < ($1.next ?? .distantFuture) }) {
                if job.paused { paused.append(Row(job: job, time: job.time)); continue }
                guard let at = job.next else { later.append(Row(job: job, time: "")); continue }
                switch at.beijingDay {
                case day: today.append(Row(job: job, time: at.clock))
                case next: tomorrow.append(Row(job: job, time: at.clock))
                default: later.append(Row(job: job, time: at.dayName))
                }
            }
        }
    }
}

public extension Schedule.Job {
    /// The job in one line: its name, or without one the first line of its text.
    var title: String { name ?? Markdown.plainSummary(shown.text) }

    /// Whether the job sends its text as a reminder, rather than giving it to Dou to do.
    var sends: Bool { action != "做" }

    /// Whether the job looks at something every so often and speaks only when it has changed.
    var watches: Bool { action == "看" }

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
