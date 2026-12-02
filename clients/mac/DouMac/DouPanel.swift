import DouKit
import SwiftUI

/// Dou himself, beside the conversation, as Grok Bot's right column (`DESIGN.md`, 2026-11-30): where Grok shows the Bot's
/// screen, Dou's face and what he is doing now; then what he got done today and his 定时任务, in Grok's Routines rows. A row
/// of today scrolls the conversation to it; a job opens in this column; the 定时任务 heading opens the page of them all.
struct DouPanel: View {
    @Environment(Model.self) private var model
    @State private var showsAllToday = false

    var body: some View {
        VStack(spacing: 0) {
            Bar {
                Spacer()
                CloseButton()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Header()
                    if !today.isEmpty {
                        Heading(title: "今天")
                        ForEach(showsAllToday ? today : Array(today.prefix(6))) { Row(item: $0) }
                        if today.count > 6 {
                            Button(showsAllToday ? "收起" : "还有 \(today.count - 6) 件") { withMotion(.expand) { showsAllToday.toggle() } }
                                .buttonStyle(.plain)
                                .douFont(13)
                                .foregroundStyle(.sub)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                        }
                    }
                    if !jobs.isEmpty {
                        Button { model.select(.schedule) } label: { Heading(title: "定时任务").contentShape(.rect) }
                            .buttonStyle(.plain)
                            .help("全部定时任务")
                        ForEach(jobs) { JobRow(job: $0) }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.never)
        }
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

    /// Every job, the next to run first and the paused last, as Grok lists its Routines.
    private var jobs: [Schedule.Job] {
        (model.conversation.schedule?.jobs ?? []).sorted { ($0.paused ? .distantFuture : $0.next ?? .distantFuture) < ($1.paused ? .distantFuture : $1.next ?? .distantFuture) }
    }
}

/// The × that puts the right column away; the conversation head's display button brings it back.
struct CloseButton: View {
    @Environment(Model.self) private var model

    var body: some View {
        Button { model.showsPanel = false } label: { Image(systemName: "xmark").douFont(13) }
            .buttonStyle(.coss(.ghost, size: .icon))
            .help("收起")
            .padding(.trailing, -8)
    }
}

/// A section's name: 12/16, ink at 60 per cent, padded 8 8 6 8.
private struct Heading: View {
    let title: String

    var body: some View {
        Text(title)
            .douFont(12)
            .foregroundStyle(.sub)
            .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
            .padding(EdgeInsets(top: 8, leading: 8, bottom: 6, trailing: 8))
            .padding(.top, 12)
    }
}

/// Where Grok shows the Bot's screen, a 296 × 185 card with Dou's face, and under it the one thing to know about him now:
/// connecting, unreachable, at work on something, or there.
private struct Header: View {
    @Environment(Model.self) private var model

    var body: some View {
        let conversation = model.conversation
        VStack(spacing: 12) {
            Logo(size: 88, online: conversation.connection == .online)
                .frame(maxWidth: .infinity)
                .frame(height: 185)
                .background(.card, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.inputLine, lineWidth: 0.5))
            Group {
                if conversation.connection == .unpaired {
                    Button("这台 Mac 的配对失效了，点这里重新配对") { model.disconnectRemote() }
                        .buttonStyle(.plain)
                        .foregroundStyle(.dangerFg)
                } else {
                    Text(status)
                        .foregroundStyle(isError ? .dangerFg : .sub)
                        .lineLimit(2)
                        .contentTransition(.opacity)
                }
            }
            .douFont(13)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
        }
        .padding(.top, 1)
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
                : item.events.first ?? (names.isEmpty ? (item.verbatim ? item.text : Markdown.plainSummary(scheduled.text)).split(separator: "\n").first.map(String.init) ?? ""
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
            PanelRow(icon: entry.icon, title: entry.title, detail: "\(item.at.clock) · \(entry.detail)", hovered: hovered,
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
        let title = job.name ?? Markdown.plainSummary(job.text).split(separator: "\n").first.map(String.init) ?? job.text
        Button { model.inspect(.job(job.id)) } label: {
            PanelRow(icon: job.paused ? "pause.circle" : "clock", title: title, detail: job.paused ? "已暂停" : job.when,
                     hovered: hovered, tint: job.paused ? .sub : .ok)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// Grok's Routines row: 48 high, a 14-point icon, the title over its detail, both 13/18.
private struct PanelRow: View {
    let icon: String
    let title: String
    let detail: String
    var hovered = false
    var active = false
    var tint: Color = .sub

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(tint)
                .symbolEffect(.pulse, isActive: active)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).foregroundStyle(.ink).lineLimit(1)
                if !detail.isEmpty { Text(detail).foregroundStyle(.sub).lineLimit(1) }
            }
            .douFont(13)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minHeight: 48)
        .background(hovered ? .frameBg : .clear, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .motion(.press, value: hovered)
    }
}
