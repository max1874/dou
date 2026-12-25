import SwiftUI

/// The note that holds the scheduled jobs (src/schedule.ts).
public let scheduleNote = "定时任务.md"

/// Dou's day: what already went out, where the day stands, and what comes, then tomorrow, later, and what is paused. A row
/// opens its job.
public struct ScheduleList: View {
    @Environment(Conversation.self) private var conversation
    /// The job open beside the list, on the Mac.
    private let selected: Schedule.Job.ID?

    public init(selected: Schedule.Job.ID? = nil) { self.selected = selected }

    public var body: some View {
        // The day moves on while the page is open.
        TimelineView(.everyMinute) { _ in
            let day = Schedule.Timetable(conversation.schedule?.jobs ?? [])
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PageTitle("今天", large: true).padding(.bottom, 12)
                    ForEach(conversation.schedule?.errors ?? [], id: \.self) { Trouble($0).padding(.vertical, 6) }
                    rows(day.past).opacity(0.42)
                    HStack(spacing: 10) {
                        Circle().fill(Tokens.accent).frame(width: 11, height: 11)
                        Rule()
                    }
                    .padding(.vertical, 9)
                    .accessibilityLabel("现在")
                    rows(day.today)
                    section("明天", day.tomorrow)
                    section("以后", day.later, width: 84)
                    section("暂停", day.paused).opacity(0.5)
                }
                #if os(macOS)
                .frame(maxWidth: 456)
                .padding(.horizontal, 40)
                .padding(.top, 8)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
                #else
                .pageMargins()
                #endif
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ rows: [Schedule.Row], width: CGFloat = 56) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).text(.callout).foregroundStyle(.secondary).padding(.top, 30).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                self.rows(rows, width: width)
            }
        }
    }

    private func rows(_ rows: [Schedule.Row], width: CGFloat = 56) -> some View {
        ForEach(rows) { JobRow(row: $0, width: width, selected: $0.job.id == selected) }
    }
}

private struct JobRow: View {
    @Environment(\.conversationActions) private var actions
    let row: Schedule.Row
    let width: CGFloat
    let selected: Bool
    #if os(macOS)
    @State private var hovered = false
    #endif

    var body: some View {
        Button { actions.open(.job(row.job.id)) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                Text(row.time).sized(width > 56 ? 17 : 19, .light).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize().frame(minWidth: width, alignment: .leading)
                Text(row.job.title).text(.body).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
            #if os(macOS)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tokens.field).padding(.horizontal, -14)
                    .opacity(selected ? 1 : hovered ? 0.6 : 0)
            }
            #endif
        }
        .buttonStyle(PressStyle())
        #if os(macOS)
        .onHover { hovered = $0 }
        .motion(.press, value: hovered)
        #endif
    }
}

/// One scheduled job, the same page whatever it does (Max, 2026-12-04: "都是定时任务，UI 不一样也不太好"): its hour, large; its
/// name, how often it comes, and the switch that pauses it; what Dou is to do; what each of its last runs said; and one
/// thing to do at the foot. Its text and time are changed by asking Dou.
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
    @State private var runs: [JobRun] = []
    /// The run whose whole answer is shown.
    @State private var opened: Date?

    public init(_ id: Schedule.Job.ID) { self.id = id }

    public var body: some View {
        if let job = conversation.schedule?.jobs.first(where: { $0.id == id }) {
            detail(job, sends: conversation.schedule?.sends ?? false)
        } else {
            Text("这个定时任务已经没有了").text(.body).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func detail(_ job: Schedule.Job, sends: Bool) -> some View {
        let isPaused = paused ?? job.paused
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                #if os(macOS)
                let clock: CGFloat = 76
                #else
                let clock: CGFloat = 92
                #endif
                if !job.time.isEmpty {
                    Text(job.time).sized(clock, .ultraLight).tracking(-clock * 0.03).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                        .padding(.leading, -4)
                        .opacity(isPaused ? 0.42 : 1)
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(Text(job.title))  \(Text(job.rule).foregroundStyle(.secondary))").sized(titleSize)
                            .fixedSize(horizontal: false, vertical: true)
                        if let coming = Self.coming(job, isPaused) { Text(coming).text(.callout).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                    Toggle("启用", isOn: Binding(get: { !isPaused }, set: { setEnabled($0, job) })).toggleStyle(SwitchStyle())
                }
                .padding(.top, 12)
                if !job.shown.text.isEmpty, job.name != nil || job.shown.text != job.title {
                    Text(job.shown.text).text(.body).lineSpacing(6).foregroundStyle(.secondary).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 24)
                }
                if let error { Trouble(error).padding(.top, 20) }
                // What Dou's schedule keeps says when it ran, before he is asked what it said, or when he cannot be.
                let runs = runs.isEmpty ? job.runs.reversed().map { JobRun(at: $0.at, due: $0.due, test: $0.test, result: $0.result, said: "") } : runs
                if !runs.isEmpty {
                    VStack(spacing: 0) { ForEach(runs.prefix(5), id: \.at) { row($0, of: job) } }.padding(.top, 30)
                }
            }
            .pageMargins()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(run == .sent ? "好了" : run == .running ? "正在\(verb(job))…" : "现在\(verb(job))一次") {
                run = .running
                Task {
                    error = await actions.act(job, .run)
                    guard error == nil else { return self.run = nil }
                    self.run = .sent
                    try? await Task.sleep(for: .seconds(3))
                    self.run = nil
                }
            }
            .buttonStyle(FootStyle())
            .disabled(!sends || run != nil)
            #if os(macOS)
            .overlay(alignment: .trailing) { menu(job).buttonStyle(.plain).padding(.trailing, 28) }
            #endif
            .background(Tokens.paper)
        }
        #if os(iOS)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { menu(job) }.bare() }
        #endif
        .confirmationDialog("删除「\(job.title)」？", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { Task { error = await actions.act(job, .delete) } }
        }
        .onChange(of: job.paused) { paused = nil }
        // Read again when it runs: the schedule says so, and what it said follows once Dou has said it.
        .task(id: [job.runs.last?.at.description, job.runs.last?.result, conversation.connection == .online ? "" : nil]) { await load(job) }
        .onChange(of: conversation.items.filter { $0.entrance == .schedule && !$0.isActive }.map { $0.endedAt ?? $0.at }.max()) { Task { await load(job) } }
        .motion(.presence, value: runs)
    }

    private var titleSize: CGFloat {
        #if os(macOS)
        19
        #else
        22
        #endif
    }

    private func verb(_ job: Schedule.Job) -> String { job.watches ? "看" : job.sends ? "发" : "做" }

    /// When it ran and what it said, one line of it until it is pressed.
    private func row(_ run: JobRun, of job: Schedule.Job) -> some View {
        // A reminder says the same words every time, unless they count something: 「还有 {剩余天数} 天」.
        let words = job.sends && !job.watches && !job.text.contains("{") ? "" : run.said
        let isOpen = opened == run.at
        return Button { withMotion(.expand) { opened = isOpen ? nil : run.at } } label: {
            Line(alignment: .firstTextBaseline) {
                Text(run.at.dayName == "今天" ? run.at.clock : run.at.dayName).text(.callout).monospacedDigit().foregroundStyle(.tertiary)
                    .fixedSize().frame(minWidth: 42, alignment: .leading)
                if isOpen, !words.isEmpty {
                    ReplyText(words)
                } else {
                    Text(words.isEmpty ? run.outcome(sends: job.sends) : Markdown.plainSummary(words)).lineLimit(2).lineSpacing(4)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(words.isEmpty ? .secondary : .primary)
                }
            }
        }
        .buttonStyle(PressStyle())
        .allowsHitTesting(!words.isEmpty)
    }

    private func load(_ job: Schedule.Job) async {
        guard let client = conversation.client else { return }
        // A Dou from before it kept what a run said does not answer.
        if let said = try? await client.runs(of: job.key), !Task.isCancelled { runs = said }
    }

    private func menu(_ job: Schedule.Job) -> some View {
        Menu {
            Button("在笔记里看") { actions.open(.note(NoteReference(path: scheduleNote, line: job.line))) }
            Divider()
            Button("删除…", role: .destructive) { confirmsDelete = true }
        } label: {
            Icon(.more, size: 20).foregroundStyle(Tokens.ink).frame(width: 32, height: 32).contentShape(.rect)
        }
        .menuIndicator(.hidden)
        .fixedSize()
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

    /// The day it comes next, when its rule does not say it: "下次 1 月 27 日 周三" under 每 100 天, nothing under 每天.
    private static func coming(_ job: Schedule.Job, _ isPaused: Bool) -> String? {
        guard !isPaused, !job.rule.hasPrefix("每天"), let next = job.next else { return nil }
        let day = next.scheduledDateAndTime.replacing(" " + next.clock, with: "")
        return next.beijingDay == Date.now.beijingDay || job.rule.contains(day) ? nil : "下次 " + day
    }
}

private extension JobRun {
    /// What a run that said nothing came to: "没变化", "已发送", "做过了" or "手动运行", with how late it ran when that was more
    /// than a few minutes.
    func outcome(sends: Bool) -> String {
        switch result {
        case "told": return "已告诉你"
        case "same": return "没变化"
        case "failed": return "没看成"
        case "running": return "正在做"
        default: break
        }
        if test == true { return sends ? "手动发送" : "手动运行" }
        let minutes = (at.timeIntervalSince(due) / 60).rounded()
        let amount = minutes < 60 ? "\(Int(minutes)) 分钟" : minutes < 2880 ? "\(Int((minutes / 60).rounded())) 小时" : "\(Int((minutes / 1440).rounded())) 天"
        return (sends ? "已发送" : "做过了") + (minutes < 5 ? "" : "（晚了 \(amount)）")
    }
}
