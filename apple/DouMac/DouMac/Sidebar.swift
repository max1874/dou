import DouKit
import SwiftUI

/// The one conversation, what Dou is working on, and the scheduled jobs. Selecting a task or a job inspects it.
struct Sidebar: View {
    @Environment(Model.self) private var model

    private enum Row: Hashable {
        case conversation, task(Item.ID), job(Schedule.Job.ID)
    }

    private var selection: Binding<Row?> {
        Binding {
            switch model.focus {
            case .task(let id): .task(id)
            case .job(let key): .job(key)
            default: .conversation
            }
        } set: { row in
            switch row {
            case .task(let id): model.inspect(.task(id))
            case .job(let key): model.inspect(.job(key))
            default: if case .note = model.focus {} else { model.focus = nil }
            }
        }
    }

    var body: some View {
        let items = model.conversation.items
        let active = items.filter(\.isActive)
        List(selection: selection) {
            ConversationRow(last: items.last).tag(Row.conversation)
            if !active.isEmpty {
                Section("进行中") {
                    ForEach(active) { TaskRow(item: $0).tag(Row.task($0.id)) }
                }
            }
            Section("定时任务") {
                if let schedule = model.schedule {
                    ForEach(schedule.jobs) { JobRow(job: $0).tag(Row.job($0.id)) }
                    if !schedule.errors.isEmpty {
                        Label("\(scheduleNote) 有 \(schedule.errors.count) 行读不懂", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    }
                    if schedule.jobs.isEmpty && schedule.errors.isEmpty {
                        Text("没有定时任务").foregroundStyle(.secondary)
                    }
                } else if let error = model.scheduleError {
                    Text(error).foregroundStyle(.secondary)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { ConnectionLine() }
    }
}

private struct ConversationRow: View {
    let last: Item?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("对话").foregroundStyle(.primary)
                    Spacer()
                    if let last { Text(last.at.day).font(.caption).foregroundStyle(.secondary) }
                }
                if let last {
                    Text(last.text.isEmpty ? last.prompt : last.text)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        } icon: {
            Image(systemName: "bubble.left.and.text.bubble.right")
        }
    }
}

private struct TaskRow: View {
    let item: Item

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.prompt).lineLimit(1).foregroundStyle(.primary)
                Text(item.status == .queued ? "排队中" : item.background ? "后台进行中" : "对话里进行中")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            if item.status == .queued { Image(systemName: "clock") } else { ProgressView().controlSize(.small) }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct JobRow: View {
    let job: Schedule.Job

    var body: some View {
        Label {
            HStack {
                Text(job.text).lineLimit(1)
                Spacer()
                Text(job.paused ? "已暂停" : job.next?.day ?? "")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        } icon: {
            Image(systemName: job.paused ? "pause.circle" : "clock")
        }
        .foregroundStyle(job.paused ? .secondary : .primary)
    }
}

/// Whether the window reaches Dou, and whether Dou's Feishu entrance is on.
private struct ConnectionLine: View {
    @Environment(Model.self) private var model

    var body: some View {
        let conversation = model.conversation
        let (color, text): (Color, String) = switch conversation.connection {
        case .connecting: (.orange, "正在连接 Dou…")
        case .online: (.green, "已连上 Dou")
        case .offline(let reason): (.red, "连不上 Dou：\(reason)")
        }
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text + (conversation.connection == .online ? (conversation.feishu ? " · 飞书已开" : " · 飞书没开") : ""))
                .lineLimit(2)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .help(text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
