import SwiftUI

/// Dou's reply as Markdown. `Text` renders only inline Markdown, so the blocks Dou writes (paragraphs, lists, headings,
/// code) are laid out here and each block's inline Markdown is left to `AttributedString`.
struct ReplyText: View {
    let text: String

    private enum Block {
        case paragraph(String), heading(String), item(marker: String, text: String, depth: Int), code(String)
        var isItem: Bool { if case .item = self { true } else { false } }
    }

    private var blocks: [Block] {
        var blocks: [Block] = [], paragraph: [String] = [], code: [String]?
        func close() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))); code = nil } else { close(); code = [] }
            } else if code != nil {
                code?.append(line)
            } else if trimmed.isEmpty {
                close()
            } else if let match = trimmed.wholeMatch(of: /(#{1,6})\s+(.+)/) {
                close()
                blocks.append(.heading(String(match.2)))
            } else if let match = trimmed.wholeMatch(of: /([-*+]|\d+[.)])\s+(.+)/) {
                close()
                let indent = line.prefix { $0 == " " || $0 == "\t" }.count
                let marker = match.1.first?.isNumber == true ? String(match.1) : "•"
                blocks.append(.item(marker: marker, text: String(match.2), depth: indent / 2))
            } else {
                paragraph.append(line)
            }
        }
        if let code { blocks.append(.code(code.joined(separator: "\n"))) }
        close()
        return blocks
    }

    var body: some View {
        let blocks = blocks
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                // List items sit close together; every other block starts a little further down.
                let joined = index == 0 || (block.isItem && blocks[index - 1].isItem)
                view(for: block).padding(.top, joined ? 0 : 6)
            }
        }
        .font(.system(size: 14))
        .lineSpacing(5)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(for block: Block) -> some View {
        switch block {
        case .paragraph(let text):
            Text(Self.inline(text))
        case .heading(let text):
            Text(Self.inline(text)).fontWeight(.semibold)
        case .item(let marker, let text, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker).foregroundStyle(.sub).monospacedDigit()
                Text(Self.inline(text))
            }
            .padding(.leading, CGFloat(depth) * 16)
        case .code(let text):
            Text(text)
                .fontDesign(.monospaced)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.quaternary, in: .rect(cornerRadius: 8))
        }
    }

    private static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
