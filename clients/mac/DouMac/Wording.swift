import DouKit
import Foundation

extension Item.Entrance {
    var label: String {
        switch self {
        case .app: "App"
        case .feishu: "飞书"
        case .terminal: "终端"
        case .schedule: "定时任务"
        }
    }
}

extension Item {
    /// The reply's first line in plain text, for Dou's row in the sidebar.
    var summary: String { Markdown.plainSummary(text) }
}

extension Schedule.Job {
    var sends: Bool { action != "做" }
}

extension Schedule.Run {
    /// "11 月 5 日 08:00 · 已发送", with how late it ran when that was more than a few minutes.
    var line: String {
        let late = Int(at.timeIntervalSince(due) / 60)
        return at.spelled + (test == true ? " · 试跑" : " · 已发送") + (test != true && late >= 5 ? "（晚了 \(late) 分钟）" : "")
    }
}

/// The note that holds the scheduled jobs (src/schedule.ts).
let scheduleNote = "定时任务.md"

extension Date {
    private var parts: DateComponents { Calendar.current.dateComponents([.month, .day, .weekday, .hour, .minute], from: self) }

    /// "08:00".
    var clock: String { String(format: "%02d:%02d", parts.hour!, parts.minute!) }

    /// A time in the conversation: the hour today, with the day otherwise.
    var short: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return clock }
        if calendar.isDateInYesterday(self) { return "昨天 " + clock }
        return "\(parts.month!)/\(parts.day!) " + clock
    }

    /// A job's next day in the sidebar: "12/5".
    var monthDay: String { "\(parts.month!)/\(parts.day!)" }

    /// "11 月 5 日 08:00".
    var spelled: String { "\(parts.month!) 月 \(parts.day!) 日 " + clock }

    /// "12 月 5 日 周六 08:00".
    var spelledWithWeekday: String {
        let weekday = ["日", "一", "二", "三", "四", "五", "六"][parts.weekday! - 1]
        return "\(parts.month!) 月 \(parts.day!) 日 周\(weekday) " + clock
    }

    /// Beijing date string (`YYYY-MM-DD`) matching `src/memory.ts`.
    var beijingDay: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let c = calendar.dateComponents([.year, .month, .day], from: self)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Friendly Beijing day divider label (`今天`, `昨天`, or `11 月 22 日`).
    var dayDivider: String {
        let day = beijingDay
        if day == Date.now.beijingDay { return "今天" }
        if day == Date.now.addingTimeInterval(-86_400).beijingDay { return "昨天" }
        let parts = day.split(separator: "-")
        if parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]) {
            return "\(m) 月 \(d) 日"
        }
        return day
    }
}
