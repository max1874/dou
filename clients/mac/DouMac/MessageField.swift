import AppKit
import SwiftUI

/// A growing multi-line field: Return sends, Shift-Return starts a new line. An `NSTextView`, because only its
/// `insertNewline` command arrives after the input method has committed, so Return that confirms pinyin never sends.
struct MessageField: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 15.5
    var onSubmit: () -> Void

    private static let maxHeight: CGFloat = 168

    private var nsFont: NSFont { NSFont.systemFont(ofSize: fontSize) }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        let textView = scrollView.documentView as! NSTextView
        textView.delegate = context.coordinator
        textView.font = nsFont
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
        if textView.font?.pointSize != fontSize { textView.font = nsFont }
        if textView.string != text { textView.string = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? 400
        let measured = NSAttributedString(string: text.isEmpty ? " " : text + (text.hasSuffix("\n") ? " " : ""), attributes: [.font: nsFont])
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
