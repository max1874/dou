import Foundation

/// A link into a note. Only citations carry the words identified by the original answer.
public struct NoteReference: Hashable, Sendable {
    public let path: String
    public let line: Int?
    let source: String?
    let quote: String?

    public init(path: String, line: Int? = nil) {
        self.path = path
        self.line = line
        source = nil
        quote = nil
    }

    public init(_ citation: Citation) {
        path = citation.path
        line = citation.line
        source = citation.source
        quote = citation.quote
    }

    func resolve(_ text: String) -> NoteReading {
        var lines = text.components(separatedBy: "\n")
        #if os(macOS)
        if lines.count > 1, lines.last == "" { lines.removeLast() }
        #endif
        guard let quote else { return .current(lines, line: line) }
        var match: Int?
        // Match the raw Markdown, as dou-tool cite does; the old line number cannot disambiguate a later edit.
        for (index, text) in lines.enumerated() where !quote.isEmpty && text.range(of: quote, options: .literal) != nil {
            if match != nil { return .current(lines, line: nil, explanation: "现在的笔记里有多行包含这句话。") }
            match = index + 1
        }
        guard let match else { return .current(lines, line: nil, explanation: "现在的笔记里找不到这句话了。") }
        return .current(lines, line: match)
    }
}

enum NoteReading {
    case current([String], line: Int?, explanation: String? = nil)
    case unavailable(String)

    var line: Int? {
        if case .current(_, let line, _) = self { return line }
        return nil
    }
}

