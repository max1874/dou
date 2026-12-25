import SwiftUI

/// A change to the schedule as the Core words it ("已加定时任务 · 每月 5 日 08:00 · …", kept whole for Feishu and the model),
/// drawn as a mark and the job, as a changed note is the pencil and its name (Max, 2026-12-15: "「改了」类似的都清理掉").
struct ScheduleChange: View {
    let line: String

    var body: some View {
        let parsed = ScheduleReceipt.single(line)
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Icon(parsed.icon, size: 11)
            Text(parsed.summary)
        }
        .accessibilityLabel(line)
    }
}

/// Structured, noise-free representation of schedule events: pairs legacy add+delete reschedules, strips current-year
/// prefixes and raw URLs so receipts stay scannable in one glance.
struct ScheduleReceipt: Identifiable, Hashable {
    enum Kind: Hashable { case edited, added, paused, resumed, removed, other }

    let id: String
    let kind: Kind
    let timing: String
    let title: String
    let rawTitle: String

    var icon: Icon.Kind {
        switch kind {
        case .edited, .added, .resumed, .other: .clock
        case .paused: .pause
        case .removed: .close
        }
    }

    var summary: String {
        switch (timing.isEmpty, title.isEmpty) {
        case (false, false): "\(timing) · \(title)"
        case (false, true): timing
        case (true, false): title
        case (true, true): ""
        }
    }

    private static let prefixes: [(String, Kind)] = [
        ("已改定时任务 · ", .edited),
        ("已加定时任务 · ", .added),
        ("已恢复定时任务 · ", .resumed),
        ("已暂停定时任务 · ", .paused),
        ("已删定时任务 · ", .removed),
    ]

    static func single(_ line: String) -> ScheduleReceipt {
        for (prefix, kind) in prefixes where line.hasPrefix(prefix) {
            let body = String(line.dropFirst(prefix.count))
            let parts = body.components(separatedBy: " · ")
            if parts.count >= 2 {
                let rawTiming = parts[0]
                let rawTitle = parts.dropFirst().joined(separator: " · ")
                return ScheduleReceipt(
                    id: line,
                    kind: kind,
                    timing: compactTiming(rawTiming, prefix: kind == .removed ? "已取消 · " : kind == .paused ? "已暂停 · " : ""),
                    title: cleanTitle(rawTitle),
                    rawTitle: rawTitle
                )
            }
            return ScheduleReceipt(id: line, kind: kind, timing: "", title: cleanTitle(body), rawTitle: body)
        }
        return ScheduleReceipt(id: line, kind: .other, timing: "", title: cleanTitle(line), rawTitle: line)
    }

    /// Parses and merges schedule events from one task: pairs legacy `已加` + `已删` of the same reminder into one
    /// reschedule entry (`oldWhen → newWhen`) so old conversation history renders just as cleanly as new turns.
    static func parse(_ events: [String]) -> [ScheduleReceipt] {
        let parsed = events.map(single)
        var used = Set<Int>()
        var merged: [ScheduleReceipt] = []

        for (i, item) in parsed.enumerated() where item.kind == .added && !used.contains(i) {
            if let j = parsed.indices.first(where: { !used.contains($0) && parsed[$0].kind == .removed && parsed[$0].rawTitle == item.rawTitle }) {
                used.insert(i)
                used.insert(j)
                let oldTime = parsed[j].timing.replacingOccurrences(of: "已取消 · ", with: "")
                let combinedTiming = oldTime.isEmpty || oldTime == item.timing ? item.timing : compactTiming("\(oldTime) → \(item.timing)")
                merged.append(ScheduleReceipt(
                    id: "\(parsed[j].id)->\(item.id)",
                    kind: .edited,
                    timing: combinedTiming,
                    title: item.title,
                    rawTitle: item.rawTitle
                ))
            }
        }
        for (i, item) in parsed.enumerated() where !used.contains(i) {
            merged.append(item)
        }
        return merged
    }

    private static func compactTiming(_ raw: String, prefix: String = "") -> String {
        let year = Calendar(identifier: .gregorian).component(.year, from: Date.now)
        var text = raw.replacingOccurrences(of: "\(year)-", with: "")
        // Drop redundant "MM-DD 起" when it's today's recurring rule so "12-16 起每天 21:30" reads "每天 21:30".
        text = text.replacingOccurrences(of: #"\b\d{2}-\d{2}\s*起(?=(?:每|周))"#, with: "", options: .regularExpression)
        // Compress "12-21 20:00 → 12-21 21:30" to "12-21 20:00 → 21:30" and "每天 20:00 → 每天 21:30" to "每天 20:00 → 21:30".
        let arrow = text.components(separatedBy: " → ")
        if arrow.count == 2 {
            let lhs = arrow[0].split(separator: " ")
            let rhs = arrow[1].split(separator: " ")
            if lhs.count >= 2 && rhs.count >= 2 && lhs.dropLast() == rhs.dropLast() {
                text = "\(arrow[0]) → \(rhs.last!)"
            }
        }
        return prefix + text.trimmingCharacters(in: .whitespaces)
    }

    private static func cleanTitle(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        text = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "。.,;；")))
        return text.isEmpty ? raw : text
    }
}

/// Shared popover (macOS) / content-hugging sheet (iOS) container for message context-menu details.
private struct DetailSheet<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var sheetHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content
            }
            #if os(iOS)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 20)
            #else
            .padding(14)
            #endif
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { sheetHeight = $0 }
        }
        #if os(macOS)
        .frame(width: 320)
        .frame(maxHeight: 380)
        #else
        .presentationDetents(sheetHeight > 0 ? [.height(min(max(sheetHeight + 12, 160), 460)), .large] : [.medium])
        .presentationDragIndicator(.visible)
        #endif
    }
}

/// Turn change details opened from the message's context menu (`查看改动`): merged reminder edits, changed note links,
/// and a clearly scoped undo for the whole commit.
struct ReceiptDetailView: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    let item: Item
    let close: () -> Void
    @Binding var confirmsUndo: Bool
    @Binding var undoing: Bool

    private var undone: Bool { item.commit.hasPrefix("已撤销") }
    private var scheduleItems: [ScheduleReceipt] { ScheduleReceipt.parse(item.events) }
    private var notes: [String] { item.listedChanges }

    var body: some View {
        DetailSheet {
            if !scheduleItems.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(scheduleItems) { entry in
                        Button {
                            close()
                            if let job = matchingJob(for: entry) {
                                actions.open(.job(job.id))
                            } else {
                                actions.open(.schedule)
                            }
                        } label: {
                            HStack(alignment: .center, spacing: 8) {
                                HStack(alignment: .top, spacing: 9) {
                                    Icon(entry.icon, size: 13)
                                        .foregroundStyle(entry.kind == .removed ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.secondary))
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 3) {
                                        if !entry.timing.isEmpty {
                                            Text(entry.timing)
                                                .text(.caption, weight: .medium)
                                                .foregroundStyle(.secondary)
                                                .monospacedDigit()
                                        }
                                        if !entry.title.isEmpty {
                                            Text(entry.title)
                                                .text(.footnote)
                                                .foregroundStyle(.primary)
                                                .lineLimit(3)
                                                .multilineTextAlignment(.leading)
                                        }
                                    }
                                }
                                Spacer(minLength: 4)
                                Icon(.forward, size: 10).foregroundStyle(.tertiary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !scheduleItems.isEmpty && !notes.isEmpty {
                Rule()
            }

            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(notes, id: \.self) { path in
                        Button {
                            close()
                            actions.open(.note(NoteReference(path: path)))
                        } label: {
                            HStack(spacing: 9) {
                                Icon(undone ? .undo : .pencil, size: 13).foregroundStyle(.secondary)
                                Text(path.noteName).text(.footnote, weight: .medium).foregroundStyle(.primary).lineLimit(1)
                                Spacer(minLength: 4)
                                Icon(.forward, size: 10).foregroundStyle(.tertiary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if item.undoable && !undone {
                Rule()
                Button {
                    close()
                    Task {
                        try? await Task.sleep(for: .milliseconds(300))
                        confirmsUndo = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        Icon(.undo, size: 13)
                        Text("撤销这次改动").text(.footnote, weight: .medium)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Tokens.danger)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(undoing)
            } else if undone {
                Rule()
                HStack(spacing: 6) {
                    Icon(.undo, size: 12)
                    Text(item.commit.isEmpty ? "已撤销" : item.commit).text(.caption)
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    private func matchingJob(for entry: ScheduleReceipt) -> Schedule.Job? {
        guard let jobs = conversation.schedule?.jobs else { return nil }
        return jobs.first { job in
            let label = job.name ?? job.text
            return label == entry.rawTitle || job.text == entry.rawTitle || (!entry.title.isEmpty && label.contains(entry.title))
        }
    }
}

/// Web sources opened from the message's context menu (`网页来源`).
struct WebSourcesDetailView: View {
    let links: [WebLink]
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        DetailSheet {
            ForEach(links) { link in
                Button {
                    if let url = URL(string: link.url) { openURL(url) }
                    close()
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(link.title.isEmpty ? link.site : link.title)
                                .text(.footnote, weight: .medium)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(link.site).text(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Icon(.forward, size: 10).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Verified `~/AI` source excerpts opened from the message's context menu (`查看出处`), each jumping to its note line.
struct CitationsDetailView: View {
    @Environment(\.conversationActions) private var actions
    let citations: [Citation]
    let close: () -> Void

    var body: some View {
        let unique = citations.reduce(into: [Citation]()) { if !$0.contains($1) { $0.append($1) } }
        DetailSheet {
            ForEach(unique) { citation in
                Button {
                    close()
                    actions.open(.note(NoteReference(citation)))
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            let quote = Markdown.plainSummary(citation.quote)
                            if !quote.isEmpty {
                                Text(quote)
                                    .text(.footnote)
                                    .foregroundStyle(.primary)
                                    .lineSpacing(4)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                                    .textRenderer(Marker())
                                    .padding(.horizontal, 3)
                            }
                            Text("\(citation.path.noteName) · 第 \(citation.line) 行")
                                .text(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Icon(.forward, size: 10).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(citation.path)
                .accessibilityLabel("出处：\(citation.path) 第 \(citation.line) 行：\(citation.quote)")
            }
        }
    }
}

public extension String {
    /// A note as citations name it: "投资", not "Money/投资.md".
    var noteName: String { ((self as NSString).lastPathComponent as NSString).deletingPathExtension }
    /// The folder a note is in, or nothing at the top.
    var noteFolder: String { (self as NSString).deletingLastPathComponent }
}
