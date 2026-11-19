import DouKit
import SwiftUI

/// The jobs in 定时任务.md, kept current by the conversation; each opens as a routine sheet.
struct ScheduleView: View {
    let open: (Schedule.Job) -> Void
    @Environment(Conversation.self) private var conversation

    var body: some View {
        List {
            // Plain rows only: a plain list's section headers and footers are drawn on black in dark mode.
            if let schedule = conversation.schedule {
                Group {
                    if !schedule.sends {
                        Label("这个 Dou 的飞书没开，到点的「发」不会发出去。", systemImage: "bell.slash")
                            .font(.dou(13))
                            .foregroundStyle(Color.sub)
                    }
                    ForEach(schedule.jobs) { job in
                        Button { open(job) } label: { JobRow(job: job) }
                    }
                    Text("内容和时间在对话里告诉 Dou 改。")
                        .font(.dou(12))
                        .foregroundStyle(Color.faint)
                        .listRowSeparator(.hidden)
                    if !schedule.errors.isEmpty {
                        Text("读不懂、不会执行的行").font(.dou(12)).foregroundStyle(Color.sub)
                        ForEach(schedule.errors, id: \.self) { Text($0).font(.dou(13)) }
                    }
                }
                .listRowBackground(Color.canvas)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.canvas)
        .overlay {
            if conversation.schedule == nil {
                ProgressView()
            } else if conversation.schedule?.jobs.isEmpty == true {
                ContentUnavailableView("没有定时任务", systemImage: "clock",
                                       description: Text("在对话里告诉 Dou 什么时候提醒你什么。"))
            }
        }
        .navigationTitle("定时任务")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A job as the Mac's sidebar shows it: its text, when, and the next date, dimmed while paused.
private struct JobRow: View {
    let job: Schedule.Job

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: job.paused ? "pause" : "clock").foregroundStyle(Color.sub)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.text).font(.dou(14)).lineLimit(2)
                Text(job.when).font(.dou(12)).foregroundStyle(Color.sub)
            }
            Spacer(minLength: 8)
            Text(job.paused ? "已暂停" : job.next?.monthAndDay ?? "")
                .font(.dou(11))
                .foregroundStyle(Color.faint)
        }
        .foregroundStyle(Color.ink)
        .opacity(job.paused ? 0.5 : 1)
        .contentShape(.rect)
    }
}
