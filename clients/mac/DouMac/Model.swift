import DouKit
import Foundation
import Observation

/// What the inspector shows.
enum Focus: Hashable {
    case note(path: String, line: Int?)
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

/// The window's state around Dou's one conversation: what the inspector shows, the search, and local lines.
@Observable @MainActor
final class Model {
    private(set) var account = Account.local()
    let conversation = Conversation()
    private(set) var focus: Focus?
    /// What the inspector showed before, for its back button.
    private(set) var previous: Focus?
    var showsInspector = false
    /// Counts inspections, so showing the same note again reloads it: Dou may have just changed it.
    private(set) var inspection = 0
    private(set) var lines: [LocalLine] = []
    /// Filters the conversation to the items that contain it.
    var search = ""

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
        if focus != self.focus { previous = self.focus }
        self.focus = focus
        inspection += 1
        showsInspector = true
    }

    func back() {
        guard let previous else { return }
        self.previous = nil
        focus = previous
        inspection += 1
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

    func undo(_ item: Item) async {
        do { try await conversation.undo(item) } catch { fail(error) }
    }

    func background(_ item: Item) async {
        do {
            if try await !conversation.background(item) { lines.append(LocalLine(text: "后台已经满了，Dou 先接着做这件。", isError: true)) }
        } catch {
            fail(error)
        }
    }

    /// Returns why the job panel's action failed, for the panel to show; the schedule event shows a success.
    func act(on job: Schedule.Job, _ action: JobAction) async -> String? {
        do {
            try await conversation.act(on: job, action)
            if action == .delete, focus == .job(job.id) {
                focus = nil
                showsInspector = false
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func fail(_ error: Error) {
        lines.append(LocalLine(text: error.localizedDescription, isError: true))
    }
}
