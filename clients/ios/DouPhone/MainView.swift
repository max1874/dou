import DouKit
import SwiftUI

/// The iPhone's one screen: the conversation. The timetable, a job, a note and search push over it and come back; Dou's
/// face opens how this iPhone reaches him.
struct MainView: View {
    @Binding var account: Account?
    @Environment(Conversation.self) private var conversation
    @State private var path: [Screen] = []
    @State private var draft = ""
    @State private var attachments: [Attachment] = []
    @State private var lines: [LocalLine] = []
    @State private var viewing: ConversationPhoto?
    @State private var showsAccount = false

    private enum Screen: Hashable {
        case opened(Opened), search
    }

    var body: some View {
        NavigationStack(path: $path) {
            ConversationList(lines: lines, covered: !path.isEmpty || showsAccount || viewing != nil, dismiss: { line in withMotion(.presence) { lines.removeAll { $0.id == line.id } } }) {
                Composer(draft: $draft, attachments: $attachments, send: send, stop: { item in await attempt { try await conversation.stop(item) } })
            }
            .clearOfFold()
            .background { Tokens.canvas.ignoresSafeArea(.all) }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                FaceItem(trouble: trouble) { showsAccount = true }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { path.append(.search) } label: { Icon(.search, size: 20) }.accessibilityLabel("搜索")
                    Button { path.append(.opened(.schedule)) } label: { Icon(.clock, size: 20) }.accessibilityLabel("定时任务")
                }
                .standsAtSide()
            }
            .navigationDestination(for: Screen.self) { screen in
                Group {
                    switch screen {
                    case .search: Search()
                    case .opened(.schedule): ScheduleList().navigationTitle("定时任务")
                    case .opened(.job(let id)):
                        JobDetail(id)
                    case .opened(.note(let reference)):
                        NoteView(reference).navigationTitle(reference.path.noteName)
                    case .opened(.thread(let id)):
                        ThreadView(id).navigationTitle("话题")
                    }
                }
                .clearOfFold()
            }
        }
        .sheet(isPresented: $showsAccount) {
            NavigationStack {
                ConnectView(current: account, forget: {
                    Account.forget()
                    account = nil
                }, connected: { account = $0 })
            }
            .presentationDetents([.fraction(0.76), .large])
            // Opaque: through glass, a failure line in the conversation behind shows as a red smear.
            .presentationBackground(.background)
        }
        .fullScreenCover(item: $viewing) { ImageViewer(image: $0.image) }
        .environment(\.conversationActions, actions)
        .onChange(of: conversation.connection) {
            // Failures from before the connection came back no longer hold; a message that did not go still did not.
            if conversation.connection == .online, lines.contains(where: { !$0.unsent }) { withMotion(.presence) { lines.removeAll { !$0.unsent } } }
        }
        #if DEBUG
        .task { await rehearse() }
        #endif
    }

    /// Said beside Dou's face only when he cannot be reached; connecting passes in a moment on every launch.
    private var trouble: String? {
        switch conversation.connection {
        case .offline: "连不上"
        case .unpaired: "配对失效了"
        case .connecting, .online: nil
        }
    }

    private var actions: ConversationActions {
        var actions = ConversationActions()
        actions.open = { path.append(.opened($0)) }
        actions.viewPhoto = { viewing = $0 }
        actions.retry = { item in await attempt { try await conversation.retry(item) } }
        actions.stop = { item in await attempt { try await conversation.stop(item) } }
        actions.answer = { item, text in await attempt { try await conversation.answer(item, text) } }
        actions.undo = { item in await attempt { try await conversation.undo(item) } }
        actions.act = { job, action in
            do {
                try await conversation.act(on: job, action)
                if action == .delete, path.last == .opened(.job(job.id)) { path.removeLast() }
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        return actions
    }

    private func send(_ text: String, _ attachments: [Attachment]) async -> Bool {
        do {
            _ = try await conversation.send(text, attachments: attachments)
            lines.removeAll(where: \.unsent)
            return true
        } catch {
            withMotion(.presence) { lines.append(LocalLine(text: error.localizedDescription, unsent: true)) }
            return false
        }
    }

    /// A failure is said in the conversation, on this iPhone only.
    @discardableResult private func attempt(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch {
            withMotion(.presence) { lines.append(LocalLine(text: error.localizedDescription)) }
            return false
        }
    }

    #if DEBUG
    /// Reaches a screen named by `DOU_SHOW` once the conversation has loaded, so a simulator can be photographed without
    /// anyone tapping: `schedule`, `job:<text>`, `note:<path>:<line>`, `search:<text>`, `thread:<task>`, `account`, `typed` (the address sheet), `scan` (the scanner), `photo` (the last picture, opened) or `attach:<path>;…` (those files in the composer, as the file picker gives them).
    private func rehearse() async {
        guard let show = ProcessInfo.processInfo.environment["DOU_SHOW"], !show.isEmpty else { return }
        while conversation.items.isEmpty || conversation.schedule == nil { try? await Task.sleep(for: .milliseconds(200)) }
        if show.hasPrefix("attach:") {
            attachments = Attachment.files(at: show.dropFirst(7).split(separator: ";").map { URL(fileURLWithPath: String($0)) })
        } else if let match = show.wholeMatch(of: /note:(.+):(\d+)/) {
            path = [.opened(.note(NoteReference(path: String(match.1), line: Int(match.2))))]
        } else if show.hasPrefix("job:"), let job = conversation.schedule?.jobs.first(where: { $0.text.contains(show.dropFirst(4)) }) {
            path = [.opened(.schedule), .opened(.job(job.id))]
        } else if show.hasPrefix("thread:"), let id = Int(show.dropFirst(7)) {
            path = [.opened(.thread(id))]
        } else if show.hasPrefix("search") {
            path = [.search]
        } else if show == "schedule" {
            path = [.opened(.schedule)]
        } else if ["account", "typed", "scan"].contains(show) {
            showsAccount = true
        }
    }
    #endif
}

/// Everything said, searched: the field is the system's, the results the conversation's own rows.
private struct Search: View {
    @State private var text: String = {
        #if DEBUG
        if let show = ProcessInfo.processInfo.environment["DOU_SHOW"], show.hasPrefix("search:") { return String(show.dropFirst(7)) }
        #endif
        return ""
    }()
    @State private var focused = true

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Group {
            // Empty until something is typed: the field above already says what this page is.
            if query.isEmpty {
                Color.clear
            } else {
                SearchResults(query: query)
            }
        }
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        // At the top, in the bar: at the foot the field floats over the results and their words show through it.
        .searchable(text: $text, isPresented: $focused, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索说过的话")
    }
}

/// Dou's face, and his trouble with it: in words across the top, as a red dot on the face at the side.
private struct FaceItem: ToolbarContent {
    @Environment(\.barsAtSide) private var atSide
    let trouble: String?
    let open: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(action: open) {
                HStack(spacing: 8) {
                    Face(size: 30, online: atSide && trouble != nil ? false : nil)
                    if let trouble, !atSide { Text(trouble).font(.subheadline).foregroundStyle(Tokens.danger) }
                }
            }
            .accessibilityLabel(trouble.map { "Dou · \($0)" } ?? "Dou")
        }
        .sharedBackgroundVisibility(.hidden)
        .standsAtSide()
    }
}

/// The standard close button of a sheet.
struct CloseItem: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(role: .close) { dismiss() }
        }
    }
}
