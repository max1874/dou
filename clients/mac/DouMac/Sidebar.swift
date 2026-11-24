import DouKit
import SwiftUI

/// Calm Grok-Bot-style sidebar: top-right `+` to add a Topic, search, `Dou` + persistent Topics, transient active tasks,
/// and bottom pinned utilities for scheduled jobs, plugins, and connection status.
struct Sidebar: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        let conversation = model.conversation
        let active = conversation.items.filter(\.isActive)
        let jobCount = conversation.schedule?.jobs.count ?? 0
        let pluginCount = conversation.plugins.count
        let scheduleErrors = conversation.schedule?.errors.count ?? 0

        VStack(alignment: .leading, spacing: 2) {
            // Top bar aligned with traffic lights: draggable left space + `+` button on the right to create a Topic.
            HStack {
                Color.clear
                    .frame(height: 28)
                    .contentShape(.rect)
                    .gesture(WindowDragGesture())
                Button { model.showingNewTopic = true } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.sub)
                        .frame(width: 26, height: 26)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("新建 Topic")
                .accessibilityLabel("新建 Topic")
            }
            .padding(.top, 14)
            .padding(.bottom, 10)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.faint)
                TextField("搜索", text: $model.search, prompt: Text("搜索").foregroundStyle(.faint))
                    .textFieldStyle(.plain)
            }
            .font(.system(size: 13.5))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.selected, in: .rect(cornerRadius: 10))
            .padding([.horizontal, .bottom], 2)
            .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    DouRow(
                        last: conversation.items.last { $0.topic == nil && ($0.kind == .task || $0.entrance == .schedule) && !$0.text.isEmpty },
                        isSelected: model.section == .dou
                    )
                    ForEach(conversation.topics) { topic in
                        TopicRow(
                            topic: topic,
                            last: conversation.items.last { $0.topic == topic.id && $0.kind == .task && !$0.text.isEmpty },
                            fallbackSubtitle: topic.id == "mail" && !conversation.mailAccounts.isEmpty
                                ? "\(conversation.mailAccounts.count) 个邮箱已连接"
                                : (topic.instructions.isEmpty ? "固定话题频道" : topic.instructions),
                            isSelected: model.section == .topic(topic.id)
                        )
                    }
                    if !active.isEmpty {
                        GroupTitle("正在跑")
                        ForEach(active) { TaskRow(item: $0) }
                    }
                }
            }
            .scrollIndicators(.hidden)

            Rectangle().fill(.line.opacity(0.75)).frame(height: 1)
                .padding(.horizontal, 4)
                .padding(.vertical, 6)

            UtilityRow(
                icon: scheduleErrors > 0 ? "exclamationmark.triangle" : "clock",
                title: "定时任务",
                trailing: jobCount > 0 ? "\(jobCount)" : "",
                isSelected: model.section == .schedule
            ) {
                model.select(.schedule)
            }

            UtilityRow(
                icon: "powerplug",
                title: "插件",
                trailing: pluginCount > 0 ? "\(pluginCount)" : "",
                isSelected: model.section == .plugins
            ) {
                model.select(.plugins)
            }

            ConnectionLine()
        }
        .padding([.horizontal, .bottom], 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.sidePanel)
    }
}

private struct GroupTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.faint)
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 4)
    }
}

/// Dou itself: the logo with its online dot, and the last thing it said in the main thread.
private struct DouRow: View {
    @Environment(Model.self) private var model
    let last: Item?
    let isSelected: Bool

    var body: some View {
        Button { model.select(.dou) } label: {
            HStack(spacing: 10) {
                Logo(size: 34, online: model.conversation.connection == .online)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dou").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.ink)
                    if let last {
                        Text(last.summary).font(.system(size: 12)).foregroundStyle(.sub).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let last {
                    Text(last.at.clock)
                        .font(.system(size: 11))
                        .foregroundStyle(.faint)
                        .monospacedDigit()
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(isSelected ? .selected : .clear, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One persistent Topic row (e.g. Mail), mirroring DouRow's proportions.
private struct TopicRow: View {
    @Environment(Model.self) private var model
    let topic: Topic
    let last: Item?
    let fallbackSubtitle: String
    let isSelected: Bool

    var body: some View {
        Button { model.select(.topic(topic.id)) } label: {
            HStack(spacing: 10) {
                TopicBadge(icon: topic.icon, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(topic.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.ink).lineLimit(1)
                    Text(last?.summary ?? fallbackSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.sub)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let last {
                    Text(last.at.clock)
                        .font(.system(size: 11))
                        .foregroundStyle(.faint)
                        .monospacedDigit()
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(isSelected ? .selected : .clear, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Bottom pinned utility entry (`定时任务`, `插件`), matching Grok Bot's quiet footer.
private struct UtilityRow: View {
    let icon: String
    let title: String
    let trailing: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(.sub)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !trailing.isEmpty {
                    Text(trailing)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.faint)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isSelected ? .selected : .clear, in: .rect(cornerRadius: 9))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A task Dou is working on or has queued, with how long ago it was asked.
private struct TaskRow: View {
    @Environment(Model.self) private var model
    let item: Item

    var body: some View {
        Button {
            if let topic = item.topic { model.select(.topic(topic)) } else { model.select(.dou) }
        } label: {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 9) {
                    Group {
                        if item.status == .queued {
                            Image(systemName: "clock").font(.system(size: 10)).foregroundStyle(.sub)
                        } else {
                            ProgressView().controlSize(.mini)
                        }
                    }
                    .frame(width: 16)
                    Text("#\(item.task ?? 0) \(item.prompt)")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(item.status == .queued ? "排队中" : "\(max(0, Int(context.date.timeIntervalSince(item.at)))) s")
                        .font(.system(size: 11))
                        .foregroundStyle(.faint)
                        .monospacedDigit()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .help(item.background ? "在后台进行" : "Dou 正在做")
        .accessibilityElement(children: .combine)
    }
}

/// Whether the window reaches Dou, and whether Dou's Feishu entrance is on; beside it, the way to pair a phone, which the
/// app menu alone hid (Max, 2026-11-20: "哪里有连接到手机").
private struct ConnectionLine: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let conversation = model.conversation
        let (color, text): (Color, String) = switch conversation.connection {
        case .connecting: (.orange, "正在连接 Dou…")
        case .online: (.ok, "Dou 在线 · " + (conversation.feishu ? "飞书已开" : "飞书没开"))
        case .offline(let reason): (.red, "连不上 Dou：\(reason)")
        }
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).lineLimit(1)
            Spacer(minLength: 0)
            Button { openWindow(id: "pair") } label: { Image(systemName: "iphone") }
                .buttonStyle(.borderless)
                .help("连接手机…")
                .accessibilityLabel("连接手机")
        }
        .font(.system(size: 12))
        .foregroundStyle(.sub)
        .help(text)
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }
}
