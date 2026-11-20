import DouKit
import SwiftUI

/// The search, Dou's one conversation, what it is working on, and the scheduled jobs. Selecting a job opens it in the inspector.
struct Sidebar: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        let conversation = model.conversation
        let active = conversation.items.filter(\.isActive)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.faint)
                TextField("搜索对话", text: $model.search, prompt: Text("搜索对话").foregroundStyle(.faint))
                    .textFieldStyle(.plain)
            }
            .font(.system(size: 13.5))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.selected, in: .rect(cornerRadius: 10))
            .padding([.horizontal, .bottom], 2)
            .padding(.bottom, 10)
            DouRow(last: conversation.items.last { $0.kind == .task && !$0.text.isEmpty })
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if !active.isEmpty {
                        GroupTitle("正在跑")
                        ForEach(active) { TaskRow(item: $0) }
                    }
                    if let schedule = conversation.schedule {
                        GroupTitle("定时任务")
                        ForEach(schedule.jobs) { JobRow(job: $0, isSelected: model.focus == .job($0.id)) }
                        if !schedule.errors.isEmpty {
                            Row(icon: { Image(systemName: "exclamationmark.triangle").font(.system(size: 10)) },
                                text: "\(scheduleNote) 有 \(schedule.errors.count) 行读不懂", trailing: "")
                                .foregroundStyle(.faint)
                        }
                    }
                }
            }
            .scrollIndicators(.automatic)
            ConnectionLine()
        }
        .padding(.top, 54)
        .padding([.horizontal, .bottom], 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.sidePanel)
    }
}

private struct GroupTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.faint)
            .padding(.horizontal, 10)
            .padding(.top, 16)
            .padding(.bottom, 4)
    }
}

/// Dou itself: the logo with its online dot, and the last thing it said.
private struct DouRow: View {
    @Environment(Model.self) private var model
    let last: Item?

    var body: some View {
        HStack(spacing: 10) {
            Logo(size: 36, online: model.conversation.connection == .online)
            VStack(alignment: .leading, spacing: 2) {
                Text("Dou").font(.system(size: 14, weight: .semibold))
                if let last {
                    Text(last.summary).font(.system(size: 12)).foregroundStyle(.sub).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let last {
                Text(last.at.clock).font(.system(size: 11)).foregroundStyle(.faint).frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .background(.selected, in: .rect(cornerRadius: 12))
    }
}

/// One row of the sidebar's groups: an icon, its text, and a short note on the right.
private struct Row<Icon: View>: View {
    @ViewBuilder var icon: Icon
    let text: String
    let trailing: String
    var isSelected = false

    var body: some View {
        HStack(spacing: 9) {
            icon.frame(width: 16)
            Text(text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(trailing).font(.system(size: 11)).foregroundStyle(.faint).monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(isSelected ? .selected : .clear, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
    }
}

/// A task Dou is working on or has queued, with how long ago it was asked.
private struct TaskRow: View {
    let item: Item

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Row(icon: {
                if item.status == .queued {
                    Image(systemName: "clock").font(.system(size: 10)).foregroundStyle(.sub)
                } else {
                    ProgressView().controlSize(.mini)
                }
            }, text: "#\(item.task ?? 0) \(item.prompt)",
               trailing: item.status == .queued ? "排队中" : "\(max(0, Int(context.date.timeIntervalSince(item.at)))) s")
        }
        .help(item.background ? "在后台进行" : "在对话里进行")
        .accessibilityElement(children: .combine)
    }
}

private struct JobRow: View {
    @Environment(Model.self) private var model
    let job: Schedule.Job
    let isSelected: Bool

    var body: some View {
        Button { model.inspect(.job(job.id)) } label: {
            Row(icon: {
                Image(systemName: job.paused ? "pause.fill" : "clock").font(.system(size: 10)).foregroundStyle(.sub)
            }, text: job.text, trailing: job.paused ? "已暂停" : job.next?.monthDay ?? "", isSelected: isSelected)
            .foregroundStyle(job.paused ? .faint : .ink)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Whether the window reaches Dou, and whether Dou's Feishu entrance is on; beside it, the way to pair a phone, which the
/// app menu alone hid (Max, 2026-11-20: "哪里有连接到手机").
private struct ConnectionLine: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let conversation = model.conversation
        let (color, text): (Color, String) = switch conversation.connection {
        case .connecting: (.orange, "正在连接 Dou…")
        case .online: (.ok, "Dou 在线 · " + (conversation.feishu ? "飞书已开" : "飞书没开"))
        case .offline(let reason): (.red, "连不上 Dou：\(reason)")
        }
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).lineLimit(2)
            Spacer(minLength: 0)
            Button { openWindow(id: "pair") } label: { Image(systemName: "iphone") }
                .buttonStyle(.borderless)
                .help("连接手机…")
                .accessibilityLabel("连接手机")
        }
        .font(.system(size: 12))
        .foregroundStyle(.sub)
        .help(text)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}
