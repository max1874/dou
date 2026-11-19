import AppKit
import SwiftUI

/// A growing multi-line field: Return sends, Shift-Return starts a new line. An `NSTextView`, because only its
/// `insertNewline` command arrives after the input method has committed, so Return that confirms pinyin never sends.
struct MessageField: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void

    private static let font = NSFont.preferredFont(forTextStyle: .body)
    private static let maxHeight: CGFloat = 160

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        let textView = scrollView.documentView as! NSTextView
        textView.delegate = context.coordinator
        textView.font = Self.font
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.setAccessibilityLabel("消息")
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        let textView = scrollView.documentView as! NSTextView
        if textView.string != text { textView.string = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? 400
        let measured = NSAttributedString(string: text.isEmpty ? " " : text + (text.hasSuffix("\n") ? " " : ""), attributes: [.font: Self.font])
            .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin)
        return CGSize(width: width, height: min(ceil(measured.height), Self.maxHeight))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MessageField

        init(_ parent: MessageField) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            parent.text = (notification.object as! NSTextView).string
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                parent.onSubmit()
            }
            return true
        }
    }
}
