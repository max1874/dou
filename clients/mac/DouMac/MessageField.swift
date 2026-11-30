import AppKit
import DouKit
import SwiftUI

/// A growing multi-line field: Return sends, Shift-Return starts a new line. An `NSTextView`, because only its
/// `insertNewline` command arrives after the input method has committed, so Return that confirms pinyin never sends.
/// Files and pictures pasted or dropped on it become attachments, not their paths as text.
struct MessageField: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 15.5
    var onSubmit: () -> Void
    var onAttach: ([Attachment]) -> Void = { _ in }

    private static let maxHeight: CGFloat = 168

    private var nsFont: NSFont { NSFont.systemFont(ofSize: fontSize) }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        // What NSTextView.scrollableTextView() sets up, for a subclass it cannot make.
        let textView = AttachingTextView()
        textView.autoresizingMask = .width
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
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
        let textView = scrollView.documentView as! AttachingTextView
        textView.onAttach = onAttach
        if textView.font?.pointSize != fontSize { textView.font = nsFont }
        if textView.string != text { textView.string = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? 400
        return CGSize(width: width, height: min(context.coordinator.height(of: text, font: nsFont, width: width), Self.maxHeight))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MessageField
        // SwiftUI asks for the size close to 200 times per layout; measuring a pasted 800-character message each time froze
        // the window for two seconds (2026-11-24). Each width is measured once per text.
        private var measured: (text: String, font: NSFont, heights: [CGFloat: CGFloat]) = ("", .systemFont(ofSize: 0), [:])

        init(_ parent: MessageField) { self.parent = parent }

        func height(of text: String, font: NSFont, width: CGFloat) -> CGFloat {
            if measured.text != text || measured.font != font { measured = (text, font, [:]) }
            if let height = measured.heights[width] { return height }
            let bounds = NSAttributedString(string: text.isEmpty ? " " : text + (text.hasSuffix("\n") ? " " : ""), attributes: [.font: font])
                .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin)
            measured.heights[width] = ceil(bounds.height)
            return ceil(bounds.height)
        }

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

/// Reads files and pictures off a paste or a drop. A file URL wins (CleanShot and Finder put one beside the picture, and a
/// plain text view would insert its path); words win over a picture (Word and Pages put a rendering beside their text).
final class AttachingTextView: NSTextView {
    var onAttach: ([Attachment]) -> Void = { _ in }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .png, .tiff] + super.readablePasteboardTypes
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let files = urls.compactMap { url in (try? Data(contentsOf: url)).map { Attachment(name: url.lastPathComponent, data: $0) } }
        if !files.isEmpty {
            onAttach(files)
            return true
        }
        if pboard.string(forType: .string) == nil, let picture = pboard.data(forType: .png) ?? pboard.data(forType: .tiff) {
            onAttach([Attachment(name: "图片", data: picture)])
            return true
        }
        return super.readSelection(from: pboard, type: type)
    }
}
