import Foundation

public extension Schedule {
    /// How often a job comes, which is how the timetable groups them.
    enum Cadence: Int, CaseIterable, Sendable {
        case daily, weekly, monthly, yearly, dated

        public var title: String { ["每天", "每周", "每月", "每年", "到日子"][rawValue] }
    }

    /// A job's place in the timetable, read from its time as written ("每月 5 日 08:00", "2027-02-01 起每天 08:00").
    struct Slot: Sendable {
        public var cadence: Cadence
        /// The day in front of the hour: "周三", "5 日", "12 月 1 日"; empty for a job that comes every day.
        public var day: String
        public var time: String
        var order: String
    }

    struct Row: Identifiable, Sendable {
        public var job: Job
        public var slot: Slot
        public var id: String { job.id }
    }

    /// The jobs that come equally often, in the order they come round.
    struct Block: Identifiable, Sendable {
        public var cadence: Cadence
        public var rows: [Row]
        public var id: Cadence { cadence }
    }

    /// Jobs under how often they come; a cadence without jobs is left out.
    static func timetable(_ jobs: [Job]) -> [Block] {
        let rows = jobs.map { Row(job: $0, slot: $0.slot) }
        return Cadence.allCases
            .map { cadence in Block(cadence: cadence, rows: rows.filter { $0.slot.cadence == cadence }.sorted { $0.slot.order < $1.slot.order }) }
            .filter { !$0.rows.isEmpty }
    }

    /// What still comes today, soonest first.
    static func today(_ jobs: [Job]) -> [Job] {
        jobs.filter { !$0.paused && $0.next.map(Calendar.current.isDateInToday) == true }.sorted { $0.next! < $1.next! }
    }
}

public extension Schedule.Job {
    /// The job in one line: its name, or without one the first line of its text.
    var title: String { name ?? Markdown.plainSummary(shown.text) }

    /// Whether the job sends its text as a reminder, rather than giving it to Dou to do.
    var sends: Bool { action != "做" }

    /// Whether the job looks at something every so often and speaks only when it has changed.
    var watches: Bool { action == "看" }

    var slot: Schedule.Slot {
        let parts = when.split(separator: " ").map(String.init)
        let time = parts.last { $0.contains(":") } ?? ""
        let rule = parts.filter { $0 != time }.joined()
        let rest = String(rule.dropFirst(2))
        // Jobs on a date come in the order of their next day; one that will not come again goes last.
        let byNext = String(format: "%012.0f", next?.timeIntervalSince1970 ?? 99_999_999_999)
        if rule == "每天" { return .init(cadence: .daily, day: "", time: time, order: time) }
        if rule.hasPrefix("每周") {
            let weekday = rest.first.flatMap { Array("一二三四五六日天").firstIndex(of: $0) } ?? 0
            return .init(cadence: .weekly, day: "周" + rest, time: time, order: "\(min(weekday, 6))\(time)")
        }
        if rule.hasPrefix("每月"), let day = Int(rest.prefix { $0.isNumber }) {
            return .init(cadence: .monthly, day: "\(day) 日", time: time, order: String(format: "%02d", day) + time)
        }
        if rule.hasPrefix("每年") { return .init(cadence: .yearly, day: rest, time: time, order: byNext) }
        let day = next.map { Calendar.current.dateComponents([.month, .day], from: $0) }.map { "\($0.month!) 月 \($0.day!) 日" }
        return .init(cadence: .dated, day: (day ?? rule) + (day != nil && rule.contains("起") ? "起" : ""), time: time, order: byNext)
    }
}
