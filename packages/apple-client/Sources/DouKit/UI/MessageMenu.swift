import SwiftUI

struct MenuAction {
    let title: String
    var destructive = false
    var separated = false
    let run: @MainActor () -> Void
}

extension View {
    /// 回复 and 复制 (plus optional turn actions such as 查看改动 / 撤销) on a right-click or a long press anywhere on a message.
    func messageMenu(_ replying: Replying, extra: [MenuAction] = []) -> some View {
        modifier(MessageMenu(replying: replying, extra: extra))
    }
}

private struct MessageMenu: ViewModifier {
    @Environment(Conversation.self) private var conversation
    let replying: Replying
    let extra: [MenuAction]

    private var actions: [MenuAction] {
        var list: [MenuAction] = []
        if !replying.text.isEmpty || !replying.images.isEmpty {
            list.append(MenuAction(title: "回复") { [conversation, replying] in conversation.replying = replying })
            if !replying.text.isEmpty {
                list.append(MenuAction(title: "复制") { [text = replying.text] in Pasteboard.copy(text) })
            }
        }
        list.append(contentsOf: extra)
        return list
    }

    func body(content: Content) -> some View {
        #if os(macOS)
        // A right-click on selectable text opens the text's own menu (剪切, 字体, 拼写…), never `contextMenu`, which put 回复
        // out of reach on everything Dou said (2026-12-12 Max: "我不应该回复 agent 的消息吗"). A view over the message takes
        // the right-click alone: a drag still selects, ⌘C copies the selection, a link still opens.
        content.overlay { SecondaryClick(actions: actions) }
        #else
        content.contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: BubbleSize.radius, style: .continuous)).contextMenu {
            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                if action.separated && index > 0 { Divider() }
                Button(action.title, role: action.destructive ? .destructive : nil, action: action.run)
            }
        }
        #endif
    }
}

#if os(macOS)
private struct SecondaryClick: NSViewRepresentable {
    let actions: [MenuAction]

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.actions = actions }

    final class Catcher: NSView {
        var actions: [MenuAction] = []

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !actions.isEmpty, let event = NSApp.currentEvent else { return nil }
            let secondary = event.type == .rightMouseDown || event.type == .leftMouseDown && event.modifierFlags.contains(.control)
            return secondary ? super.hitTest(point) : nil
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = NSMenu()
            for (index, action) in actions.enumerated() {
                if action.separated && index > 0 { menu.addItem(.separator()) }
                menu.addItem(ActionItem(action))
            }
            return menu
        }

        /// Control-click, which reaches a view as a left click.
        override func mouseDown(with event: NSEvent) {
            if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
        }
    }

    @MainActor final class ActionItem: NSMenuItem {
        private let run: @MainActor () -> Void

        init(_ action: MenuAction) {
            run = action.run
            super.init(title: action.title, action: #selector(fire), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError("not from a nib") }

        @objc private func fire() { run() }
    }
}
#endif
