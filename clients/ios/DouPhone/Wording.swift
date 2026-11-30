import DouKit
import Foundation

extension Item.Entrance {
    /// Where a message came from, when it was another place to talk to Dou: the time line above it says so.
    var place: String? {
        switch self {
        case .app, .schedule: nil
        case .feishu: "飞书"
        case .terminal: "终端"
        }
    }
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
    /// "14:31": the day stands in the conversation's heading above.
    var clock: String { Self.time.string(from: self) }
    /// The time today, otherwise the day and time: "14:31", "11 月 5 日 08:00".
    var short: String { Calendar.current.isDateInToday(self) ? Self.time.string(from: self) : dayAndTime }
    var dayAndTime: String { Self.dayAndTime.string(from: self) }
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
    private static let dayWeekdayAndTime = formatter("M 月 d 日 EEE HH:mm")
}

extension String {
    var fileName: String { (self as NSString).lastPathComponent }
    /// A note as citations name it: "投资", not "Money/投资.md".
    var noteName: String { (fileName as NSString).deletingPathExtension }
}

extension Conversation {
    /// Tasks sent to the background, newest first: the ones the conversation no longer shows working.
    var tasks: [Item] {
        items.filter(\.background).reversed()
    }
}
