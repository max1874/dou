import DouKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The composer's growing field. A `UITextView`, because a SwiftUI `TextField` takes only words from the pasteboard: here a
/// pasted picture or file becomes an attachment, sent as its bytes, never as a path (`DESIGN.md`, 2026-11-30).
struct MessageField: UIViewRepresentable {
    @Binding var text: String
    let attach: ([Attachment]) -> Void

    private static let font = UIFont.systemFont(ofSize: 16)
    private static let maxHeight = ceil(font.lineHeight * 6)

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> PastingTextView {
        let view = PastingTextView()
        view.delegate = context.coordinator
        view.font = Self.font
        view.textColor = UIColor(Color.ink)
        view.tintColor = UIColor(Color.ink)
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.accessibilityLabel = "消息"
        // Drops land on the whole composer, which takes pictures and files as well as words.
        view.interactions.filter { $0 is UIDropInteraction }.forEach(view.removeInteraction)
        #if DEBUG
        // `DOU_PASTE=<path>,<path>` pastes those files a moment after launch, from a pasteboard of its own so Max's is untouched.
        if let paths = ProcessInfo.processInfo.environment["DOU_PASTE"], !paths.isEmpty {
            let board = UIPasteboard.withUniqueName()
            board.itemProviders = paths.split(separator: ",").compactMap { NSItemProvider(contentsOf: URL(filePath: String($0))) }
            view.pasteboard = board
            Task {
                try? await Task.sleep(for: .seconds(2))
                view.paste(nil)
            }
        }
        #endif
        return view
    }

    func updateUIView(_ view: PastingTextView, context: Context) {
        context.coordinator.text = $text
        view.attach = attach
        if view.text != text { view.text = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PastingTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        let height = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        view.isScrollEnabled = height > Self.maxHeight
        return CGSize(width: width, height: min(height, Self.maxHeight))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func textViewDidChange(_ view: UITextView) { text.wrappedValue = view.text }
    }
}

final class PastingTextView: UITextView {
    var attach: ([Attachment]) -> Void = { _ in }
    var pasteboard = UIPasteboard.general

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(paste(_:)) ? pasteboard.numberOfItems > 0 : super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        let providers = pasteboard.itemProviders.filter { $0.attachmentType != nil }
        guard !providers.isEmpty else { return super.paste(sender) }
        Task { attach(await Attachment.load(providers)) }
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
    /// The pictures and files among what was pasted or dropped, in order; one that cannot be read is left out.
    static func load(_ providers: [NSItemProvider]) async -> [Attachment] {
        var attachments: [Attachment] = []
        for provider in providers {
            guard let type = provider.attachmentType else { continue }
            let data = await withCheckedContinuation { done in
                _ = provider.loadDataRepresentation(for: type) { data, _ in done.resume(returning: data) }
            }
            guard let data else { continue }
            // A copied file often carries its name only in its URL.
            let url = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                ? await withCheckedContinuation { done in _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) } }
                : nil
            var name = provider.suggestedName ?? url?.lastPathComponent ?? (type.conforms(to: .image) ? "图片" : "文件")
            if (name as NSString).pathExtension.isEmpty, let ext = type.preferredFilenameExtension { name += "." + ext }
            attachments.append(Attachment(name: name, data: data))
        }
        return attachments
    }
}
