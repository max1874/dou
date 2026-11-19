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
    case job(Schedule.Job)
}

/// The one sheet the conversation may show at a time.
enum Sheet: Hashable, Identifiable {
    case note(NoteReference)
    case tasks
    case account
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
                VStack(alignment: .leading, spacing: 32) {
                    ForEach(conversation.items) { item in
                        ItemView(item: item) { sheet = .note($0) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
            // Opens at the newest message and stays there while a reply streams in.
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .background { Color.canvas.ignoresSafeArea() }
            .overlay { placeholder }
            .safeAreaBar(edge: .bottom) { Composer() }
            .navigationTitle("对话")
            .navigationSubtitle(status)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .schedule: ScheduleView()
                case .job(let job): JobView(job: job) { sheet = .note($0) }
                }
            }
            .sheet(item: $sheet) { sheet in
                NavigationStack { content(of: sheet) }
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
                ContentUnavailableView("还没有对话", systemImage: "bubble.left.and.text.bubble.right",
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
        case .online: conversation.feishu ? "在线 · 飞书已开" : "在线 · 飞书未开"
        case .offline: "离线 · 正在重连"
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("连接", systemImage: "gearshape") { sheet = .account }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if !conversation.tasks.isEmpty {
                Button("后台任务", systemImage: "square.stack") { sheet = .tasks }
                    .badge(conversation.tasks.count(where: \.isActive))
            }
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
        case .account:
            ConnectView(current: account, forget: {
                Account.forget()
                account = nil
            }, connected: { account = $0 })
        }
    }

    #if DEBUG
    /// Opens a screen named by `DOU_SHOW` once the conversation has loaded, so a simulator can be photographed at it
    /// without anyone tapping: `schedule`, `job`, `tasks`, `account`, `note` (the newest citation) or `note:<path>:<line>`.
    private func rehearse() async {
        guard let show = ProcessInfo.processInfo.environment["DOU_SHOW"], !show.isEmpty else { return }
        while conversation.items.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
        if let match = show.wholeMatch(of: /note:(.+):(\d+)/) {
            sheet = .note(NoteReference(path: String(match.1), line: Int(match.2)))
            return
        }
        switch show {
        case "schedule": path = [.schedule]
        case "job":
            if let job = try? await conversation.client?.schedule().jobs.first { path = [.schedule, .job(job)] }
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

/// The standard close button of a sheet.
struct CloseItem: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(role: .close) { dismiss() }
        }
    }
}
