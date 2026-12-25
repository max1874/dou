import DouKit
import SwiftUI
import UIKit

/// The iPhone's one screen: the conversation. Everything else pushes over it and comes back.
struct MainView: View {
    @Binding var account: Account?
    @Environment(Conversation.self) private var conversation
    @State private var path: [Screen] = []
    @State private var draft = ""
    @State private var attachments: [Attachment] = []
    @State private var lines: [LocalLine] = []
    @State private var viewing: ConversationPhoto?
    @State private var pairing = Pairing()
    @State private var search = ""

    private enum Screen: Hashable {
        case opened(Opened), search
    }

    var body: some View {
        NavigationStack(path: $path) {
            ConversationList(lines: lines, covered: !path.isEmpty || viewing != nil || pairing.scanning,
                             dismiss: { line in withMotion(.presence) { lines.removeAll { $0.id == line.id } } }, pairAgain: pairAgain) {
                Composer(draft: $draft, attachments: $attachments, send: send, stop: { item in await attempt { try await conversation.stop(item) } }, failed: say)
            }
            .clearOfFold()
            .page()
            .toolbar {
                FaceItem(offline: offline) { path.append(.opened(.dou)) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { path.append(.opened(.schedule)) } label: { Icon(.clock, size: 22) }.accessibilityLabel("定时任务")
                    Button { path.append(.search) } label: { Icon(.search, size: 22) }.accessibilityLabel("搜索")
                }
                .bare()
            }
            .background(SwipesBack())
            .navigationDestination(for: Screen.self) { screen in
                Group {
                    switch screen {
                    case .search:
                        SearchPage(text: $search) {
                            search = ""
                            path.removeAll()
                        }
                        .toolbar(.hidden, for: .navigationBar)
                    case .opened(let opened): page(opened)
                    }
                }
                .clearOfFold()
                .page()
                .barBack()
            }
        }
        .modifier(Scanning(pairing: pairing))
        .fullScreenCover(item: $viewing) { ImageViewer(image: $0.image) }
        .environment(\.conversationActions, actions)
        .onAppear {
            pairing.connected = {
                account = $0
                path = []
            }
        }
        .onChange(of: conversation.connection) {
            // Failures from before the connection came back no longer hold; a message that did not go still did not.
            if conversation.connection == .online, lines.contains(where: { !$0.unsent }) { withMotion(.presence) { lines.removeAll { !$0.unsent } } }
        }
        #if DEBUG
        .task { await rehearse() }
        #endif
    }

    @ViewBuilder private func page(_ opened: Opened) -> some View {
        switch opened {
        case .schedule: ScheduleList()
        case .job(let id): JobDetail(id)
        case .note(let reference): NoteView(reference)
        case .thread(let id): ThreadView(id)
        case .gmail: GmailPage()
        case .address: AddressPage(pairing: pairing, current: account?.relay == nil ? account : nil)
        case .phone, .pairing:
            PhonePage(pairing: pairing) {
                Account.forget()
                account = nil
            }
        case .dou:
            DouPage { first in
                Button { path.append(.opened(.phone)) } label: {
                    Line(first: first) {
                        LineIcon(.scan)
                        Text("这台 iPhone")
                    }
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    /// Said beside Dou's mark; connecting passes in a moment on every launch, and a lost pairing is said in the conversation.
    private var offline: Bool {
        if case .offline = conversation.connection { true } else { false }
    }

    private func pairAgain() {
        path = [.opened(.phone)]
        pairing.scanning = pairing.scans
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
            say(error.localizedDescription)
            return false
        }
    }

    private func say(_ trouble: String) { withMotion(.presence) { lines.append(LocalLine(text: trouble)) } }

    #if DEBUG
    /// Reaches a screen named by `DOU_SHOW` once the conversation has loaded, so a simulator can be photographed without
    /// anyone tapping: `schedule`, `job:<text>`, `note:<path>:<line>`, `search:<text>`, `thread:<task>`, `dou`, `gmail`, `phone`, `typed` (the address page), `scan` (the scanner), `photo` (the last picture, opened) or `attach:<path>;…` (those files in the composer, as the file picker gives them).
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
            search = String(show.dropFirst(7))
            path = [.search]
        } else if show == "schedule" {
            path = [.opened(.schedule)]
        } else if let page = ["dou": Opened.dou, "gmail": .gmail, "phone": .phone, "typed": .address][show] {
            path = [.opened(page)]
        } else if show == "scan" {
            pairing.scanning = true
        }
    }
    #endif
}

/// The mailboxes Dou reads, connected on the Mac he runs on.
private struct GmailPage: View {
    @Environment(Conversation.self) private var conversation

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle("Gmail").padding(.bottom, 18)
                Mailboxes { Text("授权过期").text(.callout).foregroundStyle(Tokens.danger).fixedSize() }
            }
            .pageMargins()
        }
        .task { await conversation.refreshPlugins() }
    }
}

/// Dou's mark, and that he cannot be reached: in a word across the top, as a red dot on the mark at the side.
private struct FaceItem: ToolbarContent {
    @Environment(\.barsAtSide) private var atSide
    let offline: Bool
    let open: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Face(size: 40).overlay(alignment: .bottomTrailing) {
                        if offline, atSide { Circle().fill(Tokens.danger).frame(width: 9, height: 9) }
                    }
                    if offline, !atSide { Text("连不上").font(.callout).foregroundStyle(Tokens.danger).fixedSize() }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(offline ? "Dou · 连不上" : "Dou")
        }
        .bare()
    }
}

extension View {
    /// A page of the iPhone: Dou's paper and ink to the edges, under a bar that holds only icons.
    func page() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Tokens.paper, ignoresSafeAreaEdges: .all)
            .inked()
            .navigationBarTitleDisplayMode(.inline)
    }

    /// Dou's own way back, in place of the system's.
    func barBack() -> some View { modifier(BarBack()) }
}

private struct BarBack: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Icon(.back, size: 22) }.accessibilityLabel("返回")
                }
                .bare()
            }
    }
}

/// Keeps the swipe back, which the system drops with its own back button.
private struct SwipesBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = self
            navigationController?.interactiveContentPopGestureRecognizer?.delegate = self
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let navigation = navigationController else { return false }
            return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
        }
    }
}
