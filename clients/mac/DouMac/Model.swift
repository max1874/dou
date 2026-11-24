import DouKit
import Foundation
import Observation

/// What occupies the main center pane: Dou's main thread, a Topic thread, or a bottom utility manager.
enum Section: Hashable {
    case dou
    case topic(String)
    case history
    case schedule
    case plugins
}

/// What the inspector shows.
enum Focus: Hashable {
    case note(path: String, line: Int?)
    case job(Schedule.Job.ID)
    case topic(Topic.ID)
}

/// Something that failed in this window (a send, a stop, an undo): shown here only, never kept by Dou.
struct LocalLine: Identifiable {
    let id = UUID()
    let at = Date.now
    var topic: String?
    var text: String
}

/// The window's state around Dou's one conversation, its Topics, bottom utilities and inspector.
@Observable @MainActor
final class Model {
    private(set) var account = Account.local() ?? Account.savedRemote()
    private(set) var isLocalAccount = Account.local() != nil
    let conversation = Conversation()
    var section: Section = .dou
    private(set) var focus: Focus?
    /// What the inspector showed before, for its back button.
    private(set) var previous: Focus?
    var showsInspector = false
    var showingNewTopic = false
    /// What Max is typing, kept here so leaving the conversation, or pairing again, does not lose it.
    var draft = ""
    /// Counts inspections, so showing the same note again reloads it: Dou may have just changed it.
    private(set) var inspection = 0
    private(set) var lines: [LocalLine] = []
    /// Pre-filled query when jumping into the full-archive History view.
    var historyQuery = ""
    /// User-adjustable window text scale (`⌘+` / `⌘-` / `⌘0`), persisted in UserDefaults.
    var textScale: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "dou.textScale")
        return saved > 0 ? min(max(CGFloat(saved), 0.85), 1.35) : 1.0
    }()

    init() { connect() }

    func zoomIn() { setTextScale(textScale + 0.08) }
    func zoomOut() { setTextScale(textScale - 0.08) }
    func resetZoom() { setTextScale(1.0) }

    private func setTextScale(_ value: CGFloat) {
        let clamped = min(max((value * 100).rounded() / 100, 0.85), 1.35)
        textScale = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "dou.textScale")
    }

    func openHistory(query: String = "") {
        if !query.isEmpty { historyQuery = query }
        section = .history
    }

    /// The selected topic id when viewing a Topic thread, or nil for main Dou / utilities.
    var activeTopicId: String? {
        if case .topic(let id) = section { return id }
        return nil
    }

    var activeTopic: Topic? {
        guard let id = activeTopicId else { return nil }
        return conversation.topics.first { $0.id == id }
    }

    /// Looks for the local service or saved remote account again.
    func findAccount() {
        let local = Account.local()
        isLocalAccount = local != nil
        account = local ?? Account.savedRemote()
        connect()
    }

    /// Connects this Mac to another Mac's Dou using its `dou://pair?...` link (home LAN first, E2E relay fallback), once it has
    /// actually answered, so a stale link is caught here rather than after the window has switched to the conversation.
    func pair(with rawLink: String) async -> String? {
        guard let parsed = Account(link: rawLink) else { return "这不是 Dou 的配对链接。" }
        do {
            try await DouClient.verify(parsed)
            try parsed.saveRemote()
            isLocalAccount = false
            account = parsed
            connect()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func disconnectRemote() {
        Account.forgetRemote()
        conversation.disconnect()
        let local = Account.local()
        isLocalAccount = local != nil
        account = local
        connect()
    }

    private func connect() {
        if let account { conversation.connect(account) }
    }

    func select(_ next: Section) {
        section = next
        if case .plugins = next {
            Task { await conversation.refreshPlugins() }
        }
        if case .topic(let id) = next, case .topic = focus {
            focus = .topic(id)
        }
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

    /// Sends a message to a thread (the active one unless named); returns false on failure so the composer keeps the text.
    func send(_ text: String, topic: String?? = nil) async -> Bool {
        let topic = topic ?? activeTopicId
        do {
            _ = try await conversation.send(text, topic: topic)
            return true
        } catch {
            fail(error, topic: topic)
            return false
        }
    }

    func createTopic(name: String, icon: String, instructions: String) async -> String? {
        do {
            let topic = try await conversation.createTopic(name: name, icon: icon, instructions: instructions)
            section = .topic(topic.id)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func updateTopic(id: String, name: String, icon: String, instructions: String) async -> String? {
        do {
            _ = try await conversation.updateTopic(id: id, name: name, icon: icon, instructions: instructions)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func deleteTopic(id: String) async -> String? {
        do {
            try await conversation.deleteTopic(id: id)
            if section == .topic(id) { section = .dou }
            if focus == .topic(id) {
                focus = nil
                showsInspector = false
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func stop(_ item: Item) async {
        do { try await conversation.stop(item) } catch { fail(error, topic: item.topic) }
    }

    func undo(_ item: Item) async {
        do { try await conversation.undo(item) } catch { fail(error, topic: item.topic) }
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

    private func fail(_ error: Error, topic: String? = nil) {
        report(error.localizedDescription, topic: topic)
    }

    /// A failure said in the thread it belongs to.
    func report(_ text: String, topic: String?) {
        withMotion(.presence) { lines.append(LocalLine(topic: topic, text: text)) }
    }

    func dismiss(_ line: LocalLine) {
        lines.removeAll { $0.id == line.id }
    }

    /// Failures from before the connection came back no longer hold.
    func connectionChanged() {
        if conversation.connection == .online, !lines.isEmpty { withMotion(.presence) { lines.removeAll() } }
    }
}
