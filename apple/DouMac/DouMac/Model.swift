import DouKit
import Foundation
import Observation

/// What the inspector shows.
enum Focus: Hashable {
    case note(path: String, line: Int?)
    case task(Item.ID)
    case job(Schedule.Job.ID)
}

/// A `/command`'s reply or a failed send: shown in this window only, never kept by Dou.
struct LocalLine: Identifiable {
    let id = UUID()
    let at = Date.now
    var command: String?
    var text: String
    var isError = false
}

/// The window's state around Dou's one conversation: the schedule, what the inspector shows, and local lines.
@Observable @MainActor
final class Model {
    private(set) var account = Account.local()
    let conversation = Conversation()
    private(set) var schedule: Schedule?
    private(set) var scheduleError: String?
    var focus: Focus?
    var showsInspector = false
    /// Counts inspections, so showing the same note again reloads it: Dou may have just changed it.
    private(set) var inspection = 0
    private(set) var lines: [LocalLine] = []

    init() { connect() }

    /// Looks for the service again, for the empty state's retry.
    func findAccount() {
        account = Account.local()
        connect()
    }

    private func connect() {
        if let account { conversation.connect(account) }
    }

    func inspect(_ focus: Focus) {
        self.focus = focus
        inspection += 1
        showsInspector = true
    }

    func refreshSchedule() async {
        guard let client = conversation.client else { return }
        do {
            schedule = try await client.schedule()
            scheduleError = nil
        } catch {
            scheduleError = error.localizedDescription
        }
    }

    /// Sends what Max typed; returns false when it did not reach Dou, so the composer keeps the text.
    func send(_ text: String) async -> Bool {
        do {
            if let reply = try await conversation.send(text) { lines.append(LocalLine(command: text, text: reply)) }
            return true
        } catch {
            fail(error)
            return false
        }
    }

    func stop(_ item: Item) async {
        do { try await conversation.stop(item) } catch { fail(error) }
    }

    func background(_ item: Item) async {
        do {
            if try await !conversation.background(item) { lines.append(LocalLine(text: "后台已经满了，这个任务留在对话里。", isError: true)) }
        } catch {
            fail(error)
        }
    }

    private func fail(_ error: Error) {
        lines.append(LocalLine(text: error.localizedDescription, isError: true))
    }
}
