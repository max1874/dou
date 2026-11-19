import DouKit
import SwiftUI

/// Dou's one conversation, whichever entrance each message came from, with the composer at the bottom.
struct ConversationView: View {
    @Environment(Model.self) private var model

    private enum Row: Identifiable {
        case item(Item), line(LocalLine)
        var id: String {
            switch self {
            case .item(let item): item.id
            case .line(let line): line.id.uuidString
            }
        }
    }

    /// The conversation with this window's local lines placed where they happened.
    private var rows: [Row] {
        var lines = model.lines[...]
        var rows: [Row] = []
        for item in model.conversation.items {
            while let line = lines.first, line.at < item.at {
                rows.append(.line(line))
                lines.removeFirst()
            }
            rows.append(.item(item))
        }
        return rows + lines.map(Row.line)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                ForEach(rows) { row in
                    switch row {
                    case .item(let item): ItemView(item: item)
                    case .line(let line): LocalLineView(line: line)
                    }
                }
            }
            .frame(maxWidth: 760)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        // Opens at the newest content and stays with it as replies stream in.
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .overlay {
            if model.conversation.items.isEmpty && model.lines.isEmpty {
                if model.conversation.connection == .online {
                    ContentUnavailableView("还没有对话", systemImage: "bubble.left.and.bubble.right",
                                           description: Text("在下面问 Dou，或者让它记下点什么。"))
                } else {
                    ProgressView("正在连接 Dou…")
                }
            }
        }
        .safeAreaInset(edge: .bottom) { Composer() }
    }
}

/// A `/command`'s reply or an error: this window's own, gone when it closes.
private struct LocalLineView: View {
    let line: LocalLine

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                if let command = line.command { Text(command).fontDesign(.monospaced).foregroundStyle(.secondary) }
                Text(line.text).textSelection(.enabled)
            }
        } icon: {
            Image(systemName: line.isError ? "exclamationmark.circle" : "terminal")
                .foregroundStyle(line.isError ? .red : .secondary)
        }
        .font(.callout)
    }
}
