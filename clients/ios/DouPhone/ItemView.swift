import DouKit
import SwiftUI
import UIKit

/// One entry of the conversation: Max's message in a bubble and Dou's reply beneath it without one, then what the reply
/// changed; or a centred event line for what happened without Max asking.
struct ItemView: View {
    let item: Item
    let open: (NoteReference) -> Void

    var body: some View {
        if item.kind == .notice {
            // A scheduled message that was sent, or a job changed from an app, already worded by the service.
            EventLine(text: item.entrance == .schedule ? "定时提醒 · \(item.text) · \(item.at.short)" : item.text)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                // Only Max's own messages sit in a bubble; a scheduled job's message came from the program.
                if item.entrance == .schedule {
                    EventLine(text: "\(item.prompt) · \(item.at.short)")
                } else {
                    PromptBubble(item: item)
                }
                ReplyView(item: item, open: open)
                ForEach(item.events, id: \.self) { EventLine(text: $0) }
                if !item.changes.isEmpty { ChangeCard(item: item, open: open) }
            }
        }
    }
}

private struct PromptBubble: View {
    let item: Item

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let place = item.entrance.place {
                Text("\(place) · \(item.at.short)")
                    .font(.dou(11))
                    .foregroundStyle(Color.faint)
            }
            if let quote = item.quote {
                Text(quote.line)
                    .font(.dou(12))
                    .foregroundStyle(Color.sub)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if !item.ownImages.isEmpty {
                MessageImages(names: item.ownImages)
            }
            if !item.prompt.isEmpty {
                Text(item.prompt)
                    .font(.dou(13))
                    .foregroundStyle(Color.onInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.ink, in: .rect(cornerRadius: 18))
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 64)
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
    @Environment(Conversation.self) private var conversation
    let name: String
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 200, maxHeight: 160)
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line) }
            } else if failed {
                Label("图片不可用", systemImage: "photo")
                    .font(.dou(12))
                    .foregroundStyle(Color.sub)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.card, in: .rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.line) }
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.card)
                    .frame(width: 110, height: 84)
                    .overlay { ProgressView() }
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line) }
            }
        }
        .task(id: name) {
            if let data = await conversation.imageData(name), let decoded = UIImage(data: data) {
                image = decoded
            } else {
                failed = true
            }
        }
    }
}

private struct ReplyView: View {
    let item: Item
    let open: (NoteReference) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if item.isInConversation {
                Thinking(step: item.steps.last)
            } else if item.status == .running {
                Label { Text("在后台进行") } icon: { ProgressView().controlSize(.mini) }
                    .font(.dou(12))
                    .foregroundStyle(Color.faint)
            } else if !item.steps.isEmpty {
                StepsLine(item: item)
            }
            if let state {
                Text(state).font(.dou(12)).foregroundStyle(Color.faint)
            }
            if !item.text.isEmpty {
                MarkdownText(item.text)
                    .font(.dou(14))
                    .lineSpacing(4)
                    .foregroundStyle(item.status == .unfinished ? Color.sub : .ink)
                    .textSelection(.enabled)
                    .contextMenu {
                        Button("复制回复", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = item.text
                        }
                    }
            }
            if !item.citations.isEmpty || !item.links.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(Array(item.citations.enumerated()), id: \.element.id) { index, citation in
                        // A citation of the same note as the one before it shows only its line, as ":36".
                        let short = index > 0 && item.citations[index - 1].path == citation.path
                        CitationCapsule(citation: citation, short: short, first: index == 0) {
                            open(NoteReference(path: citation.path, line: citation.line))
                        }
                    }
                    ForEach(item.links) { LinkCapsule(link: $0) }
                }
                .padding(.top, 2)
            }
        }
    }

    /// Statuses that need words; a running task shows what it is doing instead.
    private var state: String? {
        switch item.status {
        case .queued: "排队中"
        case .stopped: "已停止"
        case .unfinished: "未完成"
        case .running, .done: nil
        }
    }
}

/// The task Dou is working on in the conversation: the logo, three dots, and its last step.
private struct Thinking: View {
    let step: Step?

    var body: some View {
        HStack(spacing: 8) {
            Logo(size: 26)
            TimelineView(.periodic(from: .now, by: 0.35)) { context in
                let lit = Int(context.date.timeIntervalSinceReferenceDate / 0.35) % 3
                HStack(spacing: 3) {
                    ForEach(0..<3) { Circle().frame(width: 5, height: 5).opacity($0 == lit ? 1 : 0.45) }
                }
            }
            if let step { Text(step.label).lineLimit(1) }
        }
        .font(.dou(12))
        .foregroundStyle(Color.faint)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(step.map { "Dou 正在\($0.label)" } ?? "Dou 正在想")
    }
}

/// The steps of a finished task, folded into one line that opens them.
private struct StepsLine: View {
    let item: Item
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.system(size: 6))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text(item.lookups)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if expanded {
                ForEach(Array(item.steps.enumerated()), id: \.offset) { _, step in
                    Text(step.label).lineLimit(2).padding(.leading, 11)
                }
            }
        }
        .font(.dou(12))
        .foregroundStyle(Color.faint)
    }
}

private struct CitationCapsule: View {
    let citation: Citation
    let short: Bool
    /// The first citation is the answer's main source, so its outline is drawn in ink.
    let first: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: short ? ":\(citation.line)" : "\(citation.path.fileName):\(citation.line)")
                .font(.dou(12))
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Color.canvas, in: .capsule)
                .overlay(Capsule().strokeBorder(first ? Color.ink : .line))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(citation.path) 第 \(citation.line) 行")
        .accessibilityHint(citation.quote)
    }
}

/// A web page the answer cites, as its site; it opens in the browser.
private struct LinkCapsule: View {
    let link: WebLink
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let url = URL(string: link.url) { openURL(url) }
        } label: {
            Label(link.site, systemImage: "globe")
                .font(.dou(12))
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Color.canvas, in: .capsule)
                .overlay(Capsule().strokeBorder(Color.line))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("网页 \(link.title)")
        .accessibilityHint(link.url)
    }
}

/// The notes a task changed and what became of them in git, with a way to look and, while it can, to undo.
private struct ChangeCard: View {
    let item: Item
    let open: (NoteReference) -> Void
    @Environment(Conversation.self) private var conversation
    @State private var undoing = false
    @State private var error: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil").font(.dou(13)).foregroundStyle(Color.sub)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.changes.map(\.fileName).joined(separator: "、"))
                    .font(.dou(13, .semibold))
                    .foregroundStyle(Color.ink)
                if !item.commit.isEmpty { Text(item.commit).font(.dou(12)).foregroundStyle(Color.sub) }
                if let error { Text(error).font(.dou(12)).foregroundStyle(.red) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if item.changes.count == 1 {
                Button("查看") { open(NoteReference(path: item.changes[0])) }
            } else {
                Menu("查看") {
                    ForEach(item.changes, id: \.self) { path in Button(path) { open(NoteReference(path: path)) } }
                }
            }
            if item.undoable {
                Button("撤销", action: undo).disabled(undoing).rehearsal("撤销", undo)
            }
        }
        .buttonStyle(.pill)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.card, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.line) }
    }

    /// The card updates from the item's event once the revert is committed.
    private func undo() {
        undoing = true
        error = nil
        Task {
            do { try await conversation.undo(item) } catch { self.error = error.localizedDescription }
            undoing = false
        }
    }
}

/// Something that happened without Max asking, centred and grey.
private struct EventLine: View {
    let text: String

    var body: some View {
        Text("\(Text(Image(systemName: "clock")).font(.dou(10))) \(text)")
            .font(.dou(12))
            .foregroundStyle(Color.sub)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

extension NoteReference {
    init(path: String) { self.init(path: path, line: nil) }
}
