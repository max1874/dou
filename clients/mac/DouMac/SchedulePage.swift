import DouKit
import SwiftUI

/// Wide-window 定时任务 on macOS: Things-style chronological timeline (`今天 / 明天 / 更晚 / 已暂停`) paired with a concentric
/// 348pt floating JobDetail sheet (keeping G's exact approved proportion). Narrow windows gracefully collapse to the list
/// alone and open the standard inspector on tap.
struct SchedulePage: View {
    private enum Filter: String, CaseIterable {
        case all = "全部"
        case agent = "Dou 做"
        case remind = "提醒"
        case paused = "暂停"
    }

    private enum Bucket: String, CaseIterable {
        case today = "今天"
        case tomorrow = "明天"
        case later = "更晚"
        case paused = "已暂停"
    }

    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    @Environment(\.colorScheme) private var scheme
    @State private var filter: Filter = .all
    @State private var selected: Schedule.Job.ID?

    private static let wideThreshold: CGFloat = 780

    var body: some View {
        let allJobs = sortedJobs
        if allJobs.isEmpty {
            ContentUnavailableView { Label("还没有定时任务", icon: .clock, size: 44) }
        } else {
            GeometryReader { proxy in
                let wide = proxy.size.width >= Self.wideThreshold
                let visible = filtered(allJobs)
                let current = resolvedSelection(in: visible)
                HStack(spacing: 0) {
                    timeline(visible: visible, current: wide ? current : nil, wide: wide)
                    if wide, let current {
                        JobDetail(current)
                            .id(current)
                            .frame(width: 348)
                            .frame(maxHeight: .infinity)
                            .background(Tokens.code, in: .rect(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(.primary.opacity(scheme == .dark ? 0.09 : 0.075), lineWidth: 0.5)
                            )
                            .clipShape(.rect(cornerRadius: 12, style: .continuous))
                            .padding(.top, 10)
                            .padding(.trailing, 10)
                            .padding(.bottom, 10)
                    }
                }
                .onChange(of: visible.map(\.id)) { _, ids in
                    if let selected, !ids.contains(selected) { self.selected = ids.first }
                }
            }
        }
    }

    private func timeline(visible: [Schedule.Job], current: Schedule.Job.ID?, wide: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text("定时任务")
                        .font(.system(size: 22, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    HStack(spacing: 14) {
                        ForEach(Filter.allCases, id: \.self) { option in
                            Button {
                                filter = option
                            } label: {
                                Text(option.rawValue)
                                    .font(.system(size: 12.5, weight: filter == option ? .semibold : .regular))
                                    .foregroundStyle(filter == option ? .primary : .tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                ForEach(conversation.schedule?.errors ?? [], id: \.self) { error in
                    Label(error, icon: .warning)
                        .font(.subheadline)
                        .foregroundStyle(Tokens.danger)
                }

                if visible.isEmpty {
                    Text("这一类里没有任务")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 12)
                } else {
                    ForEach(Bucket.allCases, id: \.self) { bucket in
                        let rows = visible.filter { Self.bucket(for: $0) == bucket }
                        if !rows.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bucket.rawValue)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.bottom, 6)
                                Rectangle()
                                    .fill(.primary.opacity(0.07))
                                    .frame(height: 0.5)
                                    .padding(.bottom, 4)
                                ForEach(rows) { job in
                                    TimelineJobRow(
                                        job: job,
                                        selected: current == job.id,
                                        timeLabel: Self.timeLabel(for: job, bucket: bucket)
                                    ) {
                                        selected = job.id
                                        if !wide { actions.open(.job(job.id)) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 600, alignment: .leading)
            .padding(.horizontal, wide ? 34 : 24)
            .padding(.top, 26)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
    }

    private var sortedJobs: [Schedule.Job] {
        (conversation.schedule?.jobs ?? []).sorted {
            ($0.paused ? .distantFuture : $0.next ?? .distantFuture) < ($1.paused ? .distantFuture : $1.next ?? .distantFuture)
        }
    }

    private func filtered(_ jobs: [Schedule.Job]) -> [Schedule.Job] {
        switch filter {
        case .all: jobs
        case .agent: jobs.filter { !$0.sends && !$0.paused }
        case .remind: jobs.filter { $0.sends && !$0.paused }
        case .paused: jobs.filter(\.paused)
        }
    }

    private func resolvedSelection(in visible: [Schedule.Job]) -> Schedule.Job.ID? {
        if let selected, visible.contains(where: { $0.id == selected }) { return selected }
        return visible.first?.id
    }

    private static func bucket(for job: Schedule.Job) -> Bucket {
        if job.paused { return .paused }
        guard let next = job.next else { return .later }
        let day = next.beijingDay
        if day == Date.now.beijingDay { return .today }
        if day == Date.now.addingTimeInterval(86_400).beijingDay { return .tomorrow }
        return .later
    }

    private static func timeLabel(for job: Schedule.Job, bucket: Bucket) -> String {
        if job.paused { return "已暂停" }
        guard let next = job.next else { return "" }
        switch bucket {
        case .today, .tomorrow:
            return next.clock
        case .later:
            let parts = Calendar.current.dateComponents([.month, .day], from: next)
            return "\(parts.month!) 月 \(parts.day!) 日"
        case .paused:
            return "已暂停"
        }
    }
}

private struct TimelineJobRow: View {
    let job: Schedule.Job
    let selected: Bool
    let timeLabel: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle()
                    .fill(job.sends ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Tokens.ok))
                    .frame(width: 5, height: 5)
                Text(job.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(job.shown.when)
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(timeLabel)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .opacity(job.paused ? 0.45 : 1)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.primary.opacity(selected ? 0.065 : hovered ? 0.04 : 0), in: .rect(cornerRadius: 8, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .motion(.press, value: hovered)
    }
}
