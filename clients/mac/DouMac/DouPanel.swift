import DouKit
import SwiftUI

/// Dou himself, beside the conversation (`DESIGN.md`, "大刀阔斧"; after Grok Bot's and Muse's right columns): his face and what
/// he is doing now, what he got done today, and what he will do next. A row of today scrolls the conversation to it; a row of
/// next opens the job.
struct DouPanel: View {
    @Environment(Model.self) private var model
    @State private var showsAllToday = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Header()
                    .padding(.bottom, 22)
                if !today.isEmpty {
                    Heading("今天")
                }
                ForEach(showsAllToday ? today : Array(today.prefix(6))) { item in
                    Row(item: item)
                }
                if today.count > 6 {
                    Button(showsAllToday ? "收起" : "还有 \(today.count - 6) 件") { withMotion(.expand) { showsAllToday.toggle() } }
                        .buttonStyle(.plain)
                        .douFont(12.5)
                        .foregroundStyle(.sub)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                }
                if !next.isEmpty {
                    Heading("接下来").padding(.top, today.isEmpty ? 0 : 20)
                    ForEach(next) { job in
                        JobRow(job: job)
                    }
                }
                Button { model.select(.schedule) } label: {
                    HStack(spacing: 4) {
                        Text("全部定时任务")
                        Image(systemName: "chevron.right").douFont(9.5, weight: .semibold)
                    }
                    .douFont(12.5)
                    .foregroundStyle(.sub)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
                .padding(.top, 10)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.never)
        .background(.sidePanel)
    }

    /// What Dou got done today that outlasts the conversation, newest first: a note changed, a job added, background work
    /// finished. What was only said is in the conversation beside it (Max, 2026-11-30, on a list repeating it: "这有什么意义").
    private var today: [Item] {
        let day = Date.now.beijingDay
        return model.conversation.items
            .filter { $0.at.beijingDay == day && (!$0.changes.isEmpty || !$0.events.isEmpty || $0.background && $0.status == .done) }
            .reversed()
    }

    private var next: [Schedule.Job] {
        let jobs = model.conversation.schedule?.jobs ?? []
        return Array(jobs.filter { !$0.paused && $0.next != nil }.sorted { $0.next! < $1.next! }.prefix(5))
    }
}

private struct Heading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).douFont(13, weight: .semibold).foregroundStyle(.ink).padding(.horizontal, 4).padding(.bottom, 6)
    }
}

/// Dou's face, his name, and the one thing to know about him now: connecting, unreachable, at work on something, or there.
private struct Header: View {
    @Environment(Model.self) private var model

    var body: some View {
        let conversation = model.conversation
        HStack(spacing: 12) {
            Logo(size: 52, online: conversation.connection == .online)
            VStack(alignment: .leading, spacing: 3) {
                Text("Dou").douFont(18, weight: .semibold)
                if conversation.connection == .unpaired {
                    Button("这台 Mac 的配对失效了，点这里重新配对") { model.disconnectRemote() }
                        .buttonStyle(.plain)
                        .douFont(12.5)
                        .foregroundStyle(.dangerFg)
                } else {
                    Text(status)
                        .douFont(12.5)
                        .foregroundStyle(isError ? .dangerFg : .sub)
                        .lineLimit(2)
                        .contentTransition(.opacity)
                }
            }
        }
        .padding(.horizontal, 4)
        .motion(.swap, value: status)
    }

    private var isError: Bool {
        if case .offline = model.conversation.connection { true } else { false }
    }

    private var status: String {
        let conversation = model.conversation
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
            return "\(doing)：\(Entry(shown, jobs: conversation.schedule?.jobs ?? []).title)\(more)"
        }
    }
}

/// How a piece of today reads in the panel: a title, what came of it, and an icon for what kind of thing it was.
private struct Entry {
    let title: String
    let detail: String
    let icon: String

    init(_ item: Item, jobs: [Schedule.Job]) {
        let names = item.changes.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
        let scheduled = Scheduled(item, jobs: jobs)
        // A reminder without a name in 定时任务 is known by what it says.
        let unnamed = item.kind == .notice && scheduled.name == "定时提醒"
        if item.entrance == .schedule {
            title = unnamed ? Markdown.plainSummary(scheduled.text).split(separator: "\n").first.map(String.init) ?? scheduled.name
                : scheduled.name
        } else {
            let words = item.words.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            title = words ?? (item.files.isEmpty ? "发了图片" : "发了文件")
        }
        detail = switch item.status {
        case .queued: "排着队"
        case .running: item.background ? "在后台做" : "在做"
        case .stopped: "已停止"
        case .unfinished: "没做完"
        case .done:
            unnamed ? "提醒了你"
                : item.events.first ?? (names.isEmpty ? Markdown.plainSummary(scheduled.text).split(separator: "\n").first.map(String.init) ?? ""
                : "改了 " + names.joined(separator: "、"))
        }
        icon = switch (item.status, item.kind) {
        case (.running, _), (.queued, _): "ellipsis"
        case (.unfinished, _): "exclamationmark.triangle"
        case (_, .notice): "bell"
        default: !names.isEmpty ? "doc.text" : item.entrance == .schedule ? "clock" : "bubble.left"
        }
    }
}

private struct Row: View {
    @Environment(Model.self) private var model
    let item: Item
    @State private var hovered = false

    var body: some View {
        let entry = Entry(item, jobs: model.conversation.schedule?.jobs ?? [])
        Button { model.reveal(item) } label: {
            PanelRow(icon: entry.icon, title: entry.title, detail: entry.detail, time: item.at.clock, hovered: hovered,
                     active: item.isActive)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .contextMenu {
            if item.isActive {
                Button("停止", systemImage: "stop.fill") { Task { await model.stop(item) } }
            }
        }
    }
}

private struct JobRow: View {
    @Environment(Model.self) private var model
    let job: Schedule.Job
    @State private var hovered = false

    var body: some View {
        let next = job.next ?? .now
        let day = next.beijingDay == Date.now.beijingDay ? "今天"
            : next.beijingDay == Date.now.addingTimeInterval(86_400).beijingDay ? "明天"
            : "\(next.dayHeading.name) \(next.dayHeading.detail)"
        let title = job.name ?? Markdown.plainSummary(job.text).split(separator: "\n").first.map(String.init) ?? job.text
        Button { model.inspect(.job(job.id)) } label: {
            PanelRow(icon: job.action == "做" ? "clock" : "bell", title: title, detail: day, time: next.clock, hovered: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct PanelRow: View {
    let icon: String
    let title: String
    let detail: String
    let time: String
    var hovered = false
    var active = false

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .douFont(13)
                .foregroundStyle(.sub)
                .symbolEffect(.pulse, isActive: active)
                .frame(width: 30, height: 30)
                .background(.frameBg, in: .rect(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).douFont(13.5, weight: .medium).foregroundStyle(.ink).lineLimit(1)
                if !detail.isEmpty {
                    Text(detail).douFont(12).foregroundStyle(.sub).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            Text(time).douFont(12).foregroundStyle(.sub).monospacedDigit()
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .background(hovered ? .selected : .clear, in: .rect(cornerRadius: 10, style: .continuous))
        .contentShape(.rect)
        .motion(.press, value: hovered)
    }
}
