import DouKit
import SwiftUI

/// A narrow rail of faces (direction C, `DESIGN.md`): Dou, then each Topic, then + for a new one;
/// history, schedule and plugins sit at the bottom. Names live in tooltips; the conversation is the page.
struct Sidebar: View {
    @Environment(Model.self) private var model
    /// The selected face's tile is one shape that slides to whatever is selected.
    @Namespace private var selection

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

            Face(isSelected: model.section == .dou, help: connectionHelp, selection: selection) {
                model.select(.dou)
            } label: {
                Logo(size: 40, online: conversation.connection == .online)
            }

            ForEach(conversation.topics) { topic in
                Face(isSelected: model.section == .topic(topic.id), help: topic.name, selection: selection) {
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
                .transition(.scale(scale: 0.85).combined(with: .opacity))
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
            .buttonStyle(RailHover(radius: 14))
            .help("新建频道")
            .accessibilityLabel("新建频道")

            Spacer(minLength: 0)

            RailButton(icon: "clock.arrow.circlepath", help: "聊天记录（⌘K）", isSelected: model.section == .history, selection: selection) {
                model.select(.history)
            }
            RailButton(
                icon: scheduleErrors > 0 ? "exclamationmark.triangle" : "clock",
                help: jobCount > 0 ? "定时任务 · \(jobCount) 个" : "定时任务",
                isSelected: model.section == .schedule,
                selection: selection
            ) {
                model.select(.schedule)
            }
            RailButton(icon: "powerplug", help: "插件", isSelected: model.section == .plugins, selection: selection) {
                model.select(.plugins)
            }
        }
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.sidePanel)
        .motion(.slide, value: model.section)
        .motion(.presence, value: conversation.topics.map(\.id))
    }

    private var connectionHelp: String {
        let conversation = model.conversation
        return switch conversation.connection {
        case .connecting: "Dou · 正在连接…"
        case .online: "Dou · 在线 · " + (conversation.feishu ? "飞书已开" : "飞书没开")
        case .offline(let reason): "Dou · 连不上：\(reason)"
        case .unpaired: "Dou · 这台 Mac 的配对失效了"
        }
    }
}

/// A face in the rail. Every face is the same size; the selected one sits on a soft rounded tile, like a sidebar row.
private struct Face<Label: View>: View {
    let isSelected: Bool
    let help: String
    let selection: Namespace.ID
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label
                .frame(width: 54, height: 54)
                .background { SelectionTile(isSelected: isSelected, radius: 14, in: selection) }
                .contentShape(.rect)
        }
        .buttonStyle(RailHover(radius: 14))
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct RailButton: View {
    let icon: String
    let help: String
    let isSelected: Bool
    let selection: Namespace.ID
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(isSelected ? .ink : .sub)
                .frame(width: 36, height: 36)
                .background { SelectionTile(isSelected: isSelected, radius: 9, in: selection) }
                .contentShape(.rect)
        }
        .buttonStyle(RailHover(radius: 9))
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The one tile under whatever is selected in the rail, so a new selection slides it there.
private struct SelectionTile: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    let isSelected: Bool
    let radius: CGFloat
    let namespace: Namespace.ID

    init(isSelected: Bool, radius: CGFloat, in namespace: Namespace.ID) {
        self.isSelected = isSelected
        self.radius = radius
        self.namespace = namespace
    }

    var body: some View {
        if isSelected {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(.selected)
                // With motion reduced the tile does not travel; it fades where it stands.
                .matchedGeometryEffect(id: "selection", in: namespace, properties: reduced ? [] : .frame)
        }
    }
}

/// A rail item's hover: a faint tile that fades in under the pointer.
private struct RailHover: ButtonStyle {
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        Hoverable(configuration: configuration, radius: radius)
    }

    private struct Hoverable: View {
        @State private var hovered = false
        let configuration: Configuration
        let radius: CGFloat

        var body: some View {
            configuration.label
                .background(hovered || configuration.isPressed ? .frameBg : .clear, in: .rect(cornerRadius: radius, style: .continuous))
                .onHover { hovered = $0 }
                .motion(.press, value: hovered)
                .motion(.press, value: configuration.isPressed)
        }
    }
}
