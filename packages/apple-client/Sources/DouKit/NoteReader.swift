import SwiftUI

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

    fileprivate func resolve(_ text: String) -> NoteReading {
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

private enum NoteReading {
    case current([String], line: Int?, explanation: String? = nil)
    case cached([String])
    case unavailable(String)

    var line: Int? {
        if case .current(_, let line, _) = self { return line }
        return nil
    }
}

/// The iPhone sheet and Mac inspector load the same current note; each platform draws its own numbered lines.
public struct NoteReader<Row: View>: View {
    private let reference: NoteReference
    private let conversation: Conversation
    private let row: (Int, String, Bool) -> Row
    @State private var reading: NoteReading?
    @State private var movedPath: String?

    public init(_ reference: NoteReference, conversation: Conversation, @ViewBuilder row: @escaping (Int, String, Bool) -> Row) {
        self.reference = reference
        self.conversation = conversation
        self.row = row
    }

    public var body: some View {
        Group {
            switch reading {
            case .current(let lines, let line, let explanation):
                document(lines, line: line, explanation: explanation, cached: !online && reference.quote != nil)
            case .cached(let lines):
                document(lines, line: nil, explanation: nil, cached: true)
            case .unavailable(let reason):
                if let quote = reference.quote {
                    ScrollView { excerpt(quote, reason: reason) }
                } else {
                    ContentUnavailableView("打不开这条笔记", systemImage: "doc.questionmark", description: Text(reason))
                }
            case nil:
                if let quote = reference.quote {
                    ScrollView { excerpt(quote, reason: online ? "正在核对现在的笔记…" : "还没连上 Dou，暂时无法核对现在的笔记。") }
                } else if online {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("还没连上 Dou", systemImage: "wifi.slash", description: Text("连上就会打开。"))
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let movedPath {
                Text(verbatim: (online ? "现在的位置：" : "上次读取的位置：") + movedPath)
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.vertical, 6)
            }
        }
        #if os(iOS)
        .navigationSubtitle(subtitle)
        #endif
        .task(id: online) {
            guard online, let client = conversation.client else {
                if reference.quote != nil, case .current(let lines, _, _) = reading {
                    reading = .cached(lines)
                }
                return
            }
            do {
                let note = try await client.note(reference.path, source: reference.source, quote: reference.quote, line: reference.line)
                try Task.checkCancellation()
                movedPath = note.path == reference.path || note.unavailable != nil ? nil : note.path
                reading = note.unavailable.map(NoteReading.unavailable) ?? reference.resolve(note.text)
            } catch {
                if !Task.isCancelled {
                    movedPath = nil
                    reading = .unavailable(reference.quote == nil ? error.localizedDescription : "暂时打不开这条笔记。")
                }
            }
        }
    }

    private enum Position: Hashable {
        case line(Int), explanation(String)
    }

    private func document(_ lines: [String], line: Int?, explanation: String?, cached: Bool) -> some View {
        let reason = cached ? (online ? "正在核对现在的笔记…" : "还没连上 Dou，暂时无法核对现在的笔记。") : explanation
        let target = reason.map(Position.explanation) ?? line.map(Position.line)
        return ScrollViewReader { scroll in
            ScrollView {
                if let reason, let quote = reference.quote {
                    excerpt(quote, reason: reason).id(Position.explanation(reason))
                    Divider()
                    Text(cached ? "上次读取的笔记" : "现在的笔记").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .top])
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.indices, id: \.self) { index in
                        row(index + 1, lines[index], !cached && line == index + 1)
                            .id(Position.line(index + 1))
                    }
                }
                #if os(macOS)
                .padding(.top, 4).padding(.bottom, 24)
                #else
                .padding(.vertical, 8)
                #endif
                .textSelection(.enabled)
            }
            .onChange(of: target, initial: true) { _, target in
                if let target { scroll.scrollTo(target, anchor: reason == nil ? .center : .top) }
            }
        }
    }

    private var online: Bool { conversation.connection == .online }

    #if os(iOS)
    private var subtitle: String {
        let folder = (reference.path as NSString).deletingLastPathComponent
        let line = reference.quote == nil ? reference.line : (online ? reading?.line : nil)
        return [folder.isEmpty ? nil : folder, line.map { "第 \($0) 行" }].compactMap { $0 }.joined(separator: " · ")
    }
    #endif

    private func excerpt(_ quote: String, reason: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("当时引用的原文").font(.subheadline.weight(.semibold))
            Text(verbatim: quote).font(.body).textSelection(.enabled)
            Text(reason).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
}
