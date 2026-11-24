import DouKit
import SwiftUI

/// `coss.com/ui` styled sidebar: neutral-50 / deep charcoal surface, crisp search field with `⌘K`,
/// calm `Dou` + persistent Topics list, transient active tasks, and pinned bottom utilities
/// (`聊天记录`, `定时任务`, `插件`, connection status).
struct Sidebar: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        let conversation = model.conversation
        let active = conversation.items.filter(\.isActive)
        let historyDays = conversation.historyDays.count
        let jobCount = conversation.schedule?.jobs.count ?? 0
        let pluginCount = conversation.plugins.count
        let scheduleErrors = conversation.schedule?.errors.count ?? 0

        VStack(alignment: .leading, spacing: 2) {
            // Top bar aligned with traffic lights: draggable space + crisp ghost `+` button.
            HStack {
                Color.clear
                    .frame(height: 28)
                    .contentShape(.rect)
                    .gesture(WindowDragGesture())
                Button { model.showingNewTopic = true } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.coss(.ghost, size: .icon))
                .help("新建 Topic")
                .accessibilityLabel("新建 Topic")
            }
            .padding(.top, 12)
            .padding(.bottom, 8)

            CossSearchField(placeholder: "搜索当前或按 ⌘K 查全部", text: $model.search, shortcutHint: "⌘K")
                .padding(.bottom, model.search.isEmpty ? 10 : 6)

            if !model.search.trimmingCharacters(in: .whitespaces).isEmpty {
                Button {
                    let q = model.search.trimmingCharacters(in: .whitespaces)
                    model.search = ""
                    model.openHistory(query: q)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 11))
                        Text("在全部聊天记录中搜索「\(model.search)」").lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.coss(.outline, size: .xs))
                .padding(.bottom, 8)
            }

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

            Rectangle().fill(.sidebarLine).frame(height: 1)
                .padding(.horizontal, 2)
                .padding(.vertical, 6)

            UtilityRow(
                icon: "clock.arrow.circlepath",
                title: "聊天记录",
                trailing: historyDays > 0 ? "\(historyDays) 天" : "",
                isSelected: model.section == .history
            ) {
                model.select(.history)
            }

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
    @State private var hovered = false
    let last: Item?
    let isSelected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button { model.select(.dou) } label: {
            HStack(spacing: 10) {
                Logo(size: 32, online: model.conversation.connection == .online)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dou").font(.system(size: 13, weight: .semibold)).foregroundStyle(.ink)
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
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(isSelected ? .card : (hovered ? .frameBg : .clear), in: shape)
            .overlay {
                if isSelected {
                    shape.strokeBorder(.line, lineWidth: 0.75)
                }
            }
            .shadow(color: isSelected ? .black.opacity(0.04) : .clear, radius: 1.5, y: 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One persistent Topic row (e.g. Mail), mirroring DouRow's proportions.
private struct TopicRow: View {
    @Environment(Model.self) private var model
    @State private var hovered = false
    let topic: Topic
    let last: Item?
    let fallbackSubtitle: String
    let isSelected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button { model.select(.topic(topic.id)) } label: {
            HStack(spacing: 10) {
                TopicBadge(icon: topic.icon, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(topic.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.ink).lineLimit(1)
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
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(isSelected ? .card : (hovered ? .frameBg : .clear), in: shape)
            .overlay {
                if isSelected {
                    shape.strokeBorder(.line, lineWidth: 0.75)
                }
            }
            .shadow(color: isSelected ? .black.opacity(0.04) : .clear, radius: 1.5, y: 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Bottom pinned utility entry (`聊天记录`, `定时任务`, `插件`), styled after `coss.com/ui` sidebar items.
private struct UtilityRow: View {
    @State private var hovered = false
    let icon: String
    let title: String
    let trailing: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? .ink : .sub)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? .ink : .sub)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !trailing.isEmpty {
                    Text(trailing)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.faint)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(isSelected ? .card : (hovered ? .frameBg : .clear), in: shape)
            .overlay {
                if isSelected {
                    shape.strokeBorder(.line, lineWidth: 0.75)
                }
            }
            .shadow(color: isSelected ? .black.opacity(0.04) : .clear, radius: 1, y: 0.5)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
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
                .padding(.horizontal, 9)
                .padding(.vertical, 6.5)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .help(item.background ? "在后台进行" : "Dou 正在做")
        .accessibilityElement(children: .combine)
    }
}

/// Whether the window reaches Dou, and whether Dou's Feishu entrance is on; beside it, the way to pair a phone.
private struct ConnectionLine: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let conversation = model.conversation
        let (color, text): (Color, String) = switch conversation.connection {
        case .connecting: (.warning, "正在连接 Dou…")
        case .online: (.ok, "Dou 在线 · " + (conversation.feishu ? "飞书已开" : "飞书没开"))
        case .offline(let reason): (.danger, "连不上 Dou：\(reason)")
        }
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 6.5, height: 6.5)
            Text(text).lineLimit(1)
            Spacer(minLength: 0)
            Button { openWindow(id: "pair") } label: {
                Image(systemName: "iphone")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.coss(.ghost, size: .icon))
            .help("连接手机…")
            .accessibilityLabel("连接手机")
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.sub)
        .help(text)
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 2)
    }
}
