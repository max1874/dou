import DouKit
import SwiftUI

/// A note to show, at a line when one is cited.
struct NoteReference: Hashable, Identifiable {
    var path: String
    var line: Int?
    var id: Self { self }
}

/// Screens pushed onto the conversation.
enum Screen: Hashable {
    case schedule
}

/// The one sheet the conversation may show at a time.
enum Sheet: Hashable, Identifiable {
    case note(NoteReference)
    case tasks
    case account
    /// A scheduled job, by its key, as a routine.
    case job(String)
    var id: Self { self }
}

/// Dou's one conversation, whichever entrance each message came from.
struct ConversationView: View {
    @Binding var account: Account?
    @Environment(Conversation.self) private var conversation
    @State private var path: [Screen] = []
    @State private var sheet: Sheet?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    ForEach(conversation.items) { item in
                        ItemView(item: item) { sheet = .note($0) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 20)
            }
            // Opens at the newest message and stays there while a reply streams in.
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .background { Color.canvas.ignoresSafeArea() }
            .overlay(alignment: .top) {
                LinearGradient(
                    stops: [
                        .init(color: Color.canvas, location: 0),
                        .init(color: Color.canvas, location: 0.74),
                        .init(color: Color.canvas.opacity(0), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 118)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            }
            .overlay { placeholder }
            .safeAreaBar(edge: .bottom) { Composer() }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .schedule: ScheduleView { sheet = .job($0.key) }
                }
            }
            .sheet(item: $sheet) { sheet in
                NavigationStack { content(of: sheet) }
                    .presentationBackground(Color.canvas)
            }
        }
        #if DEBUG
        .task { await rehearse() }
        #endif
    }

    @ViewBuilder private var placeholder: some View {
        if conversation.items.isEmpty {
            switch conversation.connection {
            case .connecting: ProgressView()
            case .online:
                ContentUnavailableView("还没跟 Dou 说过话", systemImage: "bubble.left.and.text.bubble.right",
                                       description: Text("问 Dou 一件事，或者让它记下点什么。"))
            case .offline:
                // The reason sits above the composer, with the other errors.
                ContentUnavailableView("连不上 Dou", systemImage: "wifi.exclamationmark", description: Text("正在重连。"))
            }
        }
    }

    private var status: String {
        switch conversation.connection {
        case .connecting: "连接中…"
        case .online: (conversation.feishu ? "在线 · 飞书已开" : "在线 · 飞书未开") + (conversation.client?.relayed == true ? " · 经中转" : "")
        case .offline: "离线 · 正在重连"
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("连接", systemImage: "line.3.horizontal") { sheet = .account }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("后台任务", systemImage: "list.bullet.rectangle") { sheet = .tasks }
                .badge(conversation.tasks.count(where: \.isActive))
            NavigationLink(value: Screen.schedule) {
                Label("定时任务", systemImage: "clock")
            }
        }
    }

    @ViewBuilder private func content(of sheet: Sheet) -> some View {
        switch sheet {
        case .note(let reference):
            NoteView(reference: reference)
                .toolbar { CloseItem() }
        case .tasks:
            TasksView()
                .toolbar { CloseItem() }
        case .job(let key):
            RoutineView(key: key)
                .presentationDragIndicator(.visible)
        case .account:
            ConnectView(current: account, forget: {
                Account.forget()
                account = nil
            }, connected: { account = $0 })
        }
    }

    #if DEBUG
    /// Reaches a state named by `DOU_SHOW` once the conversation has loaded, so a simulator can be photographed at it without
    /// anyone tapping: `schedule`, `job` (the first job's routine), `tasks`, `account`, `note` (the newest citation) or
    /// `note:<path>:<line>`. `DOU_SEND=<text>` sends a message first, to photograph Dou thinking.
    private func rehearse() async {
        let environment = ProcessInfo.processInfo.environment
        while conversation.items.isEmpty || conversation.schedule == nil { try? await Task.sleep(for: .milliseconds(200)) }
        if let message = environment["DOU_SEND"], !message.isEmpty { _ = try? await conversation.send(message) }
        guard let show = environment["DOU_SHOW"], !show.isEmpty else { return }
        if let match = show.wholeMatch(of: /note:(.+):(\d+)/) {
            sheet = .note(NoteReference(path: String(match.1), line: Int(match.2)))
            return
        }
        switch show {
        case "schedule": path = [.schedule]
        case "job":
            path = [.schedule]
            if let job = conversation.schedule?.jobs.first { sheet = .job(job.key) }
        case "tasks": sheet = .tasks
        case "account": sheet = .account
        case "note":
            if let citation = conversation.items.last(where: { !$0.citations.isEmpty })?.citations.first {
                sheet = .note(NoteReference(path: citation.path, line: citation.line))
            }
        default: break
        }
    }
    #endif
}

extension View {
    /// In Debug, presses the button named by `DOU_TAP` a second after it appears, so a simulator runs a flow without anyone
    /// tapping (the simulator's window stays closed on Max's Mac).
    func rehearsal(_ name: String, _ action: @escaping () -> Void) -> some View {
        #if DEBUG
        task {
            guard ProcessInfo.processInfo.environment["DOU_TAP"] == name else { return }
            try? await Task.sleep(for: .seconds(1))
            action()
        }
        #else
        self
        #endif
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
