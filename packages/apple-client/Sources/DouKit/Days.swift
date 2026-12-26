import Foundation

public extension Date {
    private static let beijing: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return calendar
    }()

    /// Beijing date string (`YYYY-MM-DD`) matching `src/memory.ts`.
    var beijingDay: String {
        let c = Self.beijing.dateComponents([.year, .month, .day], from: self)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The next reminder, in the same time zone as its rule.
    var scheduledDateAndTime: String {
        let calendar = Self.beijing
        let c = calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute], from: self)
        let year = c.year == calendar.component(.year, from: .now) ? "" : "\(c.year!) 年 "
        let weekday = ["日", "一", "二", "三", "四", "五", "六"][c.weekday! - 1]
        let time = String(format: "%02d:%02d", c.hour!, c.minute!)
        return "\(year)\(c.month!) 月 \(c.day!) 日 周\(weekday) \(time)"
    }

    /// A Beijing day as the conversation heads it: 今天 or 昨天 with the date after it, an earlier day by its date with the
    /// weekday after it.
    var dayHeading: (name: String, detail: String) {
        let c = Self.beijing.dateComponents([.month, .day, .weekday], from: self)
        let date = "\(c.month ?? 0) 月 \(c.day ?? 0) 日"
        let weekday = "周" + ["日", "一", "二", "三", "四", "五", "六"][(c.weekday ?? 1) - 1]
        let day = beijingDay
        if day == Date.now.beijingDay { return ("今天", "\(date) \(weekday)") }
        if day == Date.now.addingTimeInterval(-86_400).beijingDay { return ("昨天", "\(date) \(weekday)") }
        return (date, weekday)
    }

    /// When a device was last there: the time today and yesterday, the day before that.
    var lastSeen: String {
        let c = Self.beijing.dateComponents([.hour, .minute], from: self)
        let time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        switch dayName {
        case "今天": return time
        case "昨天": return "昨天 " + time
        default: return dayName
        }
    }

    /// A day in as few words as say it: 今天, 昨天, 明天, a weekday within the week, then the date.
    var dayName: String {
        let calendar = Self.beijing
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: self)).day ?? 0
        switch days {
        case 0: return "今天"
        case -1: return "昨天"
        case 1: return "明天"
        case -6 ... 6: return dayHeading.detail.hasPrefix("周") ? dayHeading.detail : ""
        default: return dayHeading.name
        }
    }
}
