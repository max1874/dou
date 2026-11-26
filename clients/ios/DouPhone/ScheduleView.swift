import DouKit
import SwiftUI

/// The jobs in 定时任务.md as a timetable (`DESIGN.md`, "划线"), kept current by the conversation: what still comes today
/// first, then every job under how often it comes, the hour leading each row. Each opens as a routine sheet.
struct ScheduleView: View {
    let open: (Schedule.Job) -> Void
    @Environment(Conversation.self) private var conversation

    var body: some View {
        ScrollView {
            if let schedule = conversation.schedule {
                VStack(alignment: .leading, spacing: 0) {
                    if !schedule.sends {
                        Label("定时提醒经飞书发出，主 Mac 上的 Dou 连上飞书就能发。", systemImage: "bell.slash")
                            .font(.dou(13))
                            .foregroundStyle(Color.sub)
                            .padding(.bottom, 14)
                    }
                    if !schedule.errors.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("有 \(schedule.errors.count) 条定时任务写得不对，到点不会执行。跟 Dou 说一声「帮我修一下定时任务」就行。")
                                .foregroundStyle(Color.sub)
                            ForEach(schedule.errors, id: \.self) { Text($0).foregroundStyle(Color.ink) }
                        }
                        .font(.dou(13))
                        .padding(.bottom, 14)
                    }

                    let today = Schedule.today(schedule.jobs)
                    if !today.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(today.enumerated()), id: \.element.id) { index, job in
                                row(job, day: "今天", time: job.next?.clock ?? "", isLast: index == today.count - 1)
                            }
                        }
                        .padding(.horizontal, 14)
                        .background(Color.bubble, in: .rect(cornerRadius: 16))
                        // The well's rows line up with the rows of the groups under it.
                        .padding(.horizontal, -14)
                    }

                    ForEach(Schedule.timetable(schedule.jobs)) { block in
                        let rows = block.rows
                        HStack(spacing: 8) {
                            Text(block.cadence.title).fontWeight(.semibold).foregroundStyle(Color.ink)
                            Text("\(rows.count)").foregroundStyle(Color.faint).monospacedDigit()
                        }
                        .font(.dou(13.5))
                        .padding(.top, 28)
                        .padding(.bottom, 10)
                        .accessibilityAddTraits(.isHeader)
                        Rectangle().fill(Color.line).frame(height: 1)
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            self.row(row.job, day: row.slot.day, time: row.slot.time, isLast: index == rows.count - 1)
                        }
                    }

                    if !schedule.jobs.isEmpty {
                        Text("内容和时间跟 Dou 说一声就能改。")
                            .font(.dou(12.5))
                            .foregroundStyle(Color.faint)
                            .padding(.top, 24)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
        }
        .background(Color.canvas)
        .overlay {
            // Lines Dou cannot read are shown above, so the schedule is empty only without them too.
            let empty = conversation.schedule.map { $0.jobs.isEmpty && $0.errors.isEmpty }
            Group {
                switch empty {
                case nil: ProgressView()
                case true?:
                    ContentUnavailableView("没有定时任务", systemImage: "clock",
                                           description: Text("跟 Dou 说什么时候提醒你什么。"))
                case false?: EmptyView()
                }
            }
            .motion(.presence, value: empty)
        }
        .navigationTitle("定时任务")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ job: Schedule.Job, day: String, time: String, isLast: Bool) -> some View {
        Button { open(job) } label: { JobRow(job: job, day: day, time: time) }
            .buttonStyle(.surface)
            .overlay(alignment: .bottom) { if !isLast { Rectangle().fill(Color.line).frame(height: 1) } }
    }
}

/// A job in the timetable: its hour, with the day under it unless it comes every day, then what it says.
private struct JobRow: View {
    let job: Schedule.Job
    let day: String
    let time: String
    @ScaledMetric(relativeTo: .body) private var timeWidth = 92

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(time).font(.dou(15.5, .medium)).monospacedDigit()
                if !day.isEmpty { Text(day).font(.dou(12.5)).foregroundStyle(job.paused ? Color.faint : .sub) }
            }
            .frame(width: timeWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(Markdown.plainSummary(job.text)).font(.dou(15.5)).lineLimit(2).multilineTextAlignment(.leading)
                Text(job.paused ? "已暂停" : job.sends ? "提醒你" : "交给 Dou 做")
                    .font(.dou(12.5))
                    .foregroundStyle(job.sends || job.paused ? Color.faint : .sub)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(job.paused ? Color.faint : .ink)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .motion(.swap, value: job.paused)
        .contentShape(.rect)
    }
}
