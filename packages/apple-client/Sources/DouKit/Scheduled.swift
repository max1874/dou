import Foundation

/// What a message Dou sent on its schedule says about itself: which job, when it comes round, and how late it went out.
public struct Scheduled: Sendable {
    /// The job's name as 定时任务 lists it, or what kind of message it is: "GitHub 涨星", "定时提醒".
    public let name: String
    /// The name with the job's rule and lateness, when it says more than "定时提醒": a one-off reminder needs no label over it.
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
        let job = jobs.first { job in
            let fixed = job.text.prefix { $0 != "{" }
            return !fixed.isEmpty && said.hasPrefix(fixed) && (when == nil || job.when == when)
        }
        name = job?.name ?? (item.kind == .notice ? "定时提醒" : "定时任务")
        // A one-off job's date is the time line's above it; only a repeating one says when it comes round.
        let rule = (job?.shown.when ?? when).flatMap { $0.contains("每") ? $0 : nil }
        let extra = [rule, item.isScheduledTest ? "手动运行" : late].compactMap { $0 }
        caption = job?.name != nil || !extra.isEmpty ? ([name] + extra).joined(separator: " · ") : nil
        self.text = text
    }
}
