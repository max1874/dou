import DouKit
import SwiftUI

/// Dou himself, behind his face in the top-left: the phone's form of his column beside the conversation on the Mac
/// (`DESIGN.md`, "大刀阔斧"). His face and the one thing to know about him now, what got done today, and what comes next. A
/// row of today goes back to it in the conversation; a row of next opens the job.
struct DouView: View {
    @Environment(Conversation.self) private var conversation
    let reveal: (Item) -> Void
    let openJob: (Schedule.Job) -> Void
    let showSchedule: () -> Void
    let showConnection: () -> Void
    @State private var showsAllToday = false

    var body: some View {
        let jobs = conversation.schedule?.jobs ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Header(showConnection: showConnection)
                    .padding(.bottom, 26)
                if !today.isEmpty {
                    Heading("今天")
                    ForEach(showsAllToday ? today : Array(today.prefix(6))) { item in
                        Button { reveal(item) } label: {
                            PanelRow(icon: item.icon, title: item.title(jobs: jobs), detail: item.outcome, time: item.at.clock)
                        }
                        .buttonStyle(.surface)
                    }
                    if today.count > 6 {
                        Button(showsAllToday ? "收起" : "还有 \(today.count - 6) 件") { withMotion(.expand) { showsAllToday.toggle() } }
                            .font(.dou(14))
                            .foregroundStyle(Color.sub)
                            .frame(minHeight: 44)
                    }
                }
                if !next.isEmpty {
                    Heading("接下来").padding(.top, today.isEmpty ? 0 : 20)
                    ForEach(next) { job in
                        Button { openJob(job) } label: { JobRow(job: job) }
                            .buttonStyle(.surface)
                    }
                }
                Button(action: showSchedule) {
                    HStack(spacing: 4) {
                        Text("全部定时任务")
                        Image(systemName: "chevron.right").font(.dou(10.5, .semibold))
                    }
                    .font(.dou(14))
                    .foregroundStyle(Color.sub)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
                NavigationLink {
                    MailWatchView()
                } label: {
                    Label("新邮件提醒", systemImage: "envelope").font(.dou(15, .medium))
                        .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .background(Color.canvas)
        .toolbar {
            CloseItem()
            ToolbarItem(placement: .primaryAction) { Button("连接", action: showConnection) }
        }
    }

    /// What got done today, newest first: what left something outside the conversation (a note changed, a job added, a
    /// background task finished), the same on every platform.
    private var today: [Item] {
        let day = Date.now.beijingDay
        return conversation.items
            .filter { $0.at.beijingDay == day && (!$0.changes.isEmpty || !$0.events.isEmpty || ($0.background && $0.status == .done)) }
            .reversed()
    }

    private var next: [Schedule.Job] {
        let jobs = conversation.schedule?.jobs ?? []
        return Array(jobs.filter { !$0.paused && $0.next != nil }.sorted { $0.next! < $1.next! }.prefix(5))
    }
}

private struct Heading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.dou(14, .semibold))
            .foregroundStyle(Color.ink)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Dou's face, his name, and the one thing to know about him now: connecting, unreachable, at work on something, or there.
/// Work in the background opens the list of it, where it can be stopped.
private struct Header: View {
    @Environment(Conversation.self) private var conversation
    let showConnection: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Logo(size: 56, online: conversation.connection == .online)
            VStack(alignment: .leading, spacing: 3) {
                Text("Dou").font(.dou(20, .semibold)).foregroundStyle(Color.ink)
                Group {
                    if conversation.connection == .unpaired {
                        Button("这台 iPhone 的配对失效了，点这里重新配对", action: showConnection)
                            .foregroundStyle(Color.danger)
                    } else if conversation.items.contains(where: { $0.background && $0.isActive }) {
                        NavigationLink {
                            TasksView()
                        } label: {
                            HStack(spacing: 4) {
                                Text(status).lineLimit(2).multilineTextAlignment(.leading)
                                Image(systemName: "chevron.right").font(.dou(10.5, .semibold))
                            }
                        }
                        .foregroundStyle(Color.sub)
                    } else {
                        Text(status)
                            .foregroundStyle(isError ? Color.danger : .sub)
                            .lineLimit(2)
                    }
                }
                .font(.dou(14))
                .contentTransition(.opacity)
            }
        }
        .motion(.swap, value: status)
    }

    private var isError: Bool {
        if case .offline = conversation.connection { true } else { false }
    }

    private var status: String {
        switch conversation.connection {
        case .connecting: return "正在连接…"
        case .offline(let reason): return "连不上：\(reason)"
        case .unpaired: return ""
        case .online:
            let active = conversation.items.filter(\.isActive)
            // What he is working on, before what waits for it.
            guard let shown = active.last(where: { $0.status == .running }) ?? active.last else {
                return "在线 · " + (conversation.feishu ? "飞书已开" : "飞书没开")
            }
            let doing = shown.status == .queued ? "排着队" : shown.background ? "在后台做" : "在做"
            let more = active.count > 1 ? " · 还有 \(active.count - 1) 件" : ""
            return "\(doing)：\(shown.title(jobs: conversation.schedule?.jobs ?? []))\(more)"
        }
    }
}

private struct JobRow: View {
    let job: Schedule.Job

    var body: some View {
        let next = job.next ?? .now
        let day = next.beijingDay == Date.now.beijingDay ? "今天"
            : next.beijingDay == Date.now.addingTimeInterval(86_400).beijingDay ? "明天"
            : "\(next.dayHeading.name) \(next.dayHeading.detail)"
        PanelRow(icon: job.sends ? "bell" : "clock", title: job.name ?? Markdown.plainSummary(job.text).firstLine ?? job.text,
                 detail: day, time: next.clock)
    }
}

private struct PanelRow: View {
    let icon: String
    let title: String
    let detail: String
    let time: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.dou(14))
                .foregroundStyle(Color.sub)
                .frame(width: 34, height: 34)
                .background(Color.card, in: .rect(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.dou(15, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                if !detail.isEmpty {
                    Text(detail).font(.dou(13)).foregroundStyle(Color.sub).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(time).font(.dou(13)).foregroundStyle(Color.sub).monospacedDigit()
        }
        .padding(.vertical, 7)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

extension Item {
    /// What a piece of Dou's day is called: the first line of what Max asked, or for something that came round on its own,
    /// its job's name; a reminder without a name in 定时任务 is known by what it says.
    func title(jobs: [Schedule.Job]) -> String {
        guard entrance == .schedule else {
            return words.firstLine ?? (!images.isEmpty ? "发了图片" : !files.isEmpty ? "发了文件" : "说了一句")
        }
        let scheduled = Scheduled(self, jobs: jobs)
        let unnamed = kind == .notice && scheduled.name == "定时提醒"
        return unnamed ? Markdown.plainSummary(scheduled.text).firstLine ?? scheduled.name : scheduled.name
    }

    /// What came of it: what the change did, else the notes it changed, else the first line of the reply.
    fileprivate var outcome: String {
        events.first
            ?? (changes.isEmpty ? (verbatim ?? Markdown.plainSummary(text)).firstLine ?? "" : "改了 " + changes.map(\.noteName).joined(separator: "、"))
    }

    fileprivate var icon: String {
        !changes.isEmpty ? "doc.text" : entrance == .schedule ? "clock" : "bubble.left"
    }
}

private extension String {
    var firstLine: String? {
        split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
    }
}
