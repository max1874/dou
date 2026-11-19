import DouKit
import SwiftUI

/// The jobs in 定时任务.md, read from the service; they change by asking Dou in the conversation.
struct ScheduleView: View {
    @Environment(Conversation.self) private var conversation
    @State private var schedule: Schedule?
    @State private var error: String?

    var body: some View {
        List {
            if let schedule {
                if !schedule.sends {
                    Label("这个 Dou 的飞书没开，到点的「发」不会发出去。", systemImage: "bell.slash")
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach(schedule.jobs) { job in
                        NavigationLink(value: Screen.job(job)) { JobRow(job: job) }
                    }
                } footer: {
                    Text("要加、改或停一条，在对话里告诉 Dou。")
                }
                if !schedule.errors.isEmpty {
                    Section("读不懂、不会执行的行") {
                        ForEach(schedule.errors, id: \.self) { Text($0).font(.callout) }
                    }
                }
            }
        }
        .overlay {
            if let error {
                ContentUnavailableView("读不到定时任务", systemImage: "exclamationmark.circle", description: Text(error))
            } else if schedule == nil {
                ProgressView()
            } else if schedule?.jobs.isEmpty == true {
                ContentUnavailableView("没有定时任务", systemImage: "clock",
                                       description: Text("在对话里告诉 Dou 什么时候提醒你什么。"))
            }
        }
        .navigationTitle("定时任务")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let client = conversation.client else { return }
        do {
            schedule = try await client.schedule()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct JobRow: View {
    let job: Schedule.Job

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(job.text).lineLimit(2)
            Text(details).font(.subheadline).foregroundStyle(.secondary)
        }
        .opacity(job.paused ? 0.5 : 1)
    }

    private var details: String {
        var parts = [job.when, job.action]
        if job.paused {
            parts.append("已暂停")
        } else if let next = job.next {
            parts.append("下次 \(next.formatted(.dateTime.month().day().weekday()))")
        }
        return parts.joined(separator: " · ")
    }
}

/// One job in full: what it does, when, when it last fired, and its line in the note.
struct JobView: View {
    let job: Schedule.Job
    let open: (NoteReference) -> Void

    var body: some View {
        List {
            Section("内容") {
                Text(job.text).textSelection(.enabled)
            }
            Section {
                LabeledContent("时间", value: job.when)
                LabeledContent("动作", value: job.action == "发" ? "发：原样发到飞书" : "做：交给 Dou 当一条消息")
                LabeledContent("状态", value: job.paused ? "已暂停" : "开着")
                LabeledContent("下次", value: job.paused ? "—" : job.next?.formatted(.dateTime.month().day().weekday().hour().minute()) ?? "—")
                LabeledContent("上次", value: job.fired?.formatted(.dateTime.month().day().hour().minute()) ?? "还没到过点")
            }
            Section {
                Button { open(NoteReference(path: "定时任务.md", line: job.line)) } label: {
                    LabeledContent("定时任务.md", value: "第 \(job.line) 行")
                }
                .foregroundStyle(.primary)
            } footer: {
                Text("定时任务记在 ~/AI 的 定时任务.md 里，不在这里改：在对话里告诉 Dou 就行。")
            }
        }
        .navigationTitle(job.text)
        .navigationBarTitleDisplayMode(.inline)
    }
}
