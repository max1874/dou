import DouKit
import Foundation

extension Item.Entrance {
    /// Where a message came from, when it was not this app.
    var place: String? {
        switch self {
        case .app: nil
        case .feishu: "飞书"
        case .terminal: "终端"
        case .schedule: "定时任务"
        }
    }
}

extension Item {
    /// The folded steps line, e.g. "查了 3 处笔记 · 13.7 s".
    var lookups: String {
        let count = stepCounts
        guard let took else { return count }
        return count + " · " + (took / 1000).formatted(.number.precision(.fractionLength(1))) + " s"
    }
}

extension Step {
    /// The step as a short line, in the words the terminal uses for Dou's tools.
    var label: String {
        let verb = ["read": "读", "locate": "找", "find": "找", "grep": "搜", "cite": "引用", "write": "写", "edit": "改", "recall": "回想", "skill": "技能", "exec": "运行", "delegate": "委派", "stop": "停止"][name] ?? name
        let target = displaySubject
        return target.isEmpty ? verb : "\(verb) \(target)"
    }
}

extension Schedule.Job {
    var actionLabel: String { action == "发" ? "发：原样发到飞书" : "做：交给 Dou 当一条消息" }
}

extension Schedule.Run {
    /// "11 月 5 日 08:00 · 已发送", with the lateness as the service words it.
    var label: String {
        let minutes = (at.timeIntervalSince(due) / 60).rounded()
        let amount = minutes < 60 ? "\(Int(minutes)) 分钟" : minutes < 2880 ? "\(Int((minutes / 60).rounded())) 小时" : "\(Int((minutes / 1440).rounded())) 天"
        let late = minutes < 5 ? "" : "（晚了 \(amount)）"
        return "\(at.dayAndTime) · " + (test == true ? "试跑" : "已发送" + late)
    }
}

extension Date {
    /// The time today, otherwise the day and time: "14:31", "11 月 5 日 08:00".
    var short: String { Calendar.current.isDateInToday(self) ? Self.time.string(from: self) : dayAndTime }
    var dayAndTime: String { Self.dayAndTime.string(from: self) }
    /// "12/5".
    var monthAndDay: String { Self.monthAndDay.string(from: self) }
    /// "12 月 5 日 周六 08:00".
    var dayWeekdayAndTime: String { Self.dayWeekdayAndTime.string(from: self) }

    // Fixed Chinese patterns with spaces around the numbers, as the mockup writes them, whatever the phone's region.
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = format
        return formatter
    }
    private static let time = formatter("HH:mm")
    private static let dayAndTime = formatter("M 月 d 日 HH:mm")
    private static let monthAndDay = formatter("M/d")
    private static let dayWeekdayAndTime = formatter("M 月 d 日 EEE HH:mm")
}

extension String {
    var fileName: String { (self as NSString).lastPathComponent }
}

extension Conversation {
    /// Tasks sent to the background, newest first: the ones the conversation no longer shows working.
    var tasks: [Item] {
        items.filter(\.background).reversed()
    }
}
