import DouKit
import SwiftUI

/// Clean full-width manager for Dou's scheduled jobs: segmented filter, borderless search,
/// and a crisp flat hairline-divided list (no cramped outer frames).
struct ScheduleView: View {
    @Environment(Model.self) private var model
    @State private var filter: Filter = .all
    @State private var query = ""

    private enum Filter: String, CaseIterable {
        case all = "全部"
        case active = "启用"
        case paused = "已暂停"
    }

    private var jobs: [Schedule.Job] { model.conversation.schedule?.jobs ?? [] }
    private var activeCount: Int { jobs.count { !$0.paused } }
    private var pausedCount: Int { jobs.count { $0.paused } }

    private var visibleJobs: [Schedule.Job] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return jobs.filter { job in
            switch pausedCount > 0 ? filter : .all {
            case .all: break
            case .active: if job.paused { return false }
            case .paused: if !job.paused { return false }
            }
            if q.isEmpty { return true }
            return job.text.localizedCaseInsensitiveContains(q) || job.when.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Bar {
                Text("定时任务").douFont(15, weight: .semibold)
                Spacer()
            }
            CossSeparator()

            HStack(spacing: 12) {
                // With nothing paused, every job is both "all" and "enabled": the filter would have nothing to tell apart.
                if pausedCount > 0 {
                    CossSegmentedControl(options: Filter.allCases, selection: $filter) { option in
                        let count = switch option {
                        case .all: jobs.count
                        case .active: activeCount
                        case .paused: pausedCount
                        }
                        return "\(option.rawValue) \(count)"
                    }
                } else {
                    Text("\(jobs.count) 个定时任务").douFont(13).foregroundStyle(.sub)
                        .contentTransition(.numericText())
                }

                Spacer()

                CossSearchField(placeholder: "筛选定时任务…", text: $query)
                    .frame(width: 210)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 11)
            .motion(.swap, value: [pausedCount > 0 ? -1 : jobs.count])
            CossSeparator()

            if let errors = model.conversation.schedule?.errors, !errors.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 11.5)).foregroundStyle(.warningFg)
                    Text("有 \(errors.count) 条定时任务写得不对，到点不会执行。跟 Dou 说一声「帮我修一下定时任务」就行。")
                        .foregroundStyle(.warningFg)
                    Spacer()
                }
                .font(.system(size: 12))
                .padding(.horizontal, 22)
                .padding(.vertical, 9)
                .background(.warning.opacity(0.08))
                CossSeparator()
            }

            if visibleJobs.isEmpty {
                CossEmpty(
                    title: jobs.isEmpty ? "还没有定时任务" : "没有匹配的定时任务",
                    icon: "clock",
                    description: jobs.isEmpty ? "在对话里告诉 Dou 要定什么提醒或任务即可。" : "换个关键词或筛选条件试试。"
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(visibleJobs) { job in
                            ScheduleRow(job: job, isSelected: model.focus == .job(job.id)) {
                                model.inspect(.job(job.id))
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
        }
    }
}

private struct ScheduleRow: View {
    @State private var hovered = false
    let job: Schedule.Job
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: job.paused ? "pause.fill" : "clock")
                    .font(.system(size: 11))
                    .foregroundStyle(job.paused ? .faint : .sub)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(job.text)
                        .douFont(14, weight: .medium)
                        .foregroundStyle(job.paused ? .faint : .ink)
                        .lineLimit(1)
                    Text("\(job.when) · \(job.sends ? "提醒你" : "交给 Dou 做")")
                        .douFont(12.5)
                        .foregroundStyle(job.paused ? .faint : .sub)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(job.paused ? "已暂停" : (job.next?.monthDay ?? "—"))
                    .douFont(12.5)
                    .foregroundStyle(job.paused ? .faint : .sub)
                    .monospacedDigit()
                    .frame(minWidth: 46, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9.5)
            .background(isSelected ? .selected : (hovered ? .frameBg : .clear), in: shape)
            .contentShape(shape)
            .motion(.swap, value: job.paused)
            .motion(.press, value: [hovered, isSelected])
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
