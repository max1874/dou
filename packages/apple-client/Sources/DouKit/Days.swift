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
}
