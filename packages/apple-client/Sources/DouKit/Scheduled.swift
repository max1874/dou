import Foundation

/// What a message Dou sent on its schedule says about itself: which job, and how late it went out.
public struct Scheduled: Sendable {
    /// The job's name as 定时任务 lists it, or what kind of message it is: "GitHub 涨星", "定时提醒".
    public let name: String
    /// The job it came from, while the job is still there.
    public let job: Schedule.Job.ID?
    /// The job's own name or what it asks, and how late it went out or that Max ran it: a reminder without either needs no
    /// label over it.
    public let caption: String?
    /// What was said, without the "（晚了 13 小时）" Feishu needs at its end.
    public let text: String

    // A Regex is not Sendable, so not a stored static.
    private static var lateness: Regex<(Substring, Substring)> { /（(晚了 [^（）]+)）/ }

    public init(_ item: Item, jobs: [Schedule.Job]) {
        var text = item.text
        var late: String?
        var when: String?
        if item.kind == .notice {
            if let match = text.firstMatch(of: Self.lateness), match.range.upperBound == text.endIndex {
                late = String(match.1)
                text.removeSubrange(match.range)
            }
        } else if let open = item.prompt.firstIndex(of: "（"), let close = item.prompt.range(of: "）：") {
            // "定时任务到点了（每周日 09:00（晚了 12 小时））：…"
            let inside = String(item.prompt[item.prompt.index(after: open)..<close.lowerBound])
            late = inside.firstMatch(of: Self.lateness).map { String($0.1) }
            when = inside.replacing(Self.lateness, with: "").trimmingCharacters(in: .whitespaces)
        }
        let said = item.kind == .notice ? text : item.scheduleInstruction
        // A job's text up to its first placeholder ({剩余天数}) is what every message it sends starts with.
        // Of two that both start it, the longer is the one.
        let job = jobs.filter { job in
            let fixed = job.text.prefix { $0 != "{" }
            let same = item.kind == .task && fixed.count == job.text.count ? said == job.text : said.hasPrefix(fixed)
            return !fixed.isEmpty && same && (when == nil || job.when == when)
        }.max { $0.text.prefix { $0 != "{" }.count < $1.text.prefix { $0 != "{" }.count }
        name = job?.name ?? (item.kind == .notice ? "定时提醒" : "定时任务")
        self.job = job?.id
        let extra = item.isScheduledTest ? "手动运行" : late
        // An answer to a job without a name, or one that is over and gone, says what was asked.
        let label = job?.name ?? (item.kind == .task ? said : extra == nil ? nil : name)
        caption = label.map { [$0, extra].compactMap { $0 }.joined(separator: " · ") }
        self.text = text
    }
}
