import SwiftUI

/// What Dou wrote, set as text to read: Markdown as paragraphs, headings, lists, tables and code, or exactly as a tool
/// supplied it (a mail draft keeps its addresses, links and blank lines).
public struct ReplyText: View {
    let text: String
    var verbatim = false
    var fillsWidth = true
    var streaming = false

    public init(_ text: String, verbatim: Bool = false, fillsWidth: Bool = true, streaming: Bool = false) {
        self.text = text
        self.verbatim = verbatim
        self.fillsWidth = fillsWidth
        self.streaming = streaming
    }

    public var body: some View {
        Group {
            if verbatim {
                Text(verbatim: text)
            } else {
                Blocks(blocks: Markdown.parse(text), streaming: streaming)
            }
        }
        .text(.body)
        .lineSpacing(5)
        .textSelection(.enabled)
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
    }
}

private struct Blocks: View {
    let blocks: [MarkdownBlock]
    var quoted = false
    var streaming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                let isLast = streaming && index == blocks.count - 1
                view(block, streaming: isLast).padding(.top, index == 0 ? 0 : gap(before: block, after: blocks[index - 1]))
            }
        }
    }

    /// A heading stays close to what it heads, and further from what came before it.
    private func gap(before block: MarkdownBlock, after previous: MarkdownBlock) -> CGFloat {
        if quoted { return 8 }
        if case .heading = previous { return 8 }
        if case .heading = block { return 22 }
        return 14
    }

    @ViewBuilder private func view(_ block: MarkdownBlock, streaming: Bool) -> some View {
        switch block {
        case .paragraph(let text):
            Text(inline(streaming ? Markdown.closeStreamingInline(text) : text)).fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let text):
            Text(inline(streaming ? Markdown.closeStreamingInline(text) : text))
                .text(level == 1 ? .title : .headline)
                .fixedSize(horizontal: false, vertical: true)
        case .list(let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { itemIndex, item in
                    let itemStreaming = streaming && itemIndex == items.count - 1
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        marker(item).frame(minWidth: 14, alignment: .trailing)
                        Text(inline(itemStreaming ? Markdown.closeStreamingInline(item.text) : item.text)).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(item.depth) * 20)
                }
            }
        case .table(let table):
            TableBlock(table: table)
        case .blockquote(let inner):
            Blocks(blocks: inner, quoted: true, streaming: streaming)
                .foregroundStyle(.secondary)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Capsule().fill(.separator).frame(width: 3) }
        case .code(_, let code):
            CodeBlock(code: code)
        case .rule:
            Divider().padding(.vertical, 4)
        }
    }

    @ViewBuilder private func marker(_ item: MarkdownListItem) -> some View {
        if let checked = item.checked {
            Icon(checked ? .ticked : .box, size: 15, filled: checked).foregroundStyle(checked ? .primary : .secondary)
        } else if item.marker.first?.isNumber == true {
            Text(item.marker).monospacedDigit().foregroundStyle(.secondary)
        } else {
            Text(item.depth == 0 ? "•" : "◦").foregroundStyle(.secondary)
        }
    }
}

/// Inline Markdown: emphasis, code in the monospaced face on a soft ground, links underlined in the text's own colour.
@MainActor func inline(_ text: String) -> AttributedString {
    guard var attributed = Markdown.inline(text) else {
        return AttributedString(text)
    }
    for run in attributed.runs {
        if run.inlinePresentationIntent?.contains(.code) == true {
            attributed[run.range].font = .system(.callout, design: .monospaced)
            attributed[run.range].backgroundColor = Color.primary.opacity(0.07)
        }
        if run.link != nil { attributed[run.range].underlineStyle = .single }
    }
    return attributed
}

/// A table without boxes: a rule under the header and between rows. Up to four columns share the column's width; a wider
/// table scrolls sideways.
private struct TableBlock: View {
    let table: MarkdownTable

    var body: some View {
        if table.headers.count <= 4 {
            grid(fills: true)
        } else {
            ScrollView(.horizontal) { grid(fills: false) }
        }
    }

    private func grid(fills: Bool) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(table.headers.enumerated()), id: \.offset) { column, header in
                    cell(header, column, fills: fills).text(.footnote, weight: .medium).foregroundStyle(.secondary)
                }
            }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, value in cell(value, column, fills: fills) }
                }
            }
        }
    }

    private func cell(_ text: String, _ column: Int, fills: Bool) -> some View {
        let alignment: Alignment = switch column < table.alignments.count ? table.alignments[column] : .leading {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
        return Text(inline(text))
            .lineSpacing(3)
            .multilineTextAlignment(alignment == .trailing ? .trailing : alignment == .center ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: fills ? .infinity : 260, alignment: alignment)
            .padding(.vertical, 9)
    }
}

private struct CodeBlock: View {
    let code: String
    @State private var copied = false

    var body: some View {
        ScrollView(.horizontal) {
            Text(verbatim: code)
                .text(.callout, design: .monospaced)
                .lineSpacing(4)
                .fixedSize()
                .padding(14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        .overlay(alignment: .topTrailing) {
            Button {
                Pasteboard.copy(code)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                Icon(copied ? .check : .copy, size: 14)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .padding(8)
            .help("复制代码")
            .accessibilityLabel(copied ? "已复制" : "复制代码")
        }
    }
}
