import DouKit
import SwiftUI

/// Dou's conversation for the selected thread (main Dou or a Topic), under the title bar and above the composer.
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

    private var topicId: String? { model.activeTopicId }
    private var topic: Topic? { model.activeTopic }

    /// The active thread's items, filtered by the sidebar's search, with this window's local lines placed where they happened.
    private var rows: [Row] {
        let query = model.search.trimmingCharacters(in: .whitespaces)
        let topicLines = model.lines.filter { $0.topic == topicId }
        var lines = query.isEmpty ? topicLines[...] : []
        var rows: [Row] = []
        for item in model.conversation.items where item.topic == topicId && (query.isEmpty || item.contains(query)) {
            while let line = lines.first, line.at < item.at {
                rows.append(.line(line))
                lines.removeFirst()
            }
            rows.append(.item(item))
        }
        return rows + lines.map(Row.line)
    }

    private var subtitle: String {
        let modelLabel = modelName(model.conversation.model)
        if let topic, topic.id == "mail", !model.conversation.mailAccounts.isEmpty {
            return "\(model.conversation.mailAccounts.count) 个邮箱 · \(modelLabel)"
        }
        return modelLabel
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Bar {
                if let topic {
                    TopicBadge(icon: topic.icon, size: 24)
                    Text(topic.name).font(.system(size: 14, weight: .semibold))
                } else {
                    Logo(size: 24)
                    Text("Dou").font(.system(size: 14, weight: .semibold))
                }
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.faint)
                Spacer()
                if let topic {
                    Button { model.inspect(.topic(topic.id)) } label: {
                        Label("频道设置", systemImage: "slider.horizontal.3")
                            .labelStyle(.iconOnly).font(.system(size: 12)).foregroundStyle(.sub)
                    }
                    .buttonStyle(.plain)
                    .help("频道设置")
                }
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
                if rows.isEmpty {
                    if model.conversation.connection == .online {
                        if let topic {
                            ContentUnavailableView(
                                topic.name,
                                systemImage: topic.icon.isEmpty ? "folder" : topic.icon,
                                description: Text(topic.instructions.isEmpty
                                    ? "在这个频道里和 Dou 聊 \(topic.name) 相关的事，记忆与 ~/AI 互通。"
                                    : topic.instructions)
                            )
                        } else {
                            ContentUnavailableView("还没跟 Dou 说过话", systemImage: "bubble.left.and.bubble.right",
                                                   description: Text("在下面问 Dou，或者让它记下点什么。"))
                        }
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
