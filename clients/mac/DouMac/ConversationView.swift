import DouKit
import SwiftUI

/// Dou's one conversation, whichever entrance each message came from, under the title bar and above the composer.
struct ConversationView: View {
    @Environment(Model.self) private var model
    @State private var position = ScrollPosition(edge: .bottom)
    /// The scroll view's height, so a short conversation sits at the bottom, above the composer.
    @State private var height: CGFloat = 0

    private enum Row: Identifiable {
        case item(Item), line(LocalLine)
        var id: String {
            switch self {
            case .item(let item): item.id
            case .line(let line): line.id.uuidString
            }
        }
    }

    /// The conversation, filtered by the sidebar's search, with this window's local lines placed where they happened.
    private var rows: [Row] {
        let query = model.search.trimmingCharacters(in: .whitespaces)
        var lines = query.isEmpty ? model.lines[...] : []
        var rows: [Row] = []
        for item in model.conversation.items where query.isEmpty || item.contains(query) {
            while let line = lines.first, line.at < item.at {
                rows.append(.line(line))
                lines.removeFirst()
            }
            rows.append(.item(item))
        }
        return rows + lines.map(Row.line)
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Bar {
                Logo(size: 24)
                Text("Dou").font(.system(size: 14, weight: .semibold))
                Text(modelName(model.conversation.model)).font(.system(size: 12)).foregroundStyle(.faint)
                Spacer()
                Button { model.showsInspector.toggle() } label: {
                    Label(model.showsInspector ? "隐藏检查器" : "显示检查器", systemImage: "sidebar.trailing")
                        .labelStyle(.iconOnly).font(.system(size: 11)).foregroundStyle(.sub)
                }
                .buttonStyle(.plain)
            }
            Rectangle().fill(.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    ForEach(rows) { row in
                        switch row {
                        case .item(let item): ItemView(item: item)
                        case .line(let line): LocalLineView(line: line)
                        }
                    }
                }
                .frame(maxWidth: 680)
                .padding(.horizontal, 28)
                .padding(.top, 18)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
                .frame(minHeight: height, alignment: .bottom)
            }
            // Opens at the newest content, and while the end is in view, stays with it as messages arrive and replies stream in.
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { height = $1 }
            .onScrollGeometryChange(for: Extent.self) { Extent(content: $0.contentSize.height, visibleEnd: $0.visibleRect.maxY) } action: { old, new in
                if new.content != old.content, old.visibleEnd >= old.content - 24 { position.scrollTo(edge: .bottom) }
            }
            .overlay {
                if model.conversation.items.isEmpty && model.lines.isEmpty {
                    if model.conversation.connection == .online {
                        ContentUnavailableView("还没跟 Dou 说过话", systemImage: "bubble.left.and.bubble.right",
                                               description: Text("在下面问 Dou，或者让它记下点什么。"))
                    } else {
                        ProgressView("正在连接 Dou…")
                    }
                }
            }
            Composer()
        }
    }
}

private struct Extent: Equatable {
    var content: CGFloat
    var visibleEnd: CGFloat
}

private extension Item {
    func contains(_ query: String) -> Bool {
        ([prompt, text] + events).contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// A `/command`'s reply or an error: this window's own, gone when it closes.
private struct LocalLineView: View {
    let line: LocalLine

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                if let command = line.command { Text(command).fontDesign(.monospaced).foregroundStyle(.sub) }
                Text(line.text).textSelection(.enabled)
            }
        } icon: {
            Image(systemName: line.isError ? "exclamationmark.circle" : "terminal")
                .foregroundStyle(line.isError ? .red : .sub)
        }
        .font(.system(size: 12))
    }
}
