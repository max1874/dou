import DouKit
import SwiftUI

/// A narrow rail of faces (direction C, `DESIGN.md`): Dou, then each Topic, then + for a new one;
/// history, schedule and plugins sit at the bottom. Names live in tooltips; the conversation is the page.
struct Sidebar: View {
    @Environment(Model.self) private var model

    var body: some View {
        let conversation = model.conversation
        let jobCount = conversation.schedule?.jobs.count ?? 0
        let scheduleErrors = conversation.schedule?.errors.count ?? 0

        VStack(spacing: 6) {
            // Room for the window's traffic lights, and something to drag the window by.
            Color.clear
                .frame(height: 38)
                .contentShape(.rect)
                .gesture(WindowDragGesture())

            Face(isSelected: model.section == .dou, help: connectionHelp) {
                model.select(.dou)
            } label: {
                Logo(size: 40, online: conversation.connection == .online)
            }

            ForEach(conversation.topics) { topic in
                Face(isSelected: model.section == .topic(topic.id), help: topic.name) {
                    model.select(.topic(topic.id))
                } label: {
                    TopicBadge(icon: topic.icon, size: 40)
                }
                .contextMenu {
                    Button("频道设置…") {
                        model.select(.topic(topic.id))
                        model.inspect(.topic(topic.id))
                    }
                }
            }

            Button { model.showingNewTopic = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.faint)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().strokeBorder(.inputLine, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    .frame(width: 54, height: 54)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("新建 Topic")
            .accessibilityLabel("新建 Topic")

            Spacer(minLength: 0)

            RailButton(icon: "clock.arrow.circlepath", help: "聊天记录（⌘K）", isSelected: model.section == .history) {
                model.select(.history)
            }
            RailButton(
                icon: scheduleErrors > 0 ? "exclamationmark.triangle" : "clock",
                help: jobCount > 0 ? "定时任务 · \(jobCount) 个" : "定时任务",
                isSelected: model.section == .schedule
            ) {
                model.select(.schedule)
            }
            RailButton(icon: "powerplug", help: "插件", isSelected: model.section == .plugins) {
                model.select(.plugins)
            }
        }
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.sidePanel)
    }

    private var connectionHelp: String {
        let conversation = model.conversation
        return switch conversation.connection {
        case .connecting: "Dou · 正在连接…"
        case .online: "Dou · 在线 · " + (conversation.feishu ? "飞书已开" : "飞书没开") + " · " + modelName(conversation.model)
        case .offline(let reason): "Dou · 连不上：\(reason)"
        }
    }
}

/// A face in the rail. Every face is the same size; the selected one sits on a soft rounded tile, like a sidebar row.
private struct Face<Label: View>: View {
    @State private var hovered = false
    let isSelected: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label
                .frame(width: 54, height: 54)
                .background(isSelected ? .selected : (hovered ? .frameBg : .clear), in: .rect(cornerRadius: 14, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct RailButton: View {
    @State private var hovered = false
    let icon: String
    let help: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(isSelected ? .ink : .sub)
                .frame(width: 36, height: 36)
                .background(isSelected ? .selected : (hovered ? .frameBg : .clear), in: .rect(cornerRadius: 9, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
