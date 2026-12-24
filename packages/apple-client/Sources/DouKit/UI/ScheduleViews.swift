import SwiftUI

/// The note that holds the scheduled jobs (src/schedule.ts).
public let scheduleNote = "定时任务.md"

/// Dou's scheduled jobs as one list, whatever comes next first and the paused ones last: a job's name, how often it
/// comes and what it does under it, and when it comes next at the trailing edge. A row opens the job.
public struct ScheduleList: View {
    @Environment(Conversation.self) private var conversation

    public init() {}

    public var body: some View {
        let jobs = (conversation.schedule?.jobs ?? []).sorted {
            ($0.paused ? .distantFuture : $0.next ?? .distantFuture) < ($1.paused ? .distantFuture : $1.next ?? .distantFuture)
        }
        if jobs.isEmpty {
            ContentUnavailableView { Label("还没有定时任务", icon: .clock, size: 44) }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(conversation.schedule?.errors ?? [], id: \.self) { error in
                        Label(error, icon: .warning).font(.subheadline).foregroundStyle(Tokens.danger).padding(12)
                    }
                    ForEach(jobs) { JobRow(job: $0) }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .readingColumn()
            }
        }
    }
}

private struct JobRow: View {
    @Environment(\.conversationActions) private var actions
    let job: Schedule.Job
    @State private var hovered = false

    var body: some View {
        Button { actions.open(.job(job.id)) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.title).fontWeight(.medium).lineLimit(1)
                    Text("\(job.shown.when) · \(job.watches ? "有变化提醒你" : job.sends ? "提醒你" : "交给 Dou 做")").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(job.paused ? "已暂停" : job.next.map(Self.coming) ?? "").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            .opacity(job.paused ? 0.5 : 1)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.quaternary.opacity(hovered ? 0.6 : 0), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .motion(.press, value: hovered)
    }

    /// "今天 22:00", "明天 08:00", then the date alone: further off, the hour is in the line under the name.
    private static func coming(_ next: Date) -> String {
        let day = next.beijingDay
        if day == Date.now.beijingDay { return "今天 " + next.clock }
        if day == Date.now.addingTimeInterval(86_400).beijingDay { return "明天 " + next.clock }
        let date = Calendar.current.dateComponents([.month, .day], from: next)
        return "\(date.month!) 月 \(date.day!) 日"
    }
}

/// One scheduled job, the same page whatever it does (Max, 2026-12-04: "都是定时任务，UI 不一样也不太好"), drawn after
/// Orca's phone page: its name and when it comes next, then quiet wells for the switch and the time, the instruction a
/// 做 job carries, and its last runs; 运行 is the one wide ink button at the foot, and the rest, deleting last, is
/// under ⋯. Its text and time are changed by asking Dou.
public struct JobDetail: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    private let id: Schedule.Job.ID
    @State private var error: String?
    @State private var confirmsDelete = false
    /// A run in flight, then done: it lands in the conversation, not on this screen, so the button says it went.
    @State private var run: Run?
    private enum Run { case running, sent }
    /// What Max just switched to, shown at once until the schedule confirms it.
    @State private var paused: Bool?
    /// A switch on its way: the next one waits for it, so the last one Max made is the one that lands.
    @State private var switching = false

    public init(_ id: Schedule.Job.ID) { self.id = id }

    public var body: some View {
        if let job = conversation.schedule?.jobs.first(where: { $0.id == id }) {
            detail(job, sends: conversation.schedule?.sends ?? false)
        } else {
            ContentUnavailableView { Label("这个定时任务已经没有了", icon: .clock, size: 44) }
        }
    }

    private func detail(_ job: Schedule.Job, sends: Bool) -> some View {
        let isPaused = paused ?? job.paused
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(job.title).font(.title2.weight(.semibold)).foregroundStyle(isPaused ? .secondary : .primary)
                        if let coming = Self.coming(job, isPaused) {
                            Text(coming).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                    #if os(macOS)
                    menu(job, isPaused).buttonStyle(.plain).frame(width: 32, height: 32)
                    #endif
                }
                Well {
                    WellRow("启用") {
                        Toggle("启用", isOn: Binding(get: { !isPaused }, set: { setEnabled($0, job) }))
                            .labelsHidden().toggleStyle(.switch).tint(Tokens.ok)
                            #if os(macOS)
                            .controlSize(.small)
                            #endif
                    }
                    Divider().padding(.leading, 14)
                    WellRow("时间") { Text(job.shown.when).foregroundStyle(.secondary) }
                }
                .padding(.top, 24)
                if job.name != nil, !job.shown.text.isEmpty {
                    Heading(job.watches ? "上次告诉你" : "要做的事")
                    Well {
                        Text(job.shown.text).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if !job.runs.isEmpty {
                    Heading("最近")
                    Well {
                        ForEach(Array(job.runs.reversed().prefix(3).enumerated()), id: \.offset) { index, run in
                            if index > 0 { Divider().padding(.leading, 14) }
                            WellRow(run.day) { Text(run.outcome(sends: job.sends)).foregroundStyle(.secondary) }
                        }
                    }
                }
                if let error {
                    Label(error, icon: .error).font(.subheadline).foregroundStyle(Tokens.danger).padding(.top, 16)
                }
            }
            .monospacedDigit()
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .readingColumn()
        }
        .safeAreaInset(edge: .bottom) {
            Button(run == .sent ? "已运行" : run == .running ? "正在运行…" : "运行") {
                run = .running
                Task {
                    error = await actions.act(job, .run)
                    self.run = error == nil ? .sent : nil
                    try? await Task.sleep(for: .seconds(3))
                    self.run = nil
                }
            }
            .buttonStyle(InkButtonStyle())
            .disabled(!sends || run != nil)
            .frame(maxWidth: 360)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
            #if os(iOS)
            .background(.background)
            #endif
        }
        #if os(iOS)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { menu(job, isPaused) }.standsAtSide() }
        #endif
        .confirmationDialog("删除「\(job.title)」？", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { Task { error = await actions.act(job, .delete) } }
        }
        .onChange(of: job.paused) { paused = nil }
    }

    /// Everything else the page offers, deleting last.
    private func menu(_ job: Schedule.Job, _ isPaused: Bool) -> some View {
        Menu {
            Button(isPaused ? "恢复" : "暂停") { setEnabled(isPaused, job) }
            Button("在笔记里看") { actions.open(.note(NoteReference(path: scheduleNote, line: job.line))) }
            Divider()
            Button("删除…", role: .destructive) { confirmsDelete = true }
        } label: {
            Icon(.more, size: 20).contentShape(.rect)
        }
        .menuIndicator(.hidden)
        .accessibilityLabel("更多")
    }

    private func setEnabled(_ on: Bool, _ job: Schedule.Job) {
        guard !switching else { return }
        paused = !on
        switching = true
        Task {
            error = await actions.act(job, on ? .resume : .pause)
            if error != nil { paused = nil }
            switching = false
        }
    }

    /// When it comes next, without the hour the rule already says ("下次 12 月 11 日 周五" under 每 100 天 00:00), and
    /// nothing for a one-off job, whose 时间 is that day.
    private static func coming(_ job: Schedule.Job, _ isPaused: Bool) -> String? {
        if isPaused { return "已暂停" }
        guard let next = job.next else { return "不会再到" }
        let full = next.scheduledDateAndTime, clock = " " + next.clock
        let day = job.shown.when.hasSuffix(next.clock) && full.hasSuffix(clock) ? String(full.dropLast(clock.count)) : full
        return job.shown.when.replacing("\u{00a0}", with: " ").hasPrefix(day) ? nil : "下次 " + day
    }
}

/// A quiet ground holding rows that belong together.
private struct Well<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(wellFill, in: .rect(cornerRadius: 16, style: .continuous))
    }
}

/// White on the Mac's grey inspector, a quiet grey on the phone's white page.
#if os(macOS)
private let wellFill = Tokens.field
#else
private let wellFill = Tokens.code
#endif

private struct WellRow<Value: View>: View {
    let title: String
    @ViewBuilder let value: Value

    init(_ title: String, @ViewBuilder value: () -> Value) {
        self.title = title
        self.value = value()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer(minLength: 0)
            value
        }
        .frame(minHeight: 28)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// A well's name, above it.
private struct Heading: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.leading, 14).padding(.top, 24).padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

public extension Schedule.Run {
    /// "11 月 5 日 08:00".
    var day: String {
        let day = Calendar.current.dateComponents([.month, .day], from: at)
        return "\(day.month!) 月 \(day.day!) 日 \(at.clock)"
    }

    /// What a look came to; otherwise "已发送", "已运行" or "手动运行", with how late it ran when that was more than a few minutes.
    func outcome(sends: Bool) -> String {
        switch result {
        case "told": return "已告诉你"
        case "same": return "没变化"
        case "failed": return "没看成"
        default: break
        }
        if test == true { return "手动运行" }
        let minutes = (at.timeIntervalSince(due) / 60).rounded()
        let amount = minutes < 60 ? "\(Int(minutes)) 分钟" : minutes < 2880 ? "\(Int((minutes / 60).rounded())) 小时" : "\(Int((minutes / 1440).rounded())) 天"
        return (sends ? "已发送" : "已运行") + (minutes < 5 ? "" : "（晚了 \(amount)）")
    }
}
