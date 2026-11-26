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

/// A day of the conversation begins: its name, then a rule to the edge.
private struct DayHeading: View {
    let day: Date

    var body: some View {
        let label = day.dayHeading
        HStack(spacing: 8) {
            Text(label.name).fontWeight(.semibold).foregroundStyle(Color.ink)
            Text(label.detail).foregroundStyle(Color.faint)
            Rectangle().fill(Color.line).frame(height: 1).padding(.leading, 6)
        }
        .font(.dou(13.5))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Dou's one conversation, whichever entrance each message came from, read as one dated record.
struct ConversationView: View {
    @Binding var account: Account?
    @Environment(Conversation.self) private var conversation
    @State private var path: [Screen] = []
    @State private var sheet: Sheet?
    @State private var position = ScrollPosition(idType: Item.ID.self)

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    let items = conversation.items
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        // One view per message, so the scroll position still follows messages.
                        VStack(alignment: .leading, spacing: 24) {
                            if item.at.timeIntervalSince1970 > 0, index == 0 || items[index - 1].at.beijingDay != item.at.beijingDay {
                                DayHeading(day: item.at)
                            }
                            ItemView(item: item) { sheet = .note($0) }
                        }
                    }
                }
                .scrollTargetLayout()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 20)
            }
            // Opens at the newest message and stays there while a reply streams in.
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            // Earlier conversation, from every 频道 as shown here, loads as Max scrolls up to the oldest message, or at once
            // when what is loaded does not fill the screen.
            .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.minY < 80 } action: { _, atTop in
                if atTop, conversation.hasMoreHistory(in: Conversation.everywhere), !conversation.loadingOlder {
                    Task { await conversation.loadOlder(in: Conversation.everywhere) }
                }
            }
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
            .safeAreaBar(edge: .bottom) { Composer(showTasks: { sheet = .tasks }, showConnection: { sheet = .account }) }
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

    private enum Placeholder { case waiting, unpaired, welcome }

    private var placeholderKind: Placeholder? {
        guard conversation.items.isEmpty else { return nil }
        return switch conversation.connection {
        case .connecting, .offline: .waiting
        case .unpaired: .unpaired
        case .online: .welcome
        }
    }

    private var placeholder: some View {
        Group {
            switch placeholderKind {
            // Why it is not connected sits above the composer; saying it here too would be twice.
            case .waiting: ProgressView()
            // Waiting would never end: only pairing again helps, so the way to it is right here.
            case .unpaired:
                VStack(spacing: 12) {
                    Text("这台设备的配对失效了").font(.dou(15)).foregroundStyle(Color.sub)
                    Button("重新配对") { sheet = .account }.buttonStyle(.primaryPill)
                }
            case .welcome:
                // An empty conversation is the one place Dou's portrait shows large.
                VStack(spacing: 0) {
                    Logo(size: 80)
                    Text("Dou").font(.dou(20, .semibold)).foregroundStyle(Color.ink).padding(.top, 14)
                    Text("跟 Dou 说点什么，或者让它记下来。").font(.dou(14)).foregroundStyle(Color.sub).padding(.top, 6)
                }
            case nil: EmptyView()
            }
        }
        .motion(.presence, value: placeholderKind)
    }

    private var status: String {
        switch conversation.connection {
        case .connecting: "正在连接…"
        case .online: conversation.feishu ? "在线 · 飞书已开" : "在线 · 飞书没开"
        case .offline: "连不上 · 正在重连"
        case .unpaired: "配对失效了"
        }
    }

    /// No title over the conversation (`DESIGN.md`): Dou's face, which holds the connection and the background
    /// tasks, and the schedule.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Text("Dou · \(status)")
                Button("后台任务", systemImage: "square.stack") { sheet = .tasks }
                Button("连接", systemImage: "link") { sheet = .account }
            } label: {
                Logo(size: 30, online: conversation.connection == .online)
            }
            .accessibilityLabel("Dou · \(status)")
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .topBarTrailing) {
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
    /// anyone tapping: `schedule`, `job` (the first job's routine, or with `job:<text>` the job that contains it), `tasks`, `account`, `note` (the newest citation) or
    /// `note:<path>:<line>`. `DOU_SEND=<text>` sends a message first, to photograph Dou thinking; `DOU_SCROLL=<text>` scrolls to the
    /// first message that contains it.
    private func rehearse() async {
        let environment = ProcessInfo.processInfo.environment
        while conversation.items.isEmpty || conversation.schedule == nil { try? await Task.sleep(for: .milliseconds(200)) }
        if let message = environment["DOU_SEND"], !message.isEmpty { _ = try? await conversation.send(message) }
        if let text = environment["DOU_SCROLL"], let item = conversation.items.first(where: { $0.prompt.contains(text) }) {
            position.scrollTo(id: item.id, anchor: .top)
        }
        guard let show = environment["DOU_SHOW"], !show.isEmpty else { return }
        if let match = show.wholeMatch(of: /note:(.+):(\d+)/) {
            sheet = .note(NoteReference(path: String(match.1), line: Int(match.2)))
            return
        }
        if show.hasPrefix("job") {
            let text = show.dropFirst(4)
            path = [.schedule]
            if let job = conversation.schedule?.jobs.first(where: { text.isEmpty || $0.text.contains(text) }) { sheet = .job(job.key) }
            return
        }
        switch show {
        case "schedule": path = [.schedule]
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
