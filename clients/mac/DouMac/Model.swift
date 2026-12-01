import DouKit
import Foundation
import Observation

/// What occupies the middle column: the conversation, or one of the pages the rail opens.
enum Section: Hashable {
    case dou
    case schedule
    case plugins
    case search
}

/// What the inspector shows.
enum Focus: Hashable {
    case note(NoteReference)
    case job(Schedule.Job.ID)
}

/// Something that failed in this window (a send, a stop, an undo): shown here only, never kept by Dou.
struct LocalLine: Identifiable {
    let id = UUID()
    let at = Date.now
    var text: String
}

/// The window's state around Dou's one conversation, its two pages, search and inspector.
@Observable @MainActor
final class Model {
    private enum Role { case primary, secondary, development }
    private var role: Role?
    private(set) var account: Account?
    var isPrimary: Bool { role == .primary }
    var isLocalAccount: Bool { account != nil && (isPrimary || role == .development) }
    var requiresPairing: Bool { role == .secondary && account == nil }
    private(set) var primaryWorkspace: URL?
    private(set) var primaryError: String?
    private(set) var notebookIssue: PrimaryMac.NotebookUnavailable?
    @ObservationIgnored private var waitingForNotes: Task<Void, Never>?
    private(set) var needsNoteAuthor = false
    private let primary = PrimaryMac()
    private var starting = false
    var loginNotice: String? { primary.loginNotice }
    var canReplaceModelKey: Bool { isPrimary && PrimaryMac.managesModelKey }
    func replaceModelKey(_ key: String) async throws {
        try await primary.replaceModelKey(key)
        if account == nil { retryPrimary() }
    }
    var pairingLink: String? {
        isLocalAccount ? Account.localPairing(in: PrimaryMac.stateDirectory) : account?.pairingLink
    }
    private(set) var conversation = Conversation()
    var section: Section = .dou
    private(set) var focus: Focus?
    /// What the inspector showed before, for its back button.
    private(set) var previous: Focus?
    var showsInspector = false
    /// Whether the right column (Dou, or what was opened) is out: the head's display button and its × toggle it, and opening
    /// a note or a job brings it out. It starts put away, leaving the rail and the conversation (Max, 2026-11-30).
    var showsPanel = false
    var viewing: ConversationPhoto?
    /// What Max is typing, kept here so leaving the conversation, or pairing again, does not lose it.
    var draft = ""
    /// What was pasted or dropped into the composer, sent with the draft.
    var attachments: [Attachment] = []
    /// Counts inspections, so showing the same note again reloads it: Dou may have just changed it.
    private(set) var inspection = 0
    private(set) var lines: [LocalLine] = []
    /// The search page's query over everything said.
    var search = ""
    /// Set by ⌘F and the rail until the search page's field, which may only now be appearing, has taken the cursor.
    var focusesSearch = false
    /// User-adjustable window text scale (`⌘+` / `⌘-` / `⌘0`), persisted in UserDefaults.
    var textScale: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "dou.textScale")
        return saved > 0 ? min(max(CGFloat(saved), 0.85), 1.35) : 1.0
    }()

    init() {
        if ProcessInfo.processInfo.environment["DOU_ACCOUNT_FILE"] != nil {
            role = .development
            use(Account.local(in: nil))
        } else if Account.hasRemotePairing {
            role = .secondary
            use(Account.savedRemote())
        } else if PrimaryMac.configured {
            selectPrimary()
            primaryWorkspace = PrimaryMac.workspace
            retryPrimary()
        }
    }

    func zoomIn() { setTextScale(textScale + 0.08) }
    func zoomOut() { setTextScale(textScale - 0.08) }
    func resetZoom() { setTextScale(1.0) }

    private func setTextScale(_ value: CGFloat) {
        let clamped = min(max((value * 100).rounded() / 100, 0.85), 1.35)
        textScale = clamped
        UserDefaults.standard.set(Double(clamped), forKey: "dou.textScale")
    }

    /// ⌘F: the search page, with the cursor in its field.
    func find() {
        if section == .search { focusesSearch = true } else { select(.search) }
    }

    /// An item for the conversation to scroll to, from the panel; a new value each time, so the same row works twice.
    private(set) var revealing: Reveal?
    struct Reveal: Equatable {
        let id: String
        let token = UUID()
    }

    func reveal(_ item: Item) {
        select(.dou)
        revealing = Reveal(id: item.id)
    }

    func revealed() { revealing = nil }

    func startPrimary(workspace: URL, apiKey: String, authorName: String = "", authorEmail: String = "",
                      selected: PrimaryMac.SelectedFolder? = nil) async -> String? {
        guard !starting, !Account.hasRemotePairing else { return "这台 Mac 已经选择了 Dou。" }
        starting = true
        defer { starting = false }
        do {
            try await PrimaryMac.configure(workspace: workspace, apiKey: apiKey, authorName: authorName, authorEmail: authorEmail, selected: selected)
            selectPrimary()
            needsNoteAuthor = false
            try await connectPrimary()
            return nil
        } catch {
            needsNoteAuthor = (error as NSError).domain == "Dou.PrimaryMac" && (error as NSError).code == 78
            primaryFailed(error)
            return primaryError
        }
    }

    func retryPrimary() {
        guard !starting, PrimaryMac.configured, !Account.hasRemotePairing else { return }
        starting = true
        Task {
            defer { starting = false }
            do { try await connectPrimary() }
            catch { primaryFailed(error) }
        }
    }

    func reopenPrimary() {
        if isPrimary && conversation.connection != .online { retryPrimary() }
    }

    private func selectPrimary() {
        guard !isPrimary else { return }
        role = .primary
        observePrimaryConnection()
    }

    // The menu-bar app still serves paired devices when its last window is closed.
    private func observePrimaryConnection() {
        let connection = withObservationTracking { conversation.connection } onChange: { [weak self] in
            Task { @MainActor in self?.observePrimaryConnection() }
        }
        if account != nil, case .offline = connection { retryPrimary() }
    }

    func recoverNotes(_ choice: PrimaryMac.FolderChoice, authorName: String, authorEmail: String) async -> String? {
        guard isPrimary, notebookIssue != nil, !starting else { return "Dou 正在连接，请稍后重试。" }
        starting = true
        defer { starting = false }
        do {
            try await PrimaryMac.recover(choice, authorName: authorName, authorEmail: authorEmail)
            needsNoteAuthor = false
            try await connectPrimary()
            return nil
        } catch {
            needsNoteAuthor = (error as NSError).domain == "Dou.PrimaryMac" && (error as NSError).code == 78
            primaryFailed(error)
            return error.localizedDescription
        }
    }

    private func primaryFailed(_ error: Error) {
        primaryError = error.localizedDescription
        guard let issue = error as? PrimaryMac.NotebookUnavailable else { return }
        notebookIssue = issue
        if account != nil { conversation.disconnect(); account = nil }
        guard issue.hasBinding, waitingForNotes == nil else { return }
        waitingForNotes = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self, self.notebookIssue != nil else { return }
                if !self.starting, (try? PrimaryMac.verifiedWorkspace()) != nil {
                    self.waitingForNotes = nil
                    self.retryPrimary()
                    return
                }
            }
        }
    }

    private func connectPrimary() async throws {
        primaryError = nil
        primaryWorkspace = PrimaryMac.workspace
        try primary.start()
        notebookIssue = nil
        waitingForNotes?.cancel()
        waitingForNotes = nil
        let state = PrimaryMac.stateDirectory
        for _ in 0..<100 {
            if let local = Account.local(in: state), (try? await DouClient.verify(local)) != nil {
                use(local)
                return
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw NSError(domain: "Dou.PrimaryMac", code: 2, userInfo: [
            NSLocalizedDescriptionKey: "Dou 还没能打开这份笔记。请确认文件夹仍在这台 Mac 上，然后重试。"
        ])
    }

    /// Connects this Mac to another Mac's Dou using its `dou://pair?...` link (home LAN first, E2E relay fallback), once it has
    /// actually answered, so a stale link is caught here rather than after the window has switched to the conversation.
    func pair(with rawLink: String) async -> String? {
        guard !starting, !PrimaryMac.configured || Account.hasRemotePairing else { return "Dou 已经在这台主 Mac 上运行。" }
        guard let parsed = Account(link: rawLink) else { return "这不是 Dou 的配对链接。" }
        starting = true
        defer { starting = false }
        do {
            try await DouClient.verify(parsed)
            try PrimaryMac.chooseSecondary { try parsed.saveRemote() }
            role = .secondary
            use(parsed)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func disconnectRemote() {
        guard !isLocalAccount else { reopenPrimary(); return }
        do { try Account.forgetRemote() }
        catch { lines.append(LocalLine(text: "没能清除这台 Mac 的配对。请检查 Dou 配置文件夹的写入权限。")); return }
        conversation.disconnect()
        conversation = Conversation()
        use(nil)
    }

    private func use(_ account: Account?) {
        self.account = account
        if let account { conversation.connect(account) }
    }

    func select(_ next: Section) {
        section = next
        search = ""
        if next == .search { focusesSearch = true }
        if next == .plugins {
            Task { await conversation.refreshPlugins() }
        }
    }

    func inspect(_ focus: Focus) {
        if focus != self.focus { previous = self.focus }
        self.focus = focus
        inspection += 1
        showsInspector = true
        showsPanel = true
    }

    func back() {
        guard let previous else { return }
        self.previous = nil
        focus = previous
        inspection += 1
    }

    /// Returns false on failure so the composer keeps the text and attachments.
    func send(_ text: String, attachments: [Attachment] = []) async -> Bool {
        do {
            _ = try await conversation.send(text, attachments: attachments)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    func stop(_ item: Item) async {
        do { try await conversation.stop(item) } catch { fail(error) }
    }

    func retry(_ item: Item) async -> Bool {
        do { try await conversation.retry(item); return true }
        catch { fail(error); return false }
    }

    func undo(_ item: Item) async {
        do { try await conversation.undo(item) } catch { fail(error) }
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

    /// A failure, said in the conversation.
    private func fail(_ error: Error) {
        withMotion(.presence) { lines.append(LocalLine(text: error.localizedDescription)) }
    }

    func dismiss(_ line: LocalLine) {
        lines.removeAll { $0.id == line.id }
    }

    /// Failures from before the connection came back no longer hold.
    func connectionChanged() {
        if conversation.connection == .online, !lines.isEmpty { withMotion(.presence) { lines.removeAll() } }
    }
}
