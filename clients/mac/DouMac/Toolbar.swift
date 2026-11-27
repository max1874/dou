import AppKit
import DouKit
import SwiftUI

/// The window's toolbar: Dou himself at the leading edge, which brings the conversation back, and the two pages as icons at
/// the trailing edge beside the search over everything said. There is one Dou, so there is nothing to switch between.
struct DouToolbar: ToolbarContent {
    @Environment(Model.self) private var model

    var body: some ToolbarContent {
        let conversation = model.conversation
        let jobs = conversation.schedule?.jobs.count ?? 0
        let broken = !(conversation.schedule?.errors.isEmpty ?? true)

        ToolbarItem(placement: .navigation) {
            Button { model.select(.dou) } label: {
                HStack(spacing: 8) {
                    Logo(size: 24, online: conversation.connection == .online)
                    Text("Dou").douFont(14, weight: .semibold)
                }
                .padding(.horizontal, 4)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(connectionHelp)
            .accessibilityLabel(connectionHelp)
        }
        .sharedBackgroundVisibility(.hidden)

        ToolbarSpacer(.flexible)

        ToolbarItemGroup {
            page(.schedule, "定时任务", symbol: broken ? "calendar.badge.exclamationmark" : "calendar",
                 help: jobs > 0 ? "定时任务 · \(jobs) 件" : "定时任务")
            page(.plugins, "插件", symbol: "puzzlepiece.extension", help: "插件")
        }

        ToolbarSpacer(.fixed)

        // SwiftUI's own toolbar search takes all the room left, pushing the pages to the middle; this one keeps its width.
        ToolbarItem {
            SearchField(text: Bindable(model).search, focusRequests: model.findRequests)
                .frame(width: 200)
        }
    }

    /// A page is on while it is shown; turning it off goes back to the conversation.
    private func page(_ section: Section, _ title: String, symbol: String, help: String) -> some View {
        Toggle(isOn: Binding(get: { model.section == section }, set: { model.select($0 ? section : .dou) })) {
            Label(title, systemImage: symbol)
        }
        .help(help)
    }

    /// The system's search field over everything said; each ⌘F puts the cursor in it, and Escape clears it.
    private struct SearchField: NSViewRepresentable {
        @Binding var text: String
        let focusRequests: Int

        func makeNSView(context: Context) -> NSSearchField {
            let field = NSSearchField()
            field.placeholderString = "搜索说过的话"
            field.delegate = context.coordinator
            return field
        }

        func updateNSView(_ field: NSSearchField, context: Context) {
            if field.stringValue != text { field.stringValue = text }
            if context.coordinator.focusRequests != focusRequests {
                context.coordinator.focusRequests = focusRequests
                field.window?.makeFirstResponder(field)
            }
        }

        func makeCoordinator() -> Coordinator { Coordinator(text: $text, focusRequests: focusRequests) }

        final class Coordinator: NSObject, NSSearchFieldDelegate {
            let text: Binding<String>
            var focusRequests: Int

            init(text: Binding<String>, focusRequests: Int) {
                self.text = text
                self.focusRequests = focusRequests
            }

            func controlTextDidChange(_ note: Notification) {
                text.wrappedValue = (note.object as? NSSearchField)?.stringValue ?? ""
            }
        }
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
