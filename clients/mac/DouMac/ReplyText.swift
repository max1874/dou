import AppKit
import DouKit
import SwiftUI

/// Dou's reply as Markdown: ChatGPT-style crisp desktop typography, indented lists with generous item spacing,
/// tightly bound headings, and clean full-width editorial tables.
struct ReplyText: View {
    @Environment(\.douScale) private var scale
    let text: String
    var verbatim = false
    /// Inside a bubble the text is set tighter and the bubble takes the text's own width, so a short reply stays short.
    var inBubble = false

    var body: some View {
        Group {
            if verbatim {
                Text(verbatim: text)
            } else {
                MarkdownBlocksView(blocks: Markdown.parse(text), scale: scale, tight: inBubble)
            }
        }
        .font(.system(size: round((inBubble ? 14 : 15.5) * scale * 2) / 2))
        .lineSpacing(round((inBubble ? 3 : 5.5) * scale * 2) / 2)
        .textSelection(.enabled)
        .frame(maxWidth: inBubble ? nil : .infinity, alignment: .leading)
    }
}

private struct MarkdownBlocksView: View {
    let blocks: [MarkdownBlock]
    var scale: CGFloat = 1.0
    var compact = false
    var tight = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                blockView(block)
                    .padding(.top, index == 0 ? 0 : spacing(before: block, after: blocks[index - 1]))
            }
        }
        .frame(maxWidth: tight ? nil : .infinity, alignment: .leading)
    }

    private func spacing(before block: MarkdownBlock, after previous: MarkdownBlock) -> CGFloat {
        if compact { return 8 }
        if tight { return 10 }
        if case .heading = previous {
            if case .heading = block { return 14 }
            return 6
        }
        switch block {
        case .heading(let level, _):
            switch level {
            case 1: return 24
            case 2: return 20
            case 3: return 16
            default: return 14
            }
        case .table, .code: return 16
        case .rule: return 18
        case .blockquote: return 16
        case .list: return 14
        case .paragraph: return 18
        }
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let text):
            Text(Self.inline(text, scale: scale))
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let text):
            Text(Self.inline(text, scale: scale))
                .font(.system(size: round(headingSize(level) * scale * 2) / 2, weight: level <= 2 ? .bold : .semibold))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        case .list(let items):
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    let isOrdered = item.marker.first?.isNumber == true
                    HStack(alignment: .top, spacing: 11) {
                        if let checked = item.checked {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .font(.system(size: round(13.5 * scale * 2) / 2))
                                .foregroundStyle(checked ? .ink : .sub)
                                .padding(.top, 3)
                        } else if isOrdered {
                            Text(item.marker)
                                .font(.system(size: round(15.5 * scale * 2) / 2, weight: .semibold))
                                .foregroundStyle(.ink)
                                .monospacedDigit()
                        } else if item.depth == 0 {
                            Circle()
                                .fill(.ink)
                                .frame(width: 3.5, height: 3.5)
                                .padding(.top, 10)
                        } else {
                            Circle()
                                .strokeBorder(.ink, lineWidth: 1)
                                .frame(width: 4, height: 4)
                                .padding(.top, 10)
                        }
                        Text(Self.inline(item.text, scale: scale))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 10 + CGFloat(item.depth) * 18)
                }
            }
        case .table(let table):
            TableBlockView(table: table, scale: scale)
        case .blockquote(let inner):
            MarkdownBlocksView(blocks: inner, scale: scale, compact: true)
                .foregroundStyle(.sub)
                .padding(.leading, 14)
                .padding(.vertical, 3)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(.line)
                        .frame(width: 3)
                }
        case .code(let language, let code):
            CodeBlockView(language: language, code: code)
        case .rule:
            Rectangle()
                .fill(.line)
                .frame(height: 1)
                .padding(.vertical, 4)
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: 22
        case 2: 19
        case 3: 17
        default: 15.5
        }
    }

    static func inline(_ text: String, scale: CGFloat = 1.0) -> AttributedString {
        guard var attributed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return AttributedString(text)
        }
        let codeSize = round(14 * scale * 2) / 2
        for run in attributed.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                attributed[run.range].font = .system(size: codeSize, design: .monospaced)
                attributed[run.range].backgroundColor = Color.selected
            }
            if run.link != nil {
                attributed[run.range].underlineStyle = .single
                attributed[run.range].foregroundColor = Color.ink
            }
        }
        return attributed
    }
}

/// Editorial borderless table: spans full width for up to 4 columns on desktop; scrolls horizontally when wider.
private struct TableBlockView: View {
    let table: MarkdownTable
    var scale: CGFloat = 1.0

    private var fillsWidth: Bool { table.headers.count <= 4 }

    var body: some View {
        if fillsWidth {
            grid.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView(.horizontal, showsIndicators: true) {
                grid
            }
        }
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(table.headers.enumerated()), id: \.offset) { col, header in
                    cell(header, column: col, isHeader: true)
                }
            }

            if !table.rows.isEmpty {
                Rectangle()
                    .fill(.line)
                    .frame(height: 1)
                    .gridCellUnsizedAxes(.horizontal)
            }

            ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIndex, row in
                if rowIndex > 0 {
                    Rectangle()
                        .fill(.line.opacity(0.6))
                        .frame(height: 0.75)
                        .gridCellUnsizedAxes(.horizontal)
                }
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { col, value in
                        cell(value, column: col, isHeader: false)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func cell(_ text: String, column: Int, isHeader: Bool) -> some View {
        let alignment = column < table.alignments.count ? table.alignments[column] : .leading
        let isFirst = column == 0
        let isLast = column == table.headers.count - 1
        return Text(MarkdownBlocksView.inline(text, scale: scale))
            .font(.system(size: round((isHeader ? 13.5 : 15) * scale * 2) / 2, weight: isHeader ? .semibold : .regular))
            .foregroundStyle(isHeader ? .sub : .ink)
            .lineSpacing(3)
            .multilineTextAlignment(textAlignment(alignment))
            .frame(maxWidth: fillsWidth ? (isFirst ? .infinity : nil) : 260, alignment: frameAlignment(alignment))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, isFirst ? 0 : 18)
            .padding(.trailing, isLast ? 0 : 14)
            .padding(.vertical, isHeader ? 9 : 11)
            .gridColumnAlignment(horizontalAlignment(alignment))
    }

    private func horizontalAlignment(_ alignment: MarkdownTable.Alignment) -> HorizontalAlignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private func frameAlignment(_ alignment: MarkdownTable.Alignment) -> Alignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private func textAlignment(_ alignment: MarkdownTable.Alignment) -> TextAlignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

private struct CodeBlockView: View {
    let language: String?
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let language, !language.isEmpty {
                    Text(language)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.sub)
                }
                Spacer(minLength: 0)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace))
                        Text(copied ? "已复制" : "复制").contentTransition(.opacity)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(copied ? .ok : .sub)
                    .motion(.swap, value: copied)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制代码")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Rectangle().fill(.line.opacity(0.7)).frame(height: 0.75)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .douFont(14, design: .monospaced)
                    .lineSpacing(4.5)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(.card, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.line.opacity(0.65), lineWidth: 0.75))
    }
}
