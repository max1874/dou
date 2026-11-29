import AppKit
import DouKit
import SwiftUI

/// The window's toolbar: the two pages as icons at the trailing edge beside the search over everything said. Dou himself is
/// in his column below it; there is one Dou, so there is nothing to switch between.
struct DouToolbar: ToolbarContent {
    @Environment(Model.self) private var model

    var body: some ToolbarContent {
        let conversation = model.conversation
        let jobs = conversation.schedule?.jobs.count ?? 0
        let broken = !(conversation.schedule?.errors.isEmpty ?? true)

        // Dou's column says whether he can be reached; while a note or job has taken it, a trouble says so here instead.
        if model.showsInspector, conversation.connection != .online {
            ToolbarItem(placement: .navigation) {
                Button {
                    if conversation.connection == .unpaired { model.disconnectRemote() } else { model.showsInspector = false }
                } label: {
                    Label(trouble, systemImage: "exclamationmark.circle").labelStyle(.titleAndIcon)
                }
                .foregroundStyle(.dangerFg)
            }
        }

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

    private var trouble: String {
        switch model.conversation.connection {
        case .connecting, .online: "正在连接 Dou…"
        case .offline: "连不上 Dou"
        case .unpaired: "配对失效了，重新配对"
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
}
