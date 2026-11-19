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

extension Step {
    /// The tool step as one line: the agent's tool (src/workspace.ts) in words, then what it worked on.
    var line: String {
        let verb = switch name {
        case "read": "读"
        case "find": "找文件"
        case "grep": "搜"
        case "cite": "引用"
        case "write": "写"
        case "edit": "改"
        default: name
        }
        return "\(verb) \(subject)"
    }
}

extension Schedule.Job {
    var actionLine: String { action == "做" ? "交给 Dou 去做" : "原样发出" }
}

/// The note that holds the scheduled jobs (src/schedule.ts).
let scheduleNote = "定时任务.md"

extension Date {
    private static let chinese = Locale(identifier: "zh_CN")

    /// A time in the conversation: the hour today, the day otherwise.
    var short: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return formatted(.dateTime.hour().minute().locale(Self.chinese)) }
        if calendar.isDateInYesterday(self) { return "昨天 " + formatted(.dateTime.hour().minute().locale(Self.chinese)) }
        return formatted(.dateTime.month().day().hour().minute().locale(Self.chinese))
    }

    /// A day in the sidebar: the hour today, the date otherwise.
    var day: String {
        Calendar.current.isDateInToday(self)
            ? formatted(.dateTime.hour().minute().locale(Self.chinese))
            : formatted(.dateTime.month(.defaultDigits).day().locale(Self.chinese))
    }

    var full: String { formatted(.dateTime.year().month().day().weekday().hour().minute().locale(Self.chinese)) }
}
