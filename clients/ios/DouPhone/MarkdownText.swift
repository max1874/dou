import DouKit
import SwiftUI
import UIKit

/// A reply's Markdown: paragraphs, headings, GFM tables, nested lists, blockquotes, fenced code and horizontal rules.
struct MarkdownText: View {
    private let blocks: [MarkdownBlock]

    init(_ text: String) { blocks = Markdown.parse(text) }

    var body: some View {
        MarkdownBlocksView(blocks: blocks)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MarkdownBlocksView: View {
    let blocks: [MarkdownBlock]
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                blockView(block)
                    .padding(.top, index == 0 ? 0 : spacing(before: block))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func spacing(before block: MarkdownBlock) -> CGFloat {
        if compact { return 6 }
        switch block {
        case .heading(let level, _): return level <= 2 ? 14 : 10
        case .table, .code: return 10
        case .rule: return 10
        case .blockquote: return 8
        case .paragraph, .list: return 8
        }
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let text):
            Text(Self.inline(text))
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let text):
            Text(Self.inline(text))
                .font(.dou(headingSize(level), .semibold))
                .fixedSize(horizontal: false, vertical: true)
        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let checked = item.checked {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .font(.dou(12))
                                .foregroundStyle(checked ? Color.ink : .sub)
                        } else {
                            Text(item.marker)
                                .foregroundStyle(Color.sub)
                                .monospacedDigit()
                        }
                        Text(Self.inline(item.text))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(item.depth) * 14)
                }
            }
        case .table(let table):
            TableBlockView(table: table)
        case .blockquote(let inner):
            MarkdownBlocksView(blocks: inner, compact: true)
                .foregroundStyle(Color.sub)
                .padding(.leading, 12)
                .padding(.vertical, 2)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.line)
                        .frame(width: 3)
                }
        case .code(let language, let code):
            CodeBlockView(language: language, code: code)
        case .rule:
            Rectangle()
                .fill(Color.line)
                .frame(height: 1)
                .padding(.vertical, 4)
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: 18
        case 2: 16
        case 3: 15
        default: 14
        }
    }

    static func inline(_ text: String) -> AttributedString {
        guard var attributed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return AttributedString(text)
        }
        for run in attributed.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                attributed[run.range].font = .dou(13, monospaced: true)
                attributed[run.range].backgroundColor = Color.line.opacity(0.45)
            }
            if run.link != nil {
                attributed[run.range].underlineStyle = .single
                attributed[run.range].foregroundColor = Color.ink
            }
        }
        return attributed
    }
}

private struct TableBlockView: View {
    let table: MarkdownTable

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(table.headers.enumerated()), id: \.offset) { col, header in
                        cell(header, column: col, isHeader: true)
                    }
                }
                .background(Color.line.opacity(0.35))

                if !table.rows.isEmpty {
                    Rectangle()
                        .fill(Color.line)
                        .frame(height: 1)
                        .gridCellUnsizedAxes(.horizontal)
                }

                ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIndex, row in
                    if rowIndex > 0 {
                        Rectangle()
                            .fill(Color.line.opacity(0.6))
                            .frame(height: 1)
                            .gridCellUnsizedAxes(.horizontal)
                    }
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { col, value in
                            cell(value, column: col, isHeader: false)
                        }
                    }
                }
            }
            .background(Color.canvas)
            .clipShape(.rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.line) }
        }
    }

    private func cell(_ text: String, column: Int, isHeader: Bool) -> some View {
        let alignment = column < table.alignments.count ? table.alignments[column] : .leading
        return Text(MarkdownBlocksView.inline(text))
            .font(.dou(isHeader ? 12.5 : 13, isHeader ? .semibold : .regular))
            .lineSpacing(3)
            .multilineTextAlignment(textAlignment(alignment))
            .frame(maxWidth: 220, alignment: frameAlignment(alignment))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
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
                        .font(.dou(11, .medium, monospaced: true))
                        .foregroundStyle(Color.sub)
                }
                Spacer(minLength: 0)
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        Text(copied ? "已复制" : "复制")
                    }
                    .font(.dou(11))
                    .foregroundStyle(copied ? Color.ok : .sub)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制代码")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.line.opacity(0.35))

            Rectangle().fill(Color.line).frame(height: 1)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.dou(12.5, monospaced: true))
                    .lineSpacing(4)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.card)
        .clipShape(.rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.line) }
    }
}
