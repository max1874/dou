import DouKit
import SwiftUI

/// Grok Bot's sidebar, measured (`DESIGN.md`, 2026-11-30): the traffic lights and the button that hides it, search, the roster, and at the foot 插件 and
/// whose Dou this is. Grok Bot lists several Bots there; there is one Dou, so the roster is his one row.
struct Sidebar: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Where Grok Bot has its +: the button that puts the sidebar away, beside the traffic lights.
            HStack {
                Spacer()
                SidebarButton().padding(.trailing, -6)
            }
            .frame(height: 44)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
            .padding(.bottom, 4)
            SearchBox()
            DouRow().padding(.top, 8)
            Spacer(minLength: 0)
            Button { model.select(.plugins) } label: {
                FootRow(title: "插件", selected: model.section == .plugins && model.search.isEmpty) {
                    Image(systemName: "powerplug").douFont(12)
                }
            }
            .buttonStyle(.plain)
            Menu {
                Button("连接其他设备…") { openWindow(id: "pair") }
            } label: {
                FootRow(title: NSFullUserName()) {
                    Image(systemName: "person.fill").douFont(12).foregroundStyle(.sub)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .padding(.top, 2)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }
}

/// 32 high, a 9 per cent grey with a hairline; each ⌘F puts the cursor in it, and its text searches everything said.
private struct SearchBox: View {
    @Environment(Model.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").douFont(12).foregroundStyle(.ink)
            TextField("", text: $model.search, prompt: Text("搜索").foregroundStyle(.faint))
                .textFieldStyle(.plain)
                .douFont(14)
                .focused($focused)
                .onExitCommand { model.search = "" }
            if !model.search.isEmpty {
                Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.faint) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除")
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .frame(height: 32)
        .background(.frameBg, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.line, lineWidth: 0.5))
        .onChange(of: model.findRequests) { focused = true }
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
            .background(model.section == .dou && model.search.isEmpty ? .selected : .clear, in: .rect(cornerRadius: 10))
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

/// A row at the sidebar's foot: a 28-point round face with a hairline, and its name.
private struct FootRow<Icon: View>: View {
    let title: String
    var selected = false
    @ViewBuilder var icon: Icon

    var body: some View {
        HStack(spacing: 8) {
            icon
                .frame(width: 28, height: 28)
                .background(.surface, in: .circle)
                .overlay(Circle().strokeBorder(.line, lineWidth: 0.5))
            Text(title).douFont(13, weight: .medium).foregroundStyle(.ink).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(6)
        .background(selected ? .selected : .clear, in: .rect(cornerRadius: 10))
        .contentShape(.rect)
    }
}
