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
