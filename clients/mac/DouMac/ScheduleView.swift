import DouKit
import SwiftUI

/// Dedicated full-pane manager for Dou's scheduled jobs, replacing the crowded sidebar list.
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
                Spacer()
                Button { model.showsInspector.toggle() } label: {
                    Label(model.showsInspector ? "隐藏检查器" : "显示检查器", systemImage: "sidebar.trailing")
                        .labelStyle(.iconOnly).font(.system(size: 11)).foregroundStyle(.sub)
                }
                .buttonStyle(.plain)
            }
            Rectangle().fill(.line).frame(height: 1)

            HStack(spacing: 12) {
                HStack(spacing: 2) {
                    ForEach(Filter.allCases, id: \.self) { option in
                        let count = switch option {
                        case .all: jobs.count
                        case .active: activeCount
                        case .paused: pausedCount
                        }
                        let selected = filter == option
                        Button { filter = option } label: {
                            Text("\(option.rawValue) \(count)")
                                .font(.system(size: 12, weight: selected ? .medium : .regular))
                                .foregroundStyle(selected ? .ink : .sub)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(selected ? .surface : .clear, in: .rect(cornerRadius: 7))
                                .shadow(color: selected ? .black.opacity(0.06) : .clear, radius: 1, y: 1)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(.selected, in: .rect(cornerRadius: 9))

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.faint)
                    TextField("筛选定时任务…", text: $query, prompt: Text("筛选定时任务…").foregroundStyle(.faint))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(width: 210)
                .background(.field, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.line))
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
            Rectangle().fill(.line).frame(height: 1)

            if let errors = model.conversation.schedule?.errors, !errors.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 11))
                    Text("\(scheduleNote) 有 \(errors.count) 行读不懂，这些行不会触发")
                    Spacer()
                }
                .font(.system(size: 12))
                .foregroundStyle(.sub)
                .padding(.horizontal, 22)
                .padding(.vertical, 8)
                .background(.card)
                Rectangle().fill(.line).frame(height: 1)
            }

            if visibleJobs.isEmpty {
                ContentUnavailableView(
                    jobs.isEmpty ? "还没有定时任务" : "没有匹配的定时任务",
                    systemImage: "clock",
                    description: Text(jobs.isEmpty ? "在对话里告诉 Dou 要定什么提醒或任务即可。" : "换个关键词或筛选条件试试。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    let job: Schedule.Job
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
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

                Text(job.action == "做" ? "Dou" : "飞书")
                    .font(.system(size: 11))
                    .foregroundStyle(.sub)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.selected, in: .capsule)

                Text(job.paused ? "已暂停" : (job.next?.monthDay ?? "—"))
                    .font(.system(size: 12))
                    .foregroundStyle(job.paused ? .faint : .sub)
                    .monospacedDigit()
                    .frame(minWidth: 46, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(isSelected ? .selected : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
