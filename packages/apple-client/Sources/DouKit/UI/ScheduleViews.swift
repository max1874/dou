import SwiftUI

/// The note that holds the scheduled jobs (src/schedule.ts).
public let scheduleNote = "定时任务.md"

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
            .frame(maxWidth: Self.column, alignment: .leading)
            .frame(maxWidth: .infinity)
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
            .frame(maxWidth: Self.column)
            .frame(maxWidth: .infinity)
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
        .task(id: [job.runs.last?.at.description, job.runs.last?.result, conversation.connection == .online ? "" : nil]
            + conversation.items.filter { $0.entrance == .schedule && !$0.isActive }.map(\.id)) { await load(job) }
        .motion(.presence, value: runs)
    }

    #if os(macOS)
    private static let column: CGFloat = 608
    #else
    private static let column = CGFloat.infinity
    #endif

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
        let said = job.sends && !job.watches && !job.text.contains("{") ? "" : run.said
        // One that found nothing to tell Max still says how things stood, kept for the latest run alone.
        let found = job.found.flatMap { $0.at >= run.at && run.at == job.runs.last?.at ? $0.text : nil }
        let words = said.isEmpty && !job.sends && run.result == nil ? found ?? "" : said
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
        case "stopped": return "停下了"
        default: break
        }
        if test == true { return sends ? "手动发送" : "手动运行" }
        let minutes = (at.timeIntervalSince(due) / 60).rounded()
        let amount = minutes < 60 ? "\(Int(minutes)) 分钟" : minutes < 2880 ? "\(Int((minutes / 60).rounded())) 小时" : "\(Int((minutes / 1440).rounded())) 天"
        return (sends ? "已发送" : "做过了") + (minutes < 5 ? "" : "（晚了 \(amount)）")
    }
}
