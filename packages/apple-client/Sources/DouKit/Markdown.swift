import Foundation

/// A block of Markdown in one of Dou's replies, shared by the macOS and iPhone apps so both render the same structure.
public enum MarkdownBlock: Hashable, Sendable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case list([MarkdownListItem])
    case table(MarkdownTable)
    case blockquote([MarkdownBlock])
    case code(language: String?, text: String)
    case rule
}

public struct MarkdownListItem: Hashable, Sendable {
    public var marker: String
    public var text: String
    public var depth: Int
    /// Non-nil for `- [ ]` / `- [x]` task items.
    public var checked: Bool?

    public init(marker: String, text: String, depth: Int = 0, checked: Bool? = nil) {
        self.marker = marker
        self.text = text
        self.depth = depth
        self.checked = checked
    }
}

public struct MarkdownTable: Hashable, Sendable {
    public enum Alignment: Hashable, Sendable { case leading, center, trailing }

    public var headers: [String]
    public var alignments: [Alignment]
    public var rows: [[String]]

    public init(headers: [String], alignments: [Alignment], rows: [[String]]) {
        self.headers = headers
        self.alignments = alignments
        self.rows = rows
    }
}

public enum Markdown {
    /// Parses Markdown into blocks: headings, GFM tables, lists (with nesting and checkboxes), blockquotes, fenced code,
    /// horizontal rules and paragraphs. Open fences still streaming are returned as code blocks with what has arrived.
    public static func parse(_ text: String) -> [MarkdownBlock] {
        parse(text, depth: 0)
    }

    private static func parse(_ text: String, depth: Int) -> [MarkdownBlock] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var listItems: [MarkdownListItem] = []

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(paragraph.joined(separator: "\n")))
            paragraph.removeAll(keepingCapacity: true)
        }
        func flushList() {
            guard !listItems.isEmpty else { return }
            blocks.append(.list(listItems))
            listItems.removeAll(keepingCapacity: true)
        }
        func flushAll() {
            flushParagraph()
            flushList()
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code block (``` or ~~~)
            if let fence = openingFence(trimmed) {
                flushAll()
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if isClosingFence(candidate, char: fence.char, length: fence.length) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                blocks.append(.code(language: fence.language, text: codeLines.joined(separator: "\n")))
                continue
            }

            if trimmed.isEmpty {
                flushAll()
                i += 1
                continue
            }

            // Horizontal rule (checked before list items so `---` / `* * *` are rules)
            if isHorizontalRule(trimmed) {
                flushAll()
                blocks.append(.rule)
                i += 1
                continue
            }

            // ATX Heading
            if let heading = parseHeading(trimmed) {
                flushAll()
                blocks.append(.heading(level: heading.level, text: heading.text))
                i += 1
                continue
            }

            // GFM Table (header row + separator row)
            if i + 1 < lines.count,
               let headers = splitTableCells(line),
               let alignments = parseTableAlignments(lines[i + 1], columnCount: headers.count)
            {
                flushAll()
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowLine = lines[i]
                    let rowTrimmed = rowLine.trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || openingFence(rowTrimmed) != nil || isHorizontalRule(rowTrimmed)
                        || parseHeading(rowTrimmed) != nil || rowTrimmed.hasPrefix(">")
                    {
                        break
                    }
                    guard let cells = splitTableCells(rowLine) else { break }
                    var normalizedRow = Array(cells.prefix(headers.count))
                    if normalizedRow.count < headers.count {
                        normalizedRow.append(contentsOf: repeatElement("", count: headers.count - normalizedRow.count))
                    }
                    rows.append(normalizedRow)
                    i += 1
                }
                blocks.append(.table(MarkdownTable(headers: headers, alignments: alignments, rows: rows)))
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                flushAll()
                var quoted: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var rest = t.dropFirst()
                    if rest.first == " " { rest = rest.dropFirst() }
                    quoted.append(String(rest))
                    i += 1
                }
                let inner = depth < 4 ? parse(quoted.joined(separator: "\n"), depth: depth + 1)
                    : [.paragraph(quoted.joined(separator: "\n"))]
                if !inner.isEmpty { blocks.append(.blockquote(inner)) }
                continue
            }

            // List item (unordered, ordered, or task checkbox)
            if let item = parseListItem(line) {
                flushParagraph()
                listItems.append(item)
                i += 1
                continue
            }

            // Plain paragraph line
            flushList()
            paragraph.append(line)
            i += 1
        }
        flushAll()
        return blocks
    }

    /// One plain-text line summarizing a text (a quoted note line, a job in the timetable), with Markdown syntax stripped.
    public static func plainSummary(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for raw in normalized.components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || openingFence(trimmed) != nil || isHorizontalRule(trimmed) { continue }
            if let cells = splitTableCells(trimmed) {
                if parseTableAlignments(trimmed, columnCount: cells.count) != nil { continue }
                let joined = cells.map(inlinePlain).filter { !$0.isEmpty }.joined(separator: " · ")
                if !joined.isEmpty { return joined }
                continue
            }
            var line = trimmed
            if let heading = parseHeading(line) { line = heading.text }
            while line.hasPrefix(">") {
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            if let item = parseListItem(line) { line = item.text }
            let clean = inlinePlain(line)
            if !clean.isEmpty { return clean }
        }
        return inlinePlain(text)
    }

    /// Strips inline Markdown syntax (`**bold**`, `*italic*`, `` `code` ``, `[text](url)`, `~~del~~`) for single-line previews.
    public static func inlinePlain(_ text: String) -> String {
        let plain = inline(text).map { String($0.characters) } ?? text
        return plain.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Balances unclosed inline Markdown delimiters (`**`, `~~`, `` ` ``) and incomplete trailing links (`[label](url…`)
    /// at the end of a streaming reply so raw syntax markers never flash while words are still arriving.
    public static func closeStreamingInline(_ text: String) -> String {
        var result = text
        // Hide an unclosed trailing link destination (e.g. "[Decisions](Dec") outside code spans until `)` arrives.
        if countOccurrences(of: "`", in: result) % 2 == 0 {
            result = result.replacing(/\[([^\]\n]+)\]\([^)\n]*$/) { $0.output.1 }
        }
        // Drop a bare trailing opener (e.g. "大概亏 **") before any characters arrive inside it.
        if result.hasSuffix("**") && countOccurrences(of: "**", in: result) % 2 == 1 {
            result = String(result.dropLast(2))
        } else if result.hasSuffix("~~") && countOccurrences(of: "~~", in: result) % 2 == 1 {
            result = String(result.dropLast(2))
        } else if result.hasSuffix("`") && !result.hasSuffix("``") && countOccurrences(of: "`", in: result) % 2 == 1 {
            result = String(result.dropLast(1))
        }
        // Close an already-started inline span (e.g. "`Guides/Mac") so it renders styled while streaming.
        if countOccurrences(of: "`", in: result) % 2 == 1 { result.append("`") }
        if countOccurrences(of: "**", in: result) % 2 == 1 { result.append("**") }
        if countOccurrences(of: "~~", in: result) % 2 == 1 { result.append("~~") }
        return result
    }

    private static func countOccurrences(of token: String, in text: String) -> Int {
        guard !token.isEmpty else { return 0 }
        var count = 0
        var start = text.startIndex
        while let range = text.range(of: token, range: start..<text.endIndex) {
            count += 1
            start = range.upperBound
        }
        return count
    }

    /// Inline Markdown as Foundation reads it, except that only `~~` strikes through. Foundation also strikes a pair of single
    /// tildes, so a range written "15~20℃，风 3~4 级" lost the words between them in five weather replies (2026-12-05 to 12-09).
    public static func inline(_ text: String) -> AttributedString? {
        // Outside code spans (the odd pieces between backticks), where a backslash would show.
        let escaped = text.split(separator: "`", omittingEmptySubsequences: false).enumerated()
            .map { piece in
                guard piece.offset.isMultiple(of: 2) else { return String(piece.element) }
                // A tilde the text already escapes (after an odd run of backslashes) stays as it is.
                return String(piece.element.replacing(/(\\*)(~+)/) { run -> Substring in
                    run.output.1.count.isMultiple(of: 2) && run.output.2.count == 1 ? run.output.1 + "\\~" : run.output.0
                })
            }
            .joined(separator: "`")
        return try? AttributedString(markdown: escaped, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
    }

    /// One line of a note as it reads, not as it is typed: Markdown's marks are left out and a table row reads as its cells,
    /// the way the same line is quoted in the conversation. Indentation and list markers stay.
    public static func noteLine(_ text: String) -> (text: String, isHeading: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return (" ", false) }
        if trimmed.hasPrefix("#") { return (plainSummary(trimmed), true) }
        if trimmed.hasPrefix("|") {
            let cells = plainSummary(trimmed)
            // The row of dashes under a table's header says nothing.
            return (cells.hasPrefix("|") ? " " : cells, false)
        }
        return (String(text.prefix { $0 == " " || $0 == "\t" }) + inlinePlain(text), false)
    }

    // MARK: - Block helpers

    private static func openingFence(_ trimmed: String) -> (char: Character, length: Int, language: String?)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let count = trimmed.prefix { $0 == first }.count
        guard count >= 3 else { return nil }
        let rest = trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces)
        // Backtick info strings cannot contain backticks (otherwise it's inline code like ```foo``` on one line).
        if first == "`", rest.contains("`") { return nil }
        let language = rest.split(whereSeparator: \.isWhitespace).first.map(String.init)
        return (first, count, language?.isEmpty == true ? nil : language)
    }

    private static func isClosingFence(_ trimmed: String, char: Character, length: Int) -> Bool {
        trimmed.count >= length && trimmed.allSatisfy { $0 == char }
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        trimmed.wholeMatch(of: /([-*_])(?:[ \t]*\1){2,}/) != nil
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        guard let match = trimmed.wholeMatch(of: /(#{1,6})[ \t]+(.+?)(?:[ \t]+#+)?/) else { return nil }
        return (match.1.count, String(match.2))
    }

    private static func parseListItem(_ line: String) -> MarkdownListItem? {
        guard let match = line.wholeMatch(of: /([ \t]*)([-*+]|\d+[.)])[ \t]+(.+)/) else { return nil }
        let indent = match.1.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
        let depth = min(indent / 2, 4)
        let rawMarker = String(match.2)
        var content = String(match.3)
        var checked: Bool?
        if content.hasPrefix("[ ] ") {
            checked = false
            content = String(content.dropFirst(4))
        } else if content.hasPrefix("[x] ") || content.hasPrefix("[X] ") {
            checked = true
            content = String(content.dropFirst(4))
        }
        let marker = rawMarker.first?.isNumber == true ? rawMarker : (depth == 0 ? "•" : "◦")
        return MarkdownListItem(marker: marker, text: content, depth: depth, checked: checked)
    }

    /// Splits a Markdown table row on unescaped `|`, trimming optional leading and trailing pipes.
    private static func splitTableCells(_ line: String) -> [String]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var cells: [String] = []
        var current = ""
        var escaped = false
        var sawPipe = false
        for ch in trimmed {
            if escaped {
                if ch == "|" {
                    current.append("|")
                } else {
                    current.append("\\")
                    current.append(ch)
                }
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                sawPipe = true
                cells.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current)
        guard sawPipe else { return nil }
        if trimmed.hasPrefix("|") { cells.removeFirst() }
        if trimmed.hasSuffix("|"), !trimmed.hasSuffix("\\|") { cells.removeLast() }
        let cleaned = cells.map { $0.trimmingCharacters(in: .whitespaces) }
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func parseTableAlignments(_ line: String, columnCount: Int) -> [MarkdownTable.Alignment]? {
        guard columnCount > 0, let cells = splitTableCells(line), cells.count == columnCount else { return nil }
        var alignments: [MarkdownTable.Alignment] = []
        alignments.reserveCapacity(columnCount)
        for cell in cells {
            guard cell.wholeMatch(of: /:?-+:?/) != nil else { return nil }
            let left = cell.hasPrefix(":")
            let right = cell.hasSuffix(":")
            if left && right {
                alignments.append(.center)
            } else if right {
                alignments.append(.trailing)
            } else {
                alignments.append(.leading)
            }
        }
        return alignments
    }
}
