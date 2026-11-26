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

    /// "11 月 5 日 08:00".
    var spelled: String { "\(parts.month!) 月 \(parts.day!) 日 " + clock }

    /// "12 月 5 日 周六 08:00".
    var spelledWithWeekday: String {
        let weekday = ["日", "一", "二", "三", "四", "五", "六"][parts.weekday! - 1]
        return "\(parts.month!) 月 \(parts.day!) 日 周\(weekday) " + clock
    }
}
