import SwiftUI

#if os(macOS)
private let margin: CGFloat = 40
private let dayWidth: CGFloat = 90
#else
private let margin: CGFloat = 22
private let dayWidth: CGFloat = 82
#endif
private let rowHeight: CGFloat = 42

/// What there is to do and what Dou does by himself: on the left what comes next, day by day, each with a circle to tick off;
/// on the right what Dou keeps an eye on and how it stands. Where the two do not fit side by side, Dou's stand on top as a
/// strip of cards.
public struct ThingsView: View {
    @Environment(Conversation.self) private var conversation
    @State private var size = CGSize.zero

    public init() {}

    private var wide: Bool { size.width >= 1000 }

    public var body: some View {
        // The day moves on while the page is open.
        TimelineView(.everyMinute) { _ in
            let things = Schedule.Things(conversation.schedule?.jobs ?? [])
            ScrollView {
                if wide {
                    HStack(alignment: .top, spacing: min(120, max(48, size.width - 1040))) {
                        next(things).frame(maxWidth: 540)
                        if !things.watched.isEmpty { WatchedList(jobs: things.watched).frame(maxWidth: 540) }
                    }
                    .padding(.horizontal, margin)
                    .padding(.top, 10)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 30) {
                        if !things.watched.isEmpty { WatchedStrip(jobs: things.watched) }
                        next(things).padding(.horizontal, margin)
                    }
                    .readingColumn()
                    .padding(.top, 10)
                    .padding(.bottom, 40)
                }
            }
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
        // Larger, a day, a name and an hour no longer fit one line.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder private func next(_ things: Schedule.Things) -> some View {
        let shown = fitting(things.days)
        VStack(alignment: .leading, spacing: 0) {
            // Before the first schedule has come, a title would stand over nothing.
            if let schedule = conversation.schedule {
                Heading("接下来").padding(.bottom, 8)
                ForEach(schedule.errors, id: \.self) { Trouble($0).padding(.vertical, 6) }
                if things.days.isEmpty { Text("没有等着你做的事").text(.body).foregroundStyle(.secondary).padding(.vertical, 12) }
            }
            DayList(days: shown)
            if shown.count < things.days.count || !things.paused.isEmpty { More(after: shown.last?.id ?? "", first: shown.isEmpty) }
        }
    }

    /// The days that fit the page whole, so it needs no scrolling; at least today, however long.
    private func fitting(_ days: [Schedule.Day]) -> [Schedule.Day] {
        // Beside the title and the row that opens the rest; under the strip, about as much as a phone shows.
        var left = wide ? size.height - 160 : max(size.height - 330, 440)
        return Array(days.enumerated().prefix { index, day in
            left -= CGFloat(day.rows.count) * rowHeight + 19
            return index == 0 || left >= 0
        }.map(\.element))
    }
}

/// What the first page left out: every later day, then what is paused.
public struct LaterView: View {
    @Environment(Conversation.self) private var conversation
    private let day: String

    public init(after day: String) { self.day = day }

    public var body: some View {
        TimelineView(.everyMinute) { _ in
            let things = Schedule.Things(conversation.schedule?.jobs ?? [])
            let years = Dictionary(grouping: things.days.filter { $0.id > day }) { String($0.id.prefix(4)) }.sorted { $0.key < $1.key }
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    ForEach(years, id: \.key) { year, days in
                        VStack(alignment: .leading, spacing: 8) {
                            Heading(year == Date.now.beijingDay.prefix(4) ? "以后" : year + " 年")
                            DayList(days: days)
                        }
                    }
                    if !things.paused.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Heading("暂停")
                            VStack(spacing: 0) { ForEach(things.paused) { PausedRow(job: $0) } }
                        }
                    }
                }
                .frame(maxWidth: 540)
                .padding(.horizontal, margin)
                .padding(.top, 10)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

private struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View { Text(text).sized(28, .semibold).tracking(-0.28).accessibilityAddTraits(.isHeader) }
}

private struct DayList: View {
    let days: [Schedule.Day]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                if index > 0 { Rule() }
                HStack(alignment: .top, spacing: 0) {
                    Text(day.name).text(.body).foregroundStyle(day.name == "今天" ? AnyShapeStyle(Tokens.accent) : AnyShapeStyle(.secondary))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.trailing, 6)
                        .frame(width: dayWidth, alignment: .leading)
                        .frame(minHeight: rowHeight)
                    VStack(spacing: 0) { ForEach(day.rows) { ThingRow(row: $0) } }
                }
                .padding(.vertical, 9)
            }
        }
    }
}

/// One thing: its circle, or the emoji of a day that is only marked; what it is, which opens it; and its hour.
private struct ThingRow: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    let row: Schedule.Row
    /// What Max just made of it, shown at once until the schedule says so too.
    @State private var ticked: Bool?
    @State private var error: String?

    private var done: Bool { ticked ?? row.done }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                if let emoji = row.job.emoji {
                    Text(emoji).font(.system(size: 17)).frame(width: 20).accessibilityHidden(true)
                } else {
                    Button(action: tick) {
                        Circle().fill(done ? Tokens.accent : .clear)
                            .overlay { Circle().strokeBorder(done ? Tokens.accent : Tokens.ink.opacity(0.3), lineWidth: 1.4) }
                            .overlay { if done { Icon(.check, size: 13).foregroundStyle(Tokens.paper) } }
                            .frame(width: 20, height: 20)
                            // Wider than it looks, out to the day and the words beside it.
                            .padding(12)
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .padding(-12)
                    .accessibilityLabel(row.job.title)
                    .accessibilityValue(done ? "做完了" : "没做")
                }
                Button { actions.open(.job(row.job.id)) } label: {
                    HStack(spacing: 13) {
                        Text(row.job.title).text(.body).lineLimit(1).foregroundStyle(done ? .tertiary : .primary)
                        Spacer(minLength: 0)
                        Text(row.time).text(.callout).monospacedDigit().foregroundStyle(.tertiary).fixedSize()
                    }
                    .frame(minHeight: rowHeight)
                }
                .buttonStyle(PressStyle())
            }
            if let error { Trouble(error).padding(.bottom, 8) }
        }
        .motion(.swap, value: done)
        .onChange(of: row.job.stands) { ticked = nil }
        #if os(iOS)
        .sensoryFeedback(.success, trigger: ticked) { $1 == true }
        #endif
    }

    private func tick() {
        guard ticked == nil else { return }
        let done = !row.done
        (ticked, error) = (done, nil)
        Task {
            do { try await conversation.tick(row.job, due: row.due, done: done) }
            catch { (ticked, self.error) = (nil, error.localizedDescription) }
        }
    }
}

private struct PausedRow: View {
    @Environment(\.conversationActions) private var actions
    let job: Schedule.Job

    var body: some View {
        Button { actions.open(.job(job.id)) } label: {
            HStack(spacing: 13) {
                if let emoji = job.emoji { Text(emoji).font(.system(size: 17)).frame(width: 20) } else { Icon(.pause, size: 17).frame(width: 20) }
                Text(job.title).text(.body).lineLimit(1)
                Spacer(minLength: 0)
                Text(job.rule).text(.callout).lineLimit(1).foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            .frame(minHeight: rowHeight)
        }
        .buttonStyle(PressStyle())
    }
}

private struct More: View {
    @Environment(\.conversationActions) private var actions
    let after: String
    let first: Bool

    var body: some View {
        if !first { Rule() }
        Button { actions.open(.later(after: after)) } label: {
            HStack {
                Text("以后").text(.body).foregroundStyle(.secondary)
                Spacer()
                Icon(.forward, size: 15).foregroundStyle(.tertiary)
            }
            .frame(minHeight: rowHeight)
        }
        .buttonStyle(PressStyle())
        .padding(.leading, dayWidth)
        .padding(.vertical, 9)
    }
}

/// What Dou keeps an eye on, each with how it stood when he last looked.
private struct WatchedList: View {
    @Environment(\.conversationActions) private var actions
    let jobs: [Schedule.Job]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading("Dou 在盯的").padding(.bottom, 6)
            ForEach(jobs) { job in
                Button { actions.open(.job(job.id)) } label: {
                    HStack(spacing: 16) {
                        Emblem(job: job, size: 24)
                            .frame(width: 48, height: 48)
                            .background(Tokens.field, in: .rect(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(job.title).text(.body).lineLimit(1)
                                Spacer(minLength: 0)
                                if let at = job.lookedAt { Text(at.shortName).text(.callout).monospacedDigit().foregroundStyle(.tertiary).fixedSize() }
                            }
                            if let line = job.finding { Text(line).text(.callout).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                    .padding(.vertical, 11)
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}

private struct WatchedStrip: View {
    @Environment(\.conversationActions) private var actions
    let jobs: [Schedule.Job]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Heading("Dou 在盯的").padding(.horizontal, margin)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(jobs) { job in
                        Button { actions.open(.job(job.id)) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Emblem(job: job, size: 23).frame(height: 28).padding(.bottom, 6)
                                Text(job.title).text(.callout, weight: .medium).lineLimit(1)
                                if let line = job.finding {
                                    Text(line).text(.footnote).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 15)
                            .frame(width: 158, alignment: .leading)
                            .frame(minHeight: 138, maxHeight: .infinity, alignment: .top)
                            .background(Tokens.field, in: .rect(cornerRadius: 22, style: .continuous))
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, margin)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// A job of Dou's by its emoji, or before it has one, by the first letter of its name.
private struct Emblem: View {
    let job: Schedule.Job
    let size: CGFloat

    var body: some View {
        Text(job.emoji ?? String(job.title.prefix(1))).font(.system(size: job.emoji == nil ? size * 0.8 : size)).foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}

private extension Schedule.Job {
    var finding: String? {
        guard let text = found?.text, !text.isEmpty else { return nil }
        return Markdown.plainSummary(text)
    }
}

extension Date {
    /// The hour of today, the day before that: "10:35", "昨天", "周三".
    var shortName: String { dayName == "今天" ? clock : dayName }
}
