import SwiftUI

/// A reply's Markdown. `Text` renders only inline Markdown, so blocks (paragraphs, headings, lists, code) are split here
/// and each is drawn with its inline styling.
struct MarkdownText: View {
    private let blocks: [Block]

    init(_ text: String) { blocks = Block.parse(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks.indices, id: \.self) { index in
                switch blocks[index] {
                case .paragraph(let text):
                    Text(inline(text))
                case .heading(let text):
                    Text(inline(text)).font(.headline)
                case .list(let items):
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(items.indices, id: \.self) { index in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(items[index].marker).monospacedDigit()
                                Text(inline(items[index].text))
                            }
                        }
                    }
                case .code(let text):
                    Text(text)
                        .font(.callout.monospaced())
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.fill.quaternary, in: .rect(cornerRadius: 10))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

private enum Block {
    case paragraph(String)
    case heading(String)
    case list([(marker: String, text: String)])
    case code(String)

    static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [Substring] = []
        var code: [Substring]?
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
            } else if code != nil {
                code?.append(line)
            } else if trimmed.isEmpty {
                flush()
            } else if let match = trimmed.wholeMatch(of: /#{1,6}\s+(.+)/) {
                flush()
                blocks.append(.heading(String(match.1)))
            } else if let match = trimmed.wholeMatch(of: /([-*+]|\d+[.)])\s+(.+)/) {
                flush()
                let marker = match.1.first?.isNumber == true ? String(match.1) : "•"
                if case .list(let items) = blocks.last {
                    blocks[blocks.count - 1] = .list(items + [(marker, String(match.2))])
                } else {
                    blocks.append(.list([(marker, String(match.2))]))
                }
            } else {
                paragraph.append(line)
            }
        }
        flush()
        // A fence still open is a reply mid-stream; show what has arrived.
        if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) }
        return blocks
    }
}
