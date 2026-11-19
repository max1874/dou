import DouKit
import SwiftUI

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

extension Step {
    /// The step as a short line, in the words the terminal uses for Dou's tools.
    var label: String {
        let verb = ["read": "读", "find": "找", "grep": "搜", "cite": "引用", "write": "写", "edit": "改"][name] ?? name
        return "\(verb) \(subject)"
    }
}

extension Date {
    /// The time today, otherwise the day and time.
    var short: String {
        Calendar.current.isDateInToday(self)
            ? formatted(date: .omitted, time: .shortened)
            : formatted(.dateTime.month().day().hour().minute())
    }
}

extension Color {
    /// The conversation's background: the system's in light mode, and in dark mode the system's lifted grey rather than the
    /// iPhone's pure black, which Max asked to avoid (DESIGN.md, Dark mode).
    static let canvas = Color(UIColor { $0.userInterfaceStyle == .dark ? .secondarySystemBackground : .systemBackground })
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
