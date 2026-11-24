import AppKit
import DouKit
import SwiftUI

/// One entry of the conversation styled with `coss.com/ui`:
/// Max's message in a crisp bordered neutral bubble, Dou's reply unboxed beneath it,
/// `coss` outline citation badges, and `CossFrame` change cards.
struct ItemView: View {
    let item: Item

    var body: some View {
        switch (item.kind, item.entrance) {
        case (.notice, .schedule):
            VStack(alignment: .leading, spacing: 6) {
                ScheduleMeta(label: "定时提醒", time: item.at.short, instruction: nil)
                ReplyText(text: item.text)
            }
        case (.notice, _):
            EventLine(text: item.text)
        case (_, .schedule):
            VStack(alignment: .leading, spacing: 8) {
                ScheduleMeta(
                    label: item.isScheduledTest ? "定时任务试跑" : "定时任务",
                    time: item.at.short,
                    instruction: item.scheduleInstruction
                )
                Reply(item: item)
                ForEach(item.events, id: \.self) { EventLine(text: $0) }
                if !item.changes.isEmpty { ChangeCard(item: item) }
            }
        default:
            VStack(alignment: .leading, spacing: 20) {
                Prompt(item: item)
                Reply(item: item)
                ForEach(item.events, id: \.self) { EventLine(text: $0) }
                if !item.changes.isEmpty { ChangeCard(item: item) }
            }
        }
    }
}

/// Quiet left-aligned eyebrow above a scheduled reminder or scheduled task reply;
/// clicking a scheduled task's eyebrow optionally unfolds the underlying instruction.
private struct ScheduleMeta: View {
    let label: String
    let time: String
    let instruction: String?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let instruction, !instruction.isEmpty {
                Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                    header(expandable: true)
                }
                .buttonStyle(.plain)
                .help(expanded ? "收起任务指令" : "查看任务指令")
                if expanded {
                    Text(Markdown.inlinePlain(instruction))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.sub)
                        .lineSpacing(2.5)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.card, in: .rect(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.line, lineWidth: 1))
                }
            } else {
                header(expandable: false)
            }
        }
    }

    private func header(expandable: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "clock")
                .font(.system(size: 10))
            Text("\(label) · \(time)")
                .monospacedDigit()
            if expandable {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.faint)
        .contentShape(.rect)
    }
}

/// Something that happened rather than something said.
private struct EventLine: View {
    let text: String

    var body: some View {
        Text("\(Text(Image(systemName: "clock")).font(.system(size: 10))) \(text)")
            .font(.system(size: 12))
            .foregroundStyle(.sub)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

/// Max's message, with where it came from when that was not this app.
private struct Prompt: View {
    let item: Item

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if item.entrance != .app {
                Text("\(item.entrance.label) · \(item.at.short)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.faint)
                    .monospacedDigit()
                    .padding(.trailing, 4)
            }
            if let quote = item.quote {
                Text(quote.line)
                    .font(.system(size: 12))
                    .foregroundStyle(.sub)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.trailing, 4)
            }
            if !item.ownImages.isEmpty {
                MessageImages(names: item.ownImages)
            }
            if !item.prompt.isEmpty {
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                Text(item.prompt)
                    .font(.system(size: 14.5))
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .foregroundStyle(.ink)
                    .background(.bubble, in: shape)
                    .overlay(shape.strokeBorder(.line, lineWidth: 0.75))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 120)
    }
}

private struct MessageImages: View {
    let names: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(names, id: \.self) { name in
                MessageImageThumbnail(name: name)
            }
        }
    }
}

private struct MessageImageThumbnail: View {
    @Environment(Model.self) private var model
    let name: String
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220, maxHeight: 200)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(.line, lineWidth: 0.75))
            } else if failed {
                Label("图片不可用", systemImage: "photo")
                    .font(.system(size: 12))
                    .foregroundStyle(.sub)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.card, in: .rect(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.line))
            } else {
                shape
                    .fill(.frameBg)
                    .frame(width: 120, height: 90)
                    .overlay(ProgressView().controlSize(.small))
            }
        }
        .task(id: name) {
            if let data = await model.conversation.imageData(name), let decoded = NSImage(data: data) {
                image = decoded
            } else {
                failed = true
            }
        }
    }
}

private struct Reply: View {
    let item: Item
    @State private var copied = false
    @State private var showingSources = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch item.status {
            case .queued:
                CossBadge(text: "排队中", icon: "clock", variant: .secondary)
            case .running:
                Thinking(item: item)
                if !item.text.isEmpty { ReplyText(text: item.text).padding(.top, 4) }
            case .done, .stopped, .unfinished:
                if !item.steps.isEmpty { StepsFold(item: item) }
                if item.status == .unfinished {
                    Label("未完成：\(item.text)", systemImage: "exclamationmark.triangle")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.dangerFg)
                } else if !item.text.isEmpty {
                    ReplyText(text: item.text)
                }
                if item.status == .stopped {
                    CossBadge(text: "已停止", variant: .secondary)
                }
            }
            if !item.citations.isEmpty {
                Citations(citations: item.citations).padding(.top, 4)
            }
            if canCopy || !item.links.isEmpty {
                HStack(spacing: 8) {
                    if canCopy { copyButton }
                    if !item.links.isEmpty {
                        SourcesPill(links: item.links, isPresented: $showingSources)
                    }
                }
                .padding(.top, 2)
            }
        }
        .contextMenu {
            if !item.text.isEmpty {
                Button("复制回复", systemImage: "doc.on.doc", action: copy)
            }
        }
    }

    private var canCopy: Bool {
        item.status == .done && !item.text.isEmpty
    }

    private var copyButton: some View {
        Button(action: copy) {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(copied ? .okFg : .sub)
        }
        .buttonStyle(.coss(.ghost, size: .icon))
        .help(copied ? "已复制" : "复制回复")
        .accessibilityLabel("复制回复")
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.text, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// Live tool/thinking status: pulsing dot + current step, expandable when multiple steps ran.
private struct Thinking: View {
    let item: Item
    @State private var expanded = false

    private var statusText: String {
        if item.background { return "已转到后台" }
        return item.steps.last?.line ?? (item.text.isEmpty ? "正在思考…" : "正在写…")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if item.steps.count > 1 { withAnimation(.snappy) { expanded.toggle() } }
            } label: {
                HStack(spacing: 7) {
                    TimelineView(.periodic(from: .now, by: 0.7)) { context in
                        let pulse = Int(context.date.timeIntervalSinceReferenceDate / 0.7).isMultiple(of: 2)
                        Circle()
                            .fill(.ink)
                            .frame(width: 7, height: 7)
                            .opacity(pulse ? 0.9 : 0.3)
                            .animation(.easeInOut(duration: 0.6), value: pulse)
                    }
                    Text(statusText).lineLimit(1)
                    if item.steps.count > 1 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if expanded && item.steps.count > 1 {
                StepTimeline(steps: item.steps)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(.sub)
    }
}

/// A finished task's tool steps, folded behind "搜了 2 次网页 · 15.5 s ›" and expanding into an activity timeline.
private struct StepsFold: View {
    let item: Item
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy) { isExpanded.toggle() } } label: {
                HStack(spacing: 4) {
                    Text(item.stepsLine)
                        .monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if isExpanded {
                StepTimeline(steps: item.steps)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(.sub)
        .padding(.bottom, 2)
    }
}

/// Vertical activity timeline for tool calls: clean hairline rail + semantic icons + compact subjects.
private struct StepTimeline: View {
    let steps: [Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                HStack(spacing: 8) {
                    Image(systemName: step.symbolName)
                        .font(.system(size: 11))
                        .foregroundStyle(.faint)
                        .frame(width: 14)
                    Text(step.line)
                        .font(.system(size: 12))
                        .foregroundStyle(.sub)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.leading, 12)
        .padding(.vertical, 2)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(.line)
                .frame(width: 1.5)
                .padding(.leading, 3)
        }
    }
}

/// Crisp `coss.com/ui` outline button opening a popover with every cited webpage's title and domain.
private struct SourcesPill: View {
    let links: [WebLink]
    @Binding var isPresented: Bool
    @Environment(\.openURL) private var openURL

    private var label: String {
        guard let first = links.first else { return "来源" }
        return links.count == 1 ? first.site : "\(first.site) 等 \(links.count) 个来源"
    }

    var body: some View {
        Button { isPresented.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                    .font(.system(size: 11))
                    .foregroundStyle(.sub)
                Text(label)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.coss(.outline, size: .xs))
        .accessibilityLabel("查看 \(links.count) 个网页来源")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("网页来源")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.ink)
                    Spacer()
                    CossBadge(text: "\(links.count)", variant: .secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                CossSeparator()
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(links) { link in
                            Button {
                                if let url = URL(string: link.url) { openURL(url) }
                                isPresented = false
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "globe")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.sub)
                                        .frame(width: 24, height: 24)
                                        .background(.frameBg, in: .rect(cornerRadius: 7, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(link.title.isEmpty ? link.site : link.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(.ink)
                                            .lineLimit(2)
                                        Text(link.site)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.sub)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.faint)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .frame(width: 320)
            .frame(maxHeight: 340)
            .background(.card)
        }
    }
}

/// The quoted note sources, rendered as crisp `coss.com/ui` outline badges opening the note at its line.
private struct Citations: View {
    @Environment(Model.self) private var model
    let citations: [Citation]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(citations.enumerated()), id: \.offset) { index, citation in
                let samePath = index > 0 && citations[index - 1].path == citation.path
                Button(samePath ? ":\(citation.line)" : "\((citation.path as NSString).lastPathComponent):\(citation.line)") {
                    model.inspect(.note(path: citation.path, line: citation.line))
                }
                .buttonStyle(CitationStyle(isFirst: index == 0))
                .help("\(citation.path) 第 \(citation.line) 行：\(citation.quote)")
                .accessibilityLabel("引用 \(citation.path) 第 \(citation.line) 行：\(citation.quote)")
            }
        }
    }
}

private struct CitationStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    let isFirst: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.ink)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.card, in: shape)
            .overlay(shape.strokeBorder(isFirst ? .ink.opacity(0.32) : .inputLine, lineWidth: 0.75))
            .shadow(color: .black.opacity(scheme == .dark ? 0.2 : 0.03), radius: 1, y: 0.5)
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

/// Signature `coss.com/ui` `Frame` change card: muted outer bezel + elevated white/charcoal panel + crisp outline actions.
private struct ChangeCard: View {
    @Environment(Model.self) private var model
    let item: Item

    var body: some View {
        CossFrame {
            CossFramePanel(padding: EdgeInsets(top: 11, leading: 13, bottom: 11, trailing: 13)) {
                HStack(spacing: 10) {
                    Image(systemName: "pencil")
                        .font(.system(size: 12))
                        .foregroundStyle(.sub)
                        .frame(width: 26, height: 26)
                        .background(.frameBg, in: .rect(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.changes.map { ($0 as NSString).lastPathComponent }.joined(separator: "、"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.ink)
                        if !item.commit.isEmpty {
                            Text(item.commit)
                                .font(.system(size: 12))
                                .foregroundStyle(.sub)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if item.changes.count == 1 {
                        Button("查看") { model.inspect(.note(path: item.changes[0], line: nil)) }
                            .buttonStyle(.coss(.outline, size: .xs))
                    } else {
                        Menu("查看") {
                            ForEach(item.changes, id: \.self) { path in
                                Button(path) { model.inspect(.note(path: path, line: nil)) }
                            }
                        }
                        .menuStyle(.button)
                        .menuIndicator(.hidden)
                        .buttonStyle(.coss(.outline, size: .xs))
                    }
                    if item.undoable {
                        Button("撤销") { Task { await model.undo(item) } }
                            .buttonStyle(.coss(.outline, size: .xs))
                    }
                }
            }
        }
        .frame(maxWidth: 480, alignment: .leading)
    }
}
