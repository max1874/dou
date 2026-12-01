import Testing
@testable import DouKit

struct NoteReferenceTests {
    @Test func aSavedQuoteHighlightsOnlyItsUniqueCurrentLine() {
        // Insert, move, repeat or remove the original words independently of the saved line number.
        for oldLine in [1, 3, 9] {
            for mask in 0..<16 {
                let quote = "截图统一用 CleanShot X"
                let note = (0..<4).map { index in
                    mask & (1 << index) == 0 ? "- 别的决定" : "- \(quote)，\(quote)"
                }
                let reference = NoteReference(Citation(path: "Decisions.md", line: oldLine, quote: quote))
                let reading = reference.resolve(note.joined(separator: "\n"))
                let matching = note.indices.filter { mask & (1 << $0) != 0 }
                #expect(reading.line == (matching.count == 1 ? matching[0] + 1 : nil))
                guard case let .current(lines, _, explanation) = reading else {
                    Issue.record("A resolved note must keep its current lines")
                    continue
                }
                #expect(lines == note)
                #expect((explanation == nil) == (matching.count == 1))
            }
        }
    }

    @Test func aSavedQuoteUsesLiteralMarkdownButAPlainLinkCanUseItsLine() {
        let note = "changed\n- **café**"
        let path = "Decisions.md"
        for quote in ["", "cafe\u{301}", "old decision"] {
            #expect(NoteReference(Citation(path: path, line: 2, quote: quote)).resolve(note).line == nil)
        }
        #expect(NoteReference(Citation(path: path, line: 1, quote: "**café**")).resolve(note).line == 2)
        #expect(NoteReference(path: path, line: 1).resolve(note).line == 1)
    }
}
