import SwiftUI

/// The note that holds the scheduled jobs (src/schedule.ts).
public let scheduleNote = "定时任务.md"

/// Dou's scheduled jobs as a timetable: what still comes today first, then every job under how often it comes, the hour
/// leading each row so a group reads down like a timetable. A row opens the job.
public struct ScheduleList: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions

    public init() {}

    public var body: some View {
        let jobs = conversation.schedule?.jobs ?? []
        if jobs.isEmpty {
            ContentUnavailableView("还没有定时任务", systemImage: "clock", description: Text("跟 Dou 说一声，比如「每天早上八点提醒我喝水」。"))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(conversation.schedule?.errors ?? [], id: \.self) { error in
                        Label(error, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Tokens.danger)
                    }
                    let today = Schedule.today(jobs)
                    if !today.isEmpty {
                        Part("今天还会到") { ForEach(today) { job in row(job, day: "", time: job.next?.clock ?? "") } }
                    }
                    ForEach(Schedule.timetable(jobs)) { block in
                        Part(block.cadence.title) { ForEach(block.rows) { row($0.job, day: $0.slot.day, time: $0.slot.time) } }
                    }
                }
                .padding(20)
            }
        }
    }

    @ViewBuilder private func row(_ job: Schedule.Job, day: String, time: String) -> some View {
        Button { actions.open(.job(job.id)) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(day.isEmpty ? time : "\(day) \(time)").monospacedDigit().foregroundStyle(.secondary)
                Text(job.title).lineLimit(1)
                Spacer(minLength: 8)
                Text(job.paused ? "已暂停" : job.sends ? "提醒你" : "交给 Dou 做").font(.subheadline).foregroundStyle(.tertiary)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.quaternary)
            }
            .opacity(job.paused ? 0.5 : 1)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        Divider()
    }
}

/// One scheduled job: on or off, what it does, when it comes, its latest runs, a trial run and deleting it. Its text and
/// time are changed by asking Dou.
public struct JobDetail: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    private let id: Schedule.Job.ID
    @State private var error: String?
    @State private var confirmsDelete = false
    /// A trial run in flight, then done: it lands in Feishu, not on this screen, so the button says it went.
    @State private var trial: Trial?
    private enum Trial { case running, sent }
    /// What Max just switched to, shown at once until the schedule confirms it.
    @State private var paused: Bool?
    /// A switch on its way: the next one waits for it, so the last one Max made is the one that lands.
    @State private var switching = false

    public init(_ id: Schedule.Job.ID) { self.id = id }

    public var body: some View {
        if let job = conversation.schedule?.jobs.first(where: { $0.id == id }) {
            detail(job, sends: conversation.schedule?.sends ?? false)
        } else {
            ContentUnavailableView("这个定时任务已经没有了", systemImage: "clock.badge.questionmark")
        }
    }

    private func detail(_ job: Schedule.Job, sends: Bool) -> some View {
        let isPaused = paused ?? job.paused
        return ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                // When it comes is what a job is known by; the switch sits beside it.
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(job.when).font(.title2.weight(.semibold))
                        Text(isPaused ? "已暂停，不会到" : job.next.map { "下次 " + $0.scheduledDateAndTime } ?? "不会再到")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    Toggle(isPaused ? "已暂停" : "已启用", isOn: Binding(get: { !isPaused }, set: { on in
                        guard !switching else { return }
                        paused = !on
                        switching = true
                        Task {
                            error = await actions.act(job, on ? .resume : .pause)
                            if error != nil { paused = nil }
                            switching = false
                        }
                    }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Tokens.ok)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(job.sends ? "到点提醒你，发到飞书" : "到点交给 Dou 做，回答发到飞书").font(.subheadline).foregroundStyle(.secondary)
                    if let name = job.name { Text(name).fontWeight(.semibold) }
                    Text(job.text).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Part("执行记录") {
                    if job.runs.isEmpty {
                        Row("还没跑过").foregroundStyle(.secondary)
                    } else {
                        ForEach(job.runs.reversed(), id: \.self) { Row($0.line).monospacedDigit() }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 22) {
                        Button("在笔记里看") { actions.open(.note(NoteReference(path: scheduleNote, line: job.line))) }
                        Button(trial == .sent ? "已试跑" : trial == .running ? "正在试跑…" : "试跑") {
                            trial = .running
                            Task {
                                error = await actions.act(job, .run)
                                trial = error == nil ? .sent : nil
                                try? await Task.sleep(for: .seconds(3))
                                trial = nil
                            }
                        }
                        .disabled(!sends || trial != nil)
                        Spacer(minLength: 0)
                        Button("删除…", role: .destructive) { confirmsDelete = true }.foregroundStyle(Tokens.danger)
                    }
                    .buttonStyle(.plain)
                    .fontWeight(.medium)
                    if let error { Label(error, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Tokens.danger) }
                    Text("内容和时间跟 Dou 说一声就能改。" + (sends ? "" : "定时提醒经飞书发出，主 Mac 上的 Dou 连上飞书就能发和试跑。"))
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
        }
        .confirmationDialog("删除这个定时任务？", isPresented: $confirmsDelete) {
            Button("删除", role: .destructive) { Task { error = await actions.act(job, .delete) } }
        } message: {
            Text("删掉「\(job.title)」后，到点不再执行。")
        }
        .onChange(of: job.paused) { paused = nil }
    }
}

public extension Schedule.Run {
    /// "11 月 5 日 08:00 · 已发送", with how late it ran when that was more than a few minutes.
    var line: String {
        let minutes = (at.timeIntervalSince(due) / 60).rounded()
        let amount = minutes < 60 ? "\(Int(minutes)) 分钟" : minutes < 2880 ? "\(Int((minutes / 60).rounded())) 小时" : "\(Int((minutes / 1440).rounded())) 天"
        let day = Calendar.current.dateComponents([.month, .day], from: at)
        return "\(day.month!) 月 \(day.day!) 日 \(at.clock) · " + (test == true ? "试跑" : "已发送" + (minutes < 5 ? "" : "（晚了 \(amount)）"))
    }
}
