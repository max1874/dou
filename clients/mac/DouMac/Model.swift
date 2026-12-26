import AppKit
import DouKit
import Foundation
import Observation

/// The window's state around Dou's one conversation: what is open beside it, the search, and what Max is typing.
@Observable @MainActor
final class Model {
    private enum Role { case primary, secondary, development }
    private var role: Role?
    private(set) var account: Account?
    var isPrimary: Bool { role == .primary }
    var isLocalAccount: Bool {
        #if DEBUG
        if Capture.environment["DOU_CAPTURE_AS"] == "secondary" { return false }
        #endif
        return account != nil && (isPrimary || role == .development)
    }
    var requiresPairing: Bool { role == .secondary && account == nil }
    private(set) var primaryWorkspace: URL?
    private(set) var primaryError: String?
    private(set) var notesMissing: PrimaryMac.NotesMissing?
    private(set) var needsNoteAuthor = false
    private let primary = PrimaryMac()
    private var starting = false
    var loginNotice: String? { primary.loginNotice }
    /// Whether Dou runs on this Mac, or a capture shows it as if he did.
    var runsDou: Bool {
        #if DEBUG
        if Capture.environment["DOU_CAPTURE_AS"] == "primary" { return true }
        #endif
        return isPrimary
    }
    var canReplaceModelKey: Bool { runsDou && (!isPrimary || PrimaryMac.managesModelKey) }
    func replaceModelKey(_ key: String) throws {
        try PrimaryMac.replaceModelKey(key)
        if account == nil { retryPrimary() }
    }
    private(set) var conversation = Conversation()
    /// What is open beside the conversation, newest last: the panel shows the last and goes back through the rest.
    private(set) var opened: [Opened] = []
    private(set) var showsPanel = false
    /// The page the rail has chosen.
    enum Page { case talk, things, search }
    private(set) var page = Page.talk
    /// What was opened in the page of things, newest last, over its list.
    private(set) var trail: [Opened] = []
    /// What the settings window shows.
    enum Settings { case general, connections, devices }
    var settings = Settings.general
    var viewing: ConversationPhoto?
    /// What Max is typing, kept here so leaving the conversation, or pairing again, does not lose it.
    var draft = ""
    /// What was pasted or dropped into the composer, sent with the draft.
    var attachments: [Attachment] = []
    /// Counts inspections, so showing the same note again reloads it: Dou may have just changed it.
    private(set) var inspection = 0
    private(set) var lines: [LocalLine] = []
    /// What Max is searching everything said and noted for.
    var search = ""
    /// Counts searches begun, each of which puts the cursor in the field.
    private(set) var searches = 0
    /// User-adjustable conversation body size in points (`⌘+` / `⌘-` / `⌘0`), persisted as `dou.textScale` (`pt / 15`).
    static let fontSizes = [13, 14, 15, 16, 17, 18, 20]
    static let defaultFontSize = 15
    var fontSize: Int = {
        let saved = UserDefaults.standard.double(forKey: "dou.textScale")
        guard saved > 0 else { return defaultFontSize }
        return min(max(Int((saved * Double(defaultFontSize)).rounded()), 13), 20)
    }()
    var textScale: CGFloat { CGFloat(fontSize) / CGFloat(Self.defaultFontSize) }

    init() {
        #if DEBUG
        // First run, for a capture: no account, and never this Mac's own pairing.
        if ProcessInfo.processInfo.environment["DOU_CAPTURE_SETUP"] != nil { return }
        #endif
        if ProcessInfo.processInfo.environment["DOU_ACCOUNT_FILE"] != nil {
            role = .development
            use(Account.local(in: nil))
            #if DEBUG
            if Capture.environment["DOU_CAPTURE_AS"] == "primary" { primaryWorkspace = URL(filePath: NSHomeDirectory()).appending(path: "AI") }
            #endif
        } else if Account.hasRemotePairing {
            role = .secondary
            use(Account.savedRemote())
        } else if PrimaryMac.configured {
            selectPrimary()
            primaryWorkspace = PrimaryMac.workspace
            retryPrimary()
        }
    }

    func zoomIn() { setFontSize(fontSize + 1) }
    func zoomOut() { setFontSize(fontSize - 1) }
    func resetZoom() { setFontSize(Self.defaultFontSize) }

    func setFontSize(_ pt: Int) {
        let clamped = min(max(pt, 13), 20)
        fontSize = clamped
        #if DEBUG
        // A capture shares the installed app's settings and must leave them as they are.
        if Capture.mode != nil { return }
        #endif
        UserDefaults.standard.set(Double(clamped) / Double(Self.defaultFontSize), forKey: "dou.textScale")
    }

    func startPrimary(workspace: URL, apiKey: String, authorName: String = "", authorEmail: String = "") async -> String? {
        guard !starting, !Account.hasRemotePairing else { return "这台 Mac 已经选择了 Dou。" }
        starting = true
        defer { starting = false }
        do {
            try await PrimaryMac.configure(workspace: workspace, apiKey: apiKey, authorName: authorName, authorEmail: authorEmail)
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
        primary.restarted = { [weak self] in self?.primaryRestarted($0) }
    }

    /// A conversation reconnects by itself. Without one, the first connection gave up before this host was there.
    private func primaryRestarted(_ error: Error?) {
        if let error { return primaryFailed(error) }
        Task {
            while starting { try? await Task.sleep(for: .seconds(1)) }
            if account == nil { retryPrimary() }
        }
    }

    func recoverNotes(_ folder: URL, authorName: String, authorEmail: String) async -> String? {
        guard isPrimary, notesMissing != nil, !starting else { return "Dou 正在连接，请稍后重试。" }
        starting = true
        defer { starting = false }
        do {
            try await PrimaryMac.recover(folder, authorName: authorName, authorEmail: authorEmail)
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
        guard let missing = error as? PrimaryMac.NotesMissing else { return }
        notesMissing = missing
        if account != nil { conversation.disconnect(); account = nil }
    }

    private func connectPrimary() async throws {
        primaryError = nil
        primaryWorkspace = PrimaryMac.workspace
        try primary.start()
        notesMissing = nil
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
        // What was open belongs to the Dou just left.
        (page, trail, showsPanel, opened, search, viewing, lines, draft, attachments) = (.talk, [], false, [], "", nil, [], "", [])
        use(nil)
    }

    private func use(_ account: Account?) {
        self.account = account
        conversation.enrolled = { [weak self] own in
            try own.saveRemote()
            self?.account = own
        }
        if let account { conversation.connect(account) }
    }

    /// Opens something: a job of the page of things in that page, and anything else beside the page. From a closed panel it
    /// starts over; from an open one it goes on top, so a job's note comes back to the job, but one job takes another's place.
    func open(_ item: Opened) {
        switch item {
        case .things: return show(.things)
        case .job where page == .things, .later: return trail.append(item)
        default: break
        }
        if !showsPanel { opened = [] }
        if case .job = item, case .job = opened.last { opened.removeLast() }
        if opened.last != item { opened.append(item) }
        inspection += 1
        showsPanel = true
    }

    /// Another page starts with nothing open in it or beside it, and so does the same one asked for again.
    func show(_ next: Page) {
        if next == .search { searches += 1 }
        page = next
        trail = []
        closePanel()
    }

    func closePanel() { showsPanel = false }

    /// Back from what was opened in the page of things.
    func backInPage() {
        guard !trail.isEmpty else { return }
        trail.removeLast()
        closePanel()
    }

    func endSearch() {
        search = ""
        show(.talk)
    }

    func back() {
        guard opened.count > 1 else { return }
        opened.removeLast()
        inspection += 1
    }

    /// Returns false on failure so the composer keeps the text and attachments.
    func send(_ text: String, attachments: [Attachment] = []) async -> Bool {
        do {
            _ = try await conversation.send(text, attachments: attachments)
            lines.removeAll(where: \.unsent)
            return true
        } catch {
            withMotion(.presence) { lines.append(LocalLine(text: error.localizedDescription, unsent: true)) }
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

    func answer(_ item: Item, _ text: String) async -> Bool {
        do { try await conversation.answer(item, text); return true }
        catch { fail(error); return false }
    }

    func undo(_ item: Item) async {
        do { try await conversation.undo(item) } catch { fail(error) }
    }

    /// Returns why the job panel's action failed, for the panel to show; the schedule event shows a success.
    func act(on job: Schedule.Job, _ action: JobAction) async -> String? {
        do {
            try await conversation.act(on: job, action)
            if action == .delete {
                if trail.last == .job(job.id) { backInPage() }
                else if opened.last == .job(job.id) { if opened.count > 1 { back() } else { closePanel() } }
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

    /// Failures from before the connection came back no longer hold; a message that did not go still did not.
    func connectionChanged() {
        guard conversation.connection == .online else { return }
        if NSApplication.shared.isActive, Conversation.attended { conversation.hold(true) }
        if lines.contains(where: { !$0.unsent }) { withMotion(.presence) { lines.removeAll { !$0.unsent } } }
    }
}
