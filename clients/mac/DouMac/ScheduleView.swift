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
            switch filter {
            case .all: break
            case .active: if job.paused { return false }
            case .paused: if !job.paused { return false }
            }
            if q.isEmpty { return true }
            return job.text.localizedCaseInsensitiveContains(q) || job.when.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Bar {
                Text("定时任务").font(.system(size: 14, weight: .semibold))
                Text("共 \(jobs.count) 条 · \(activeCount) 启用 · \(pausedCount) 暂停")
                    .font(.system(size: 12))
                    .foregroundStyle(.faint)
                    .monospacedDigit()
                Spacer()
                Button { model.showsInspector.toggle() } label: {
                    Image(systemName: "sidebar.trailing").font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.coss(.ghost, size: .icon))
                .help(model.showsInspector ? "隐藏检查器" : "显示检查器")
            }
            CossSeparator()

            HStack(spacing: 12) {
                CossSegmentedControl(options: Filter.allCases, selection: $filter) { option in
                    let count = switch option {
                    case .all: jobs.count
                    case .active: activeCount
                    case .paused: pausedCount
                    }
                    return "\(option.rawValue) \(count)"
                }

                Spacer()

                CossSearchField(placeholder: "筛选定时任务…", text: $query)
                    .frame(width: 210)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 11)
            CossSeparator()

            if let errors = model.conversation.schedule?.errors, !errors.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 11.5)).foregroundStyle(.warningFg)
                    Text("\(scheduleNote) 有 \(errors.count) 行读不懂，这些行不会触发").foregroundStyle(.warningFg)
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

                VStack(alignment: .leading, spacing: 2) {
                    Text(job.text)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(job.paused ? .faint : .ink)
                        .lineLimit(1)
                    Text("\(job.when) · \(job.action == "做" ? "问 Dou" : "发提醒")")
                        .font(.system(size: 11.5))
                        .foregroundStyle(job.paused ? .faint : .sub)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                CossBadge(text: job.action == "做" ? "Dou" : "飞书", variant: .secondary)

                Text(job.paused ? "已暂停" : (job.next?.monthDay ?? "—"))
                    .font(.system(size: 12))
                    .foregroundStyle(job.paused ? .faint : .sub)
                    .monospacedDigit()
                    .frame(minWidth: 46, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9.5)
            .background(isSelected ? .selected : (hovered ? .frameBg : .clear), in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
