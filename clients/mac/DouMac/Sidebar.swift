import DouKit
import SwiftUI

/// The rail down the window's left edge, after Codex's (Max, 2026-11-30): always there under the traffic lights, one icon
/// per place (Dou's conversation, 定时任务, 插件, search) and at the foot Max, which opens 设置.
struct Rail: View {
    @Environment(Model.self) private var model
    /// Wide enough to hold the traffic lights, which sit centred over its icons.
    static let width: CGFloat = 72

    var body: some View {
        VStack(spacing: 8) {
            Color.clear.frame(height: 44).contentShape(.rect).gesture(WindowDragGesture())
            item(.dou, "Dou") {
                Logo(size: 24)
            }
            item(.schedule, "定时任务") { Image(systemName: "clock") }
            item(.plugins, "插件") { Image(systemName: "powerplug.portrait") }
            item(.search, "搜索说过的话（⌘F）") { Image(systemName: "magnifyingglass") }
            Spacer(minLength: 0)
            SettingsLink {
                // Grok's face for a person at the sidebar's foot: 28 points, near white, a hairline.
                Text(NSFullUserName().first.map(String.init) ?? "")
                    .douFont(12, weight: .medium)
                    .foregroundStyle(.ink)
                    .frame(width: 28, height: 28)
                    .background(.surface, in: .circle)
                    .overlay(Circle().strokeBorder(.line, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help("设置（⌘,）")
            .padding(.bottom, 14)
        }
        .frame(width: Self.width)
        .background(.sidebar)
    }

    private func item(_ section: Section, _ title: String, @ViewBuilder icon: () -> some View) -> some View {
        RailButton(title: title, selected: model.section == section, action: { model.select(section) }, icon: icon)
    }
}

/// A rail icon: ink at 60 per cent, and full ink on a grey square while its place is shown.
private struct RailButton<Icon: View>: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var icon: Icon
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            icon
                // One outline weight for every icon; the place shown is full ink on grey, the others ink at 60 per cent.
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(selected ? .ink : .sub)
                .frame(width: 40, height: 40)
                .background(selected || hovered ? .frameBg : .clear, in: .rect(cornerRadius: 10))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Grok Bot's sidebar beside the rail (`DESIGN.md`, 2026-11-30): the roster, which there is one Dou in. It starts put away,
/// and the button by the traffic lights brings it out.
struct Sidebar: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SidebarButton().padding(.leading, 8)
                Spacer()
            }
            .frame(height: 44)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
            .padding(.bottom, 4)
            DouRow()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
    }
}

/// Dou in the roster: his face, his name, when he last spoke and what, or what he is on, or why he cannot be reached.
private struct DouRow: View {
    @Environment(Model.self) private var model

    var body: some View {
        let conversation = model.conversation
        let last = conversation.items.last
        Button { model.select(.dou) } label: {
            HStack(spacing: 8) {
                Logo(size: 36, online: conversation.connection == .online)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Dou").douFont(14, weight: .medium).foregroundStyle(.ink)
                        Spacer(minLength: 8)
                        if let last { Text(when(last.at)).douFont(12).foregroundStyle(.faint).monospacedDigit() }
                    }
                    .frame(height: 20)
                    Text(preview(last))
                        .douFont(13)
                        .foregroundStyle(isTrouble ? .dangerFg : .sub)
                        .lineLimit(1)
                        .frame(height: 18)
                }
            }
            .padding(8)
            .background(model.section == .dou ? .selected : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var isTrouble: Bool {
        switch model.conversation.connection {
        case .offline, .unpaired: true
        default: false
        }
    }

    private func preview(_ last: Item?) -> String {
        switch model.conversation.connection {
        case .connecting: return "正在连接…"
        case .offline(let reason): return "连不上：\(reason)"
        case .unpaired: return "这台 Mac 的配对失效了"
        case .online:
            guard let last else { return "" }
            if last.isActive { return last.status == .queued ? "排着队" : "在做：\(Markdown.plainSummary(last.words))" }
            let said = last.kind == .notice || last.entrance == .schedule ? Scheduled(last, jobs: []).text : last.text
            return Markdown.plainSummary(said).split(separator: "\n").first.map(String.init) ?? ""
        }
    }

    /// As Grok Bot's roster says it: a time today, 昨天, or the day.
    private func when(_ at: Date) -> String {
        if at.beijingDay == Date.now.beijingDay { return at.clock }
        if at.beijingDay == Date.now.addingTimeInterval(-86_400).beijingDay { return "昨天" }
        return at.dayHeading.name
    }
}
