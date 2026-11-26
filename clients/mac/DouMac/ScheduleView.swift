import DouKit
import SwiftUI

/// Dou's scheduled jobs as a timetable (`DESIGN.md`, "划线"): what still comes today first, then every job under how often
/// it comes, the hour leading each row so a column of them reads down like a timetable. Clicking a row opens the job.
struct ScheduleView: View {
    @Environment(Model.self) private var model
    @State private var filter: Filter = .all
    @State private var query = ""

    private enum Filter: String, CaseIterable {
        case all = "全部"
        case active = "已启用"
        case paused = "已暂停"
    }

    private var jobs: [Schedule.Job] { model.conversation.schedule?.jobs ?? [] }
    private var pausedCount: Int { jobs.count { $0.paused } }
    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    // With nothing paused, every job is both "all" and "enabled": the filter would have nothing to tell apart.
    private var activeFilter: Filter { pausedCount > 0 ? filter : .all }

    private var visibleJobs: [Schedule.Job] {
        jobs.filter { job in
            switch activeFilter {
            case .all: break
            case .active: if job.paused { return false }
            case .paused: if !job.paused { return false }
            }
            return search.isEmpty || job.text.localizedCaseInsensitiveContains(search) || job.when.localizedCaseInsensitiveContains(search)
        }
    }

    /// What still comes today, soonest first: shown while looking at everything, not while searching or filtering.
    private var today: [Schedule.Job] {
        guard search.isEmpty, activeFilter == .all else { return [] }
        return Schedule.today(jobs)
    }

    var body: some View {
        let visible = visibleJobs
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: "定时任务", detail: jobs.isEmpty ? nil : "\(jobs.count) 件") {
                    if !jobs.isEmpty {
                        CossSearchField(placeholder: "找一件", text: $query).frame(width: 190)
                    }
                }

                if pausedCount > 0 {
                    CossSegmentedControl(options: Filter.allCases, selection: $filter) { option in
                        switch option {
                        case .all: option.rawValue
                        case .active: "\(option.rawValue) \(jobs.count - pausedCount)"
                        case .paused: "\(option.rawValue) \(pausedCount)"
                        }
                    }
                    .padding(.top, 16)
                }

                if let errors = model.conversation.schedule?.errors, !errors.isEmpty {
                    Label("有 \(errors.count) 条定时任务写得不对，到点不会执行。跟 Dou 说一声「帮我修一下定时任务」就行。", systemImage: "exclamationmark.triangle")
                        .douFont(13)
                        .foregroundStyle(.warningFg)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.warning.opacity(0.1), in: .rect(cornerRadius: 12, style: .continuous))
                        .padding(.top, 18)
                }

                if model.conversation.schedule == nil {
                    // Not heard from Dou yet: "no jobs" would be a claim nobody has checked.
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在连接 Dou…").douFont(12.5).foregroundStyle(.sub)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 320)
                } else if visible.isEmpty {
                    CossEmpty(
                        title: jobs.isEmpty ? "还没有定时任务" : "没有找到这样的定时任务",
                        icon: "clock",
                        description: jobs.isEmpty ? "在对话里告诉 Dou 要定什么提醒或任务即可。" : "换个说法再找找。"
                    )
                    .frame(height: 320)
                } else {
                    if !today.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(today.enumerated()), id: \.element.id) { index, job in
                                JobRow(job: job, day: "今天", time: job.next?.clock ?? "", dayWidth: 46, isLast: index == today.count - 1)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                        .background(.bubble, in: .rect(cornerRadius: 14, style: .continuous))
                        // The well's rows line up with the rows of the groups under it.
                        .padding(.horizontal, -16)
                        .padding(.top, 22)
                    }

                    ForEach(Schedule.timetable(visible)) { block in
                        let (cadence, rows) = (block.cadence, block.rows)
                        HStack(spacing: 8) {
                            Text(cadence.title).fontWeight(.semibold)
                            Text("\(rows.count)").foregroundStyle(.faint).monospacedDigit()
                        }
                        .douFont(13)
                        .padding(.top, 28)
                        .padding(.bottom, 10)
                        CossSeparator()
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            JobRow(job: row.job, day: row.slot.day, time: row.slot.time, dayWidth: cadence.dayWidth, isLast: index == rows.count - 1)
                        }
                    }
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 26)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
        .motion(.swap, value: pausedCount > 0)
    }
}

private extension Schedule.Cadence {
    /// Room for the day in front of the hour: none for a job that comes every day.
    var dayWidth: CGFloat { [0, 46, 46, 104, 104][rawValue] }
}

private struct JobRow: View {
    @Environment(Model.self) private var model
    @Environment(\.douScale) private var scale
    @State private var hovered = false
    let job: Schedule.Job
    let day: String
    let time: String
    let dayWidth: CGFloat
    let isLast: Bool

    var body: some View {
        let isSelected = model.focus == .job(job.id)
        Button { model.inspect(.job(job.id)) } label: {
            HStack(spacing: 0) {
                if dayWidth > 0 {
                    Text(day).foregroundStyle(.sub).frame(width: dayWidth * scale, alignment: .leading)
                }
                Text(time).fontWeight(.medium).monospacedDigit().frame(width: 76 * scale, alignment: .leading)
                Text(Markdown.plainSummary(job.text))
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(job.paused ? "已暂停" : (job.sends ? "提醒你" : "交给 Dou 做"))
                    .douFont(12.5)
                    .foregroundStyle(job.sends || job.paused ? .faint : .sub)
                    .padding(.leading, 20)
                    .contentTransition(.opacity)
            }
            .lineLimit(1)
            .douFont(14.5)
            .foregroundStyle(job.paused ? .faint : .ink)
            .frame(height: 44)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? .selected : (hovered ? .frameBg : .clear))
                    .padding(.horizontal, -10)
            }
            .overlay(alignment: .bottom) {
                if !isLast { CossSeparator() }
            }
            .contentShape(.rect)
            .motion(.swap, value: job.paused)
            .motion(.press, value: [hovered, isSelected])
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
