import SwiftUI

/// Where Max talks to Dou: one field floating over the foot of the conversation, growing with what he types, holding what
/// he pasted or dropped above the words. Its button sends; with nothing to send while Dou works on something here, the
/// same button stops that, and with a draft the stop stays beside it, so stopping never costs what is typed.
public struct Composer: View {
    @Environment(Conversation.self) private var conversation
    @Binding var draft: String
    @Binding var attachments: [Attachment]
    /// False when it could not be sent, so the words and attachments come back.
    let send: (String, [Attachment]) async -> Bool
    let stop: (Item) async -> Void
    @State private var stopping = false

    public init(draft: Binding<String>, attachments: Binding<[Attachment]>,
                send: @escaping (String, [Attachment]) async -> Bool, stop: @escaping (Item) async -> Void) {
        _draft = draft
        _attachments = attachments
        self.send = send
        self.stop = stop
    }

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty }

    public var body: some View {
        let current = conversation.current
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                if !attachments.isEmpty { Pending(attachments: $attachments).padding(.top, 6) }
                // No placeholder: an empty field beside Dou needs no words saying what it is for.
                MessageField(text: $draft, onSubmit: submit) { attachments += $0 }
                    .padding(.vertical, 5)
            }
            .frame(minHeight: 30)
            if let current {
                RoundButton(symbol: "stop.fill", label: "停止", prominent: !canSend) {
                    stopping = true
                    Task {
                        await stop(current)
                        stopping = false
                    }
                }
                .disabled(stopping)
                .keyboardShortcut(".", modifiers: .command)
                .help("停止 Dou 正在做的事（⌘.）")
            }
            if current == nil || canSend {
                RoundButton(symbol: "arrow.up", label: "发送", prominent: canSend, action: submit).disabled(!canSend)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(Tokens.field, in: .rect(cornerRadius: Tokens.fieldRadius))
        .overlay(RoundedRectangle(cornerRadius: Tokens.fieldRadius).strokeBorder(.separator, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
        .frame(maxWidth: Tokens.column)
        .padding(.horizontal, 20)
        #if os(macOS)
        .padding(.bottom, 14)
        #else
        .padding(.bottom, 6)
        #endif
        .padding(.top, 6)
        .frame(maxWidth: .infinity)
        .motion(.presence, value: attachments.isEmpty)
        .motion(.press, value: [canSend, current != nil])
    }

    private func submit() {
        guard canSend else { return }
        let (words, attached) = (draft, attachments)
        (draft, attachments) = ("", [])
        Task {
            if !(await send(words, attached)) { (draft, attachments) = (words, attached + attachments) }
        }
    }
}

private struct RoundButton: View {
    let symbol: String
    let label: String
    let prominent: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    #if os(macOS)
    private static let side: CGFloat = 30
    #else
    private static let side: CGFloat = 36
    #endif

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: symbol == "stop.fill" ? 10 : 13, weight: .semibold))
                .foregroundStyle(prominent ? AnyShapeStyle(.background) : AnyShapeStyle(.secondary))
                .frame(width: Self.side, height: Self.side)
                .background(prominent ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary), in: .circle)
                .opacity(enabled || !prominent ? 1 : 0.5)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// What is about to go with the words: pictures as thumbnails, files by name, each with a × to take it out.
private struct Pending: View {
    @Binding var attachments: [Attachment]

    var body: some View {
        Flow(spacing: 8) {
            ForEach(attachments) { attachment in
                Group {
                    if attachment.isImage, let image = PlatformImage(data: attachment.data) {
                        Image(platformImage: image).resizable().scaledToFill().frame(width: 56, height: 56).clipShape(.rect(cornerRadius: 10))
                    } else {
                        FileChip(name: attachment.name, size: attachment.sizeText)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    Button { withMotion(.presence) { attachments.removeAll { $0.id == attachment.id } } } label: {
                        Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.background, .primary)
                    }
                    .buttonStyle(.plain)
                    .offset(x: 5, y: -5)
                    .accessibilityLabel("去掉 \(attachment.name)")
                }
                .transition(.opacity)
            }
        }
    }
}

#if os(macOS)
import AppKit

/// A growing field: Return sends, Shift-Return starts a new line. An `NSTextView`, because only its `insertNewline` arrives
/// after the input method has committed, so the Return that confirms pinyin never sends. Files and pictures pasted or
/// dropped on it become attachments, not their paths as text.
struct MessageField: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void
    var onAttach: ([Attachment]) -> Void
    @Environment(\.textScale) private var scale

    private var font: NSFont { .systemFont(ofSize: (TextRole.body.size * scale * 2).rounded() / 2) }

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
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainerInset = .zero
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.setAccessibilityLabel("消息")
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        let textView = scrollView.documentView as! AttachingTextView
        textView.onAttach = onAttach
        if textView.font != font { textView.font = font }
        if textView.string != text { textView.string = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? 400
        return CGSize(width: width, height: min(context.coordinator.height(of: text, font: font, width: width), 168))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MessageField
        // SwiftUI asks for the size some 200 times per layout; measuring a pasted 800-character message each time froze the
        // window for two seconds. Each width is measured once per text.
        private var measured: (text: String, font: NSFont, heights: [CGFloat: CGFloat]) = ("", .systemFont(ofSize: 0), [:])

        init(_ parent: MessageField) { self.parent = parent }

        func height(of text: String, font: NSFont, width: CGFloat) -> CGFloat {
            if measured.text != text || measured.font != font { measured = (text, font, [:]) }
            if let height = measured.heights[width] { return height }
            let height = ceil(NSAttributedString(string: text.isEmpty ? " " : text + (text.hasSuffix("\n") ? " " : ""), attributes: [.font: font])
                .boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin).height)
            measured.heights[width] = height
            return height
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
public final class AttachingTextView: NSTextView {
    public var onAttach: ([Attachment]) -> Void = { _ in }

    public override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .png, .tiff] + super.readablePasteboardTypes
    }

    public override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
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
#else
import UIKit
import UniformTypeIdentifiers

/// A growing field: Return starts a new line, the button sends. A `UITextView`, because a SwiftUI `TextField` takes only
/// words from the pasteboard: here a pasted picture or file becomes an attachment, sent as its bytes.
struct MessageField: UIViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void
    var onAttach: ([Attachment]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> PastingTextView {
        let view = PastingTextView()
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.accessibilityLabel = "消息"
        return view
    }

    func updateUIView(_ view: PastingTextView, context: Context) {
        context.coordinator.text = $text
        view.onAttach = onAttach
        if view.text != text { view.text = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PastingTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        let limit = ceil((view.font?.lineHeight ?? 20) * 6)
        let height = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        view.isScrollEnabled = height > limit
        return CGSize(width: width, height: min(height, limit))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func textViewDidChange(_ view: UITextView) { text.wrappedValue = view.text }
    }
}

final class PastingTextView: UITextView {
    var onAttach: ([Attachment]) -> Void = { _ in }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(paste(_:)) ? UIPasteboard.general.numberOfItems > 0 : super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        let providers = UIPasteboard.general.itemProviders.filter { $0.attachmentType != nil }
        guard !providers.isEmpty else { return super.paste(sender) }
        Task { onAttach(await Attachment.load(providers)) }
    }
}

extension NSItemProvider {
    /// A picture, or a file that is not words: what the composer takes as an attachment rather than as text. A file comes
    /// with its URL beside its contents; a URL alone is a link, pasted as words.
    var attachmentType: UTType? {
        let types = registeredTypeIdentifiers.compactMap { UTType($0) }
        if let image = types.first(where: { $0.conforms(to: .image) }) { return image }
        if types.contains(where: { $0.conforms(to: .text) }) { return nil }
        return types.first { $0.conforms(to: .data) && !$0.conforms(to: .url) }
    }
}

extension Attachment {
    /// The pictures and files among what was pasted, in order; one that cannot be read is left out.
    @MainActor static func load(_ providers: [NSItemProvider]) async -> [Attachment] {
        var attachments: [Attachment] = []
        for provider in providers {
            guard let type = provider.attachmentType else { continue }
            let data = await withCheckedContinuation { done in
                _ = provider.loadDataRepresentation(for: type) { data, _ in done.resume(returning: data) }
            }
            guard let data else { continue }
            var name = provider.suggestedName ?? (type.conforms(to: .image) ? "图片" : "文件")
            if (name as NSString).pathExtension.isEmpty, let ext = type.preferredFilenameExtension { name += "." + ext }
            attachments.append(Attachment(name: name, data: data))
        }
        return attachments
    }
}
#endif
