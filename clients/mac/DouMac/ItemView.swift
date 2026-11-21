import AppKit
import DouKit
import SwiftUI

/// One entry of the conversation: Max's message in a bubble and Dou's reply beneath it with no bubble, or an event line.
/// A scheduled job's message was not Max's, so it is an event line too.
struct ItemView: View {
    let item: Item

    var body: some View {
        switch (item.kind, item.entrance) {
        case (.notice, .schedule):
            EventLine(text: "定时提醒 · \(item.text) · \(item.at.short)")
        case (.notice, _):
            EventLine(text: item.text)
        default:
            VStack(alignment: .leading, spacing: 16) {
                if item.entrance == .schedule { EventLine(text: item.prompt) } else { Prompt(item: item) }
                Reply(item: item)
                ForEach(item.events, id: \.self) { EventLine(text: $0) }
                if !item.changes.isEmpty { ChangeCard(item: item) }
            }
        }
    }
}

/// Something that happened rather than something said.
private struct EventLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "clock").font(.system(size: 9))
            Text(text)
        }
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
                Text("\(item.entrance.label) · \(item.at.short)").font(.system(size: 11)).foregroundStyle(.faint)
            }
            if let quote = item.quote {
                Text(quote.line)
                    .font(.system(size: 12))
                    .foregroundStyle(.sub)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if !item.ownImages.isEmpty {
                MessageImages(names: item.ownImages)
            }
            if !item.prompt.isEmpty {
                Text(item.prompt)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .foregroundStyle(.onInk)
                    .background(.ink, in: .rect(cornerRadius: 18))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 130)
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
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 240, maxHeight: 180)
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.line))
            } else if failed {
                Label("图片不可用", systemImage: "photo")
                    .font(.system(size: 12))
                    .foregroundStyle(.sub)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.card, in: .rect(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line))
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.card)
                    .frame(width: 120, height: 90)
                    .overlay(ProgressView().controlSize(.small))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.line))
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
    @State private var hovered = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch item.status {
            case .queued:
                Text("排队中").font(.system(size: 12)).foregroundStyle(.faint)
            case .running:
                Thinking(item: item)
                if !item.text.isEmpty { ReplyText(text: item.text).padding(.top, 10) }
            case .done, .stopped, .unfinished:
                if !item.steps.isEmpty { StepsFold(item: item).padding(.bottom, 6) }
                if item.status == .unfinished {
                    Label("未完成：\(item.text)", systemImage: "exclamationmark.triangle").foregroundStyle(.sub)
                } else if !item.text.isEmpty {
                    ReplyText(text: item.text)
                }
                if item.status == .stopped { Text("已停止").font(.system(size: 12)).foregroundStyle(.faint).padding(.top, 6) }
            }
            if !item.citations.isEmpty || !item.links.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Citations(citations: item.citations, links: item.links)
                    Spacer(minLength: 0)
                    if canCopy { copyButton }
                }
                .padding(.top, 10)
            } else if canCopy {
                copyButton
                    .padding(.top, 6)
            }
        }
        .onHover { hovered = $0 }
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
            HStack(spacing: 3) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                if copied { Text("已复制") }
            }
            .font(.system(size: 11))
            .foregroundStyle(copied ? .ok : .faint)
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .opacity(hovered || copied ? 1 : 0)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .help("复制回复")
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

/// While Dou works: its logo, three dots and what it is doing now.
private struct Thinking: View {
    let item: Item

    var body: some View {
        HStack(spacing: 8) {
            Logo(size: 26)
            TimelineView(.periodic(from: .now, by: 0.4)) { context in
                let lit = Int(context.date.timeIntervalSinceReferenceDate / 0.4) % 3
                HStack(spacing: 3) {
                    ForEach(0..<3) { Circle().fill(.faint).opacity($0 == lit ? 1 : 0.45).frame(width: 5, height: 5) }
                }
            }
            Text(item.background ? "已转到后台" : item.steps.last?.line ?? (item.text.isEmpty ? "正在想" : "正在写"))
        }
        .font(.system(size: 12))
        .foregroundStyle(.faint)
    }
}

/// A finished task's tool steps, folded behind "查了 N 处笔记 · 13.7 s".
private struct StepsFold: View {
    let item: Item
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { withAnimation(.snappy) { isExpanded.toggle() } } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrowtriangle.right.fill").font(.system(size: 6)).rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Text(item.stepsLine)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if isExpanded {
                ForEach(Array(item.steps.enumerated()), id: \.offset) { _, step in Text(step.line).padding(.leading, 10) }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.faint)
    }
}

/// The quoted sources, as capsules that open the note at the line; the first is outlined in ink. A citation from the same
/// note as the one before it shows only its line. The web pages the answer cites follow as their sites, opening the browser.
private struct Citations: View {
    @Environment(Model.self) private var model
    @Environment(\.openURL) private var openURL
    let citations: [Citation]
    let links: [WebLink]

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
            ForEach(links) { link in
                Button {
                    if let url = URL(string: link.url) { openURL(url) }
                } label: {
                    Label(link.site, systemImage: "globe")
                }
                .buttonStyle(CitationStyle(isFirst: false))
                .help("\(link.title)\n\(link.url)")
                .accessibilityLabel("网页 \(link.title)")
            }
        }
    }
}

private struct CitationStyle: ButtonStyle {
    let isFirst: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.surface, in: .capsule)
            .overlay(Capsule().strokeBorder(isFirst ? .ink : .line))
            .contentShape(.capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// The notes a task changed, what became of them in git, and the way to look at or undo them.
private struct ChangeCard: View {
    @Environment(Model.self) private var model
    let item: Item

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil").foregroundStyle(.sub)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.changes.map { ($0 as NSString).lastPathComponent }.joined(separator: "、")).fontWeight(.semibold)
                if !item.commit.isEmpty { Text(item.commit).font(.system(size: 12)).foregroundStyle(.sub) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if item.changes.count == 1 {
                Button("查看") { model.inspect(.note(path: item.changes[0], line: nil)) }
            } else {
                Menu("查看") {
                    ForEach(item.changes, id: \.self) { path in Button(path) { model.inspect(.note(path: path, line: nil)) } }
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
            }
            if item.undoable {
                Button("撤销") { Task { await model.undo(item) } }
            }
        }
        .buttonStyle(.pill)
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: 460, alignment: .leading)
        .background(.card, in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.line))
    }
}
