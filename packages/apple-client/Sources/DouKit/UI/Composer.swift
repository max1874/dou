import PhotosUI
import SwiftUI

/// Where Max talks to Dou: one field floating over the foot of the conversation, growing with what he types, holding what
/// he pasted, dropped or added with its +. One action slot at the trailing foot: sends when there is a
/// draft (moving any running task to the background), stops when Dou is working and the field is empty, and talks by voice
/// on iPhone when idle.
public struct Composer: View {
    @Environment(Conversation.self) private var conversation
    @Binding var draft: String
    @Binding var attachments: [Attachment]
    /// False where only words are taken (answering a thread's question): no +, and nothing pasted becomes an attachment.
    private let attaches: Bool
    /// False when it could not be sent, so the words and attachments come back.
    let send: (String, [Attachment]) async -> Bool
    let stop: (Item) async -> Void
    @State private var stopping = false
    #if os(iOS)
    @State private var voice = VoiceRecorder()
    /// Where ✕ and ■ sit on screen while recording, so a held finger lifted over one chooses it.
    @State private var targets: [VoiceRecorder.Mode: CGRect] = [:]
    /// The touch on ↑ began while recording hands-free: its lift sends.
    @State private var tapSends = false
    #endif

    public init(draft: Binding<String>, attachments: Binding<[Attachment]>?,
                send: @escaping (String, [Attachment]) async -> Bool, stop: @escaping (Item) async -> Void) {
        _draft = draft
        _attachments = attachments ?? .constant([])
        attaches = attachments != nil
        self.send = send
        self.stop = stop
    }

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty }

    public var body: some View {
        let current = conversation.current
        // What goes with the words spans the field above them; the + stays at the foot beside the words, as the send does.
        // Only the conversation's own field answers a message; a thread's field answers what its task asked.
        let replying = attaches ? conversation.replying : nil
        #if os(iOS)
        let talking = voice.recording || voice.transcribing
        let fieldRadius: CGFloat = 25
        #else
        let talking = false
        let fieldRadius: CGFloat = Tokens.fieldRadius
        #endif
        VStack(alignment: .leading, spacing: 4) {
            if let replying { ReplyingLine(quote: replying.quote) { conversation.replying = nil } }
            #if os(iOS)
            if let error = voice.error {
                HStack(spacing: 6) {
                    Text(error).text(.footnote).foregroundStyle(Tokens.danger)
                    Spacer()
                    Button { voice.error = nil } label: { Icon(.close, size: 11).foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
            }
            #endif
            if !attachments.isEmpty {
                Pending(attachments: $attachments).padding(.top, 4).padding(.horizontal, -8)
            }
            #if os(iOS)
            FieldRow(breaks: draft.contains("\n"), folded: talking, line: MessageField.line) {
                if voice.recording {
                    // As Muse has it: ✕, the clock, the waveform, then ■ to keep the words in the field; the mic has
                    // become ↑ to send them.
                    HStack(spacing: 8) {
                        target(.cancel, icon: .close, label: "取消", tint: Tokens.danger)
                        Text(voice.clockText).text(.footnote).monospacedDigit().foregroundStyle(.secondary)
                        Waveform(levels: voice.levels).foregroundStyle(ButtonTone.quietInk)
                        target(.edit, icon: .stop, label: "停止，文字留在输入框")
                    }
                } else if voice.transcribing {
                    Typing(dot: 4, relativeTo: .callout).padding(.leading, 12).frame(maxWidth: .infinity, alignment: .leading)
                } else if attaches {
                    AttachMenu { attachments += $0 }
                }
                // While Max talks the field folds away, kept only so a hold that began on it outlives the recording it starts.
                MessageField(text: $draft, focus: replying, onSubmit: submit, onHold: { hold($0) }) { attachments += $0 }
                    .padding(.horizontal, 8)
                    .frame(height: talking ? 0 : nil, alignment: .top)
                    .opacity(talking ? 0 : 1)
                    .allowsHitTesting(voice.held || !talking)
                action(current)
            }
            #else
            FieldRow(breaks: draft.contains("\n"), folded: false, line: 30) {
                if attaches { AttachMenu { attachments += $0 } }
                // No placeholder: an empty field beside Dou needs no words saying what it is for.
                MessageField(text: $draft, focus: replying, onSubmit: submit) { attachments += $0 }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                action(current)
            }
            #endif
        }
        #if os(macOS)
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 7)
        #else
        // As Muse and ChatGPT have it: the round buttons stand well inside the bar's rounded ends.
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        #endif
        .glassEffect(.regular, in: .rect(cornerRadius: fieldRadius, style: .continuous))
        #if os(macOS)
        .overlay(
            RoundedRectangle(cornerRadius: fieldRadius, style: .continuous)
                .strokeBorder(.primary.opacity(0.075), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.06), radius: 14, y: 4)
        .frame(maxWidth: 740)
        .padding(.horizontal, 28)
        .padding(.bottom, 14)
        #else
        .frame(maxWidth: Tokens.column)
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
        #endif
        .padding(.top, 6)
        .frame(maxWidth: .infinity)
        .motion(.presence, value: attachments.isEmpty)
        .motion(.presence, value: replying)
        .motion(.press, value: [canSend, current != nil])
    }

    /// The one slot at the trailing foot. The mic keeps its place while it turns into ↑, so a hold on it is never cut off.
    @ViewBuilder private func action(_ current: Item?) -> some View {
        #if os(iOS)
        if voice.recording || (attaches && !canSend && current == nil && !voice.transcribing) {
            voiceButton
        } else {
            sendOrStop(current)
        }
        #else
        sendOrStop(current)
        #endif
    }

    @ViewBuilder private func sendOrStop(_ current: Item?) -> some View {
        if let current, !canSend {
            RoundButton(icon: .stop, label: "停止", prominent: true) {
                stopping = true
                Task {
                    await stop(current)
                    stopping = false
                }
            }
            .disabled(stopping)
            .keyboardShortcut(".", modifiers: .command)
            .help("停止 Dou 正在做的事（⌘.）")
        } else {
            RoundButton(icon: .send, label: "发送", prominent: canSend, action: submit).disabled(!canSend)
        }
    }

    private func submit() {
        guard canSend else { return }
        let (words, attached) = (draft, attachments)
        (draft, attachments) = ("", [])
        Task {
            if !(await send(words, attached)) { (draft, attachments) = (words, attached + attachments) }
        }
    }

    #if os(iOS)
    /// The mic, which becomes ↑ while recording. A tap records hands-free; a hold records until the finger lifts, sending
    /// unless it lifts over ✕ or ■.
    private var voiceButton: some View {
        // The press is held by a shape that stays put while the mic turns into ↑: a gesture whose view is redrawn under the
        // finger is cancelled without ending, and the lift never reaches it.
        Color.clear
            .frame(width: buttonSide, height: buttonSide)
            .overlay {
                Group {
                    if voice.recording {
                        RoundFace(icon: .send, prominent: voice.mode == .send)
                    } else {
                        RoundFace(icon: .mic, prominent: false)
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(.circle)
            .accessibilityLabel(voice.recording ? "发送" : "说话")
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged {
                        if voice.handsFree { tapSends = true } else { hold(.moved($0.location)) }
                    }
                    .onEnded { _ in
                        if tapSends {
                            tapSends = false
                            end(.send)
                        } else {
                            hold(.lifted, locks: true)
                        }
                    }
            )
    }

    private func target(_ mode: VoiceRecorder.Mode, icon: Icon.Kind, label: String, tint: Color? = nil) -> some View {
        RoundButton(icon: icon, label: label, prominent: voice.mode == mode, tint: tint) { end(mode) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { targets[mode] = $0 }
    }

    /// A finger held on the mic, or on the field while it has no keyboard: talking until it lifts.
    private func hold(_ phase: Hold, locks: Bool = false) {
        switch phase {
        case .moved(let point) where voice.recording:
            voice.select(targets.first { $0.value.insetBy(dx: -8, dy: -8).contains(point) }?.key ?? .send)
        case .moved: voice.press()
        case .lifted: if let captured = voice.release(locks: locks) { talked(captured) }
        }
    }

    private func end(_ mode: VoiceRecorder.Mode) {
        if let captured = voice.stop(mode) { talked(captured) }
    }

    private func talked(_ captured: (data: Data, mode: VoiceRecorder.Mode)) {
        Task {
            voice.setTranscribing(true)
            defer { voice.setTranscribing(false) }
            do {
                let text = try await conversation.transcribe(audio: captured.data).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else {
                    voice.error = "没听清刚才说了什么。"
                    return
                }
                if captured.mode == .edit {
                    draft = draft.isEmpty ? text : draft + " " + text
                } else {
                    let attached = attachments
                    attachments = []
                    if !(await send(text, attached)) {
                        draft = text
                        attachments = attached
                    }
                }
            } catch {
                voice.error = error.localizedDescription
            }
        }
    }
    #endif
}

/// The words and the buttons at the foot, as Muse has them: the +, the words, then the action on one line; once the words
/// outgrow that line, or break it themselves, they take the whole width above the buttons. One layout for both keeps the
/// field the same view, so the keyboard, the pinyin being typed and a hold on it all survive the change. The subviews are
/// the leading part (the +, or while Max talks what replaces it), when there is one, then the field, then the action.
private struct FieldRow: Layout {
    /// The words hold a line break.
    var breaks: Bool
    /// The field is folded away while Max talks: the leading part takes the line.
    var folded: Bool
    /// The height of one line of words, which the line keeps while folded so talking does not shrink it.
    var line: CGFloat
    private let spacing: CGFloat = 8
    private let gap: CGFloat = 4

    private struct Frames { var lead: CGRect?, field: CGRect, action: CGRect, height: CGFloat }

    private func frames(_ width: CGFloat, _ subviews: Subviews) -> Frames {
        let lead = subviews.count == 3 ? subviews[0] : nil
        let (field, action) = (subviews[subviews.count - 2], subviews[subviews.count - 1])
        let actionSize = action.sizeThatFits(.unspecified)
        let rest = width - actionSize.width - spacing
        if folded {
            let leadSize = lead?.sizeThatFits(.init(width: rest, height: nil)) ?? .zero
            let height = max(line, leadSize.height, actionSize.height)
            return Frames(lead: lead == nil ? nil : CGRect(x: 0, y: (height - leadSize.height) / 2, width: rest, height: leadSize.height),
                          field: CGRect(x: 0, y: 0, width: rest, height: 0),
                          action: CGRect(x: rest + spacing, y: (height - actionSize.height) / 2, width: actionSize.width, height: actionSize.height),
                          height: height)
        }
        let leadSize = lead?.sizeThatFits(.unspecified) ?? .zero
        let narrow = rest - (lead == nil ? 0 : leadSize.width + spacing)
        if !breaks && field.sizeThatFits(.unspecified).width <= narrow {
            let fieldSize = field.sizeThatFits(.init(width: narrow, height: nil))
            let height = max(line, fieldSize.height, leadSize.height, actionSize.height)
            func centered(_ x: CGFloat, _ size: CGSize) -> CGRect { CGRect(origin: CGPoint(x: x, y: (height - size.height) / 2), size: size) }
            return Frames(lead: lead == nil ? nil : centered(0, leadSize), field: centered(width - actionSize.width - spacing - narrow, CGSize(width: narrow, height: fieldSize.height)),
                          action: centered(rest + spacing, actionSize), height: height)
        }
        let fieldSize = field.sizeThatFits(.init(width: width, height: nil))
        let foot = max(leadSize.height, actionSize.height)
        let top = fieldSize.height + gap
        return Frames(lead: lead == nil ? nil : CGRect(origin: CGPoint(x: 0, y: top + (foot - leadSize.height) / 2), size: leadSize),
                      field: CGRect(x: 0, y: 0, width: width, height: fieldSize.height),
                      action: CGRect(origin: CGPoint(x: rest + spacing, y: top + (foot - actionSize.height) / 2), size: actionSize),
                      height: top + foot)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: frames(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = frames(bounds.width, subviews)
        func put(_ subview: LayoutSubview, _ frame: CGRect) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
        if subviews.count == 3, let lead = frames.lead { put(subviews[0], lead) }
        put(subviews[subviews.count - 2], frames.field)
        put(subviews[subviews.count - 1], frames.action)
    }
}

/// The round buttons' side, the + included, so the field's two ends match.
#if os(macOS)
private let buttonSide: CGFloat = 30
#else
private let buttonSide: CGFloat = 32
#endif

/// Concrete colors for composer buttons: semantic `.primary`/`.background` inside `.glassEffect` get muted by
/// Liquid Glass vibrancy in dark mode, making prominent Send/Stop buttons look disabled.
private enum ButtonTone {
    static let prominentFill = Color(light: 0x111111, dark: 0xFFFFFF)
    static let prominentInk = Color(light: 0xFFFFFF, dark: 0x111111)
    static let quietFill = Color(light: 0x000000, dark: 0xFFFFFF).opacity(0.09)
    static let ink = Color(light: 0x111111, dark: 0xFFFFFF)
    static let quietInk = ink.opacity(0.55)
}

private struct RoundButton: View {
    let icon: Icon.Kind
    let label: String
    let prominent: Bool
    var tint: Color?
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            RoundFace(icon: icon, prominent: prominent, tint: tint)
                .opacity(enabled || !prominent ? 1 : 0.45)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A round button's look: filled when it is what Max is about to do (with `tint` in place of ink, as ✕ has red), quiet
/// otherwise; a quiet button's ink is dimmed only when it cannot be pressed, so ✕ and ■ never look disabled.
private struct RoundFace: View {
    let icon: Icon.Kind
    let prominent: Bool
    var tint: Color?
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Icon(icon, size: icon == .stop ? 20 : 15, filled: true)
            .foregroundStyle(prominent ? (tint == nil ? ButtonTone.prominentInk : .white) : enabled ? ButtonTone.ink : ButtonTone.quietInk)
            .frame(width: buttonSide, height: buttonSide)
            .background(prominent ? tint ?? ButtonTone.prominentFill : ButtonTone.quietFill, in: .circle)
    }
}

/// The + before the words, as ChatGPT's phone app has it: a photo taken now (on the iPhone), pictures from the library, or
/// files. What it brings joins the attachments as a paste would, so it is sent the same way.
private struct AttachMenu: View {
    let attach: ([Attachment]) -> Void
    @State private var opening: Source?
    @State private var photos: [PhotosPickerItem] = []

    private enum Source { case camera, photos, files }

    var body: some View {
        Menu {
            #if os(iOS)
            if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("拍照") { opening = .camera } }
            Button("照片") { opening = .photos }
            Button("文件") { opening = .files }
            #else
            Button("照片…") { opening = .photos }
            Button("文件…") { opening = .files }
            #endif
        } label: {
            Icon(.plus, size: 17)
                .foregroundStyle(ButtonTone.ink)
                .frame(width: buttonSide, height: buttonSide)
                .contentShape(.circle)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("添加照片或文件")
        .photosPicker(isPresented: showing(.photos), selection: $photos, matching: .images)
        .fileImporter(isPresented: showing(.files), allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard let urls = try? result.get() else { return }
            let granted = urls.filter { $0.startAccessingSecurityScopedResource() }
            attach(Attachment.files(at: urls))
            granted.forEach { $0.stopAccessingSecurityScopedResource() }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: showing(.camera)) {
            Camera { attach([Attachment(name: "照片.jpg", data: $0)]) } close: { opening = nil }.ignoresSafeArea()
        }
        #endif
        .onChange(of: photos) {
            guard !photos.isEmpty else { return }
            let picked = photos
            photos = []
            Task {
                var loaded: [Attachment] = []
                for item in picked {
                    if let data = try? await item.loadTransferable(type: Data.self) { loaded.append(Attachment(name: "图片", data: data)) }
                }
                attach(loaded)
            }
        }
    }

    private func showing(_ source: Source) -> Binding<Bool> {
        Binding { opening == source } set: { if !$0, opening == source { opening = nil } }
    }
}

/// The message being answered, in the line the sent reply will carry above it, with a × (or Esc) to answer nothing.
private struct ReplyingLine: View {
    let quote: Quote
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            Capsule().fill(.separator).frame(width: 3, height: 13)
            Text(quote.line).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            // As wide as the send button below it, so the two share a centre.
            Button(action: cancel) { Icon(.close, size: 13).frame(width: buttonSide).contentShape(.rect) }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("不回复这条")
        }
        .text(.footnote)
        .foregroundStyle(.secondary)
        .padding(.top, 4)
        .padding(.leading, 8)
        .transition(.opacity)
    }
}

/// What is about to go with the words: one row of tiles of one height, pictures as squares and files as cards with their
/// name and size, scrolling sideways when they outgrow the field, so many never push the words down.
private struct Pending: View {
    @Binding var attachments: [Attachment]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    PendingTile(attachment: attachment) {
                        withMotion(.presence) { attachments.removeAll { $0.id == attachment.id } }
                    }
                    .transition(.opacity)
                }
            }
        }
        .scrollIndicators(.never)
        // Scrolls to the field's edges, so a tile cut by the row's end is cut where the field ends.
        .contentMargins(.horizontal, 16, for: .scrollContent)
    }
}

private struct PendingTile: View {
    let attachment: Attachment
    let remove: () -> Void
    #if os(macOS)
    @State private var hovered = false
    #else
    private let hovered = true
    #endif

    private static let side: CGFloat = 56

    var body: some View {
        Group {
            if attachment.isImage, let image = PlatformImage(data: attachment.data) {
                Image(platformImage: image).resizable().scaledToFill().frame(width: Self.side, height: Self.side)
            } else {
                HStack(spacing: 8) {
                    Icon(.doc, size: 18).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(attachment.name).text(.footnote, weight: .medium).truncationMode(.middle)
                        Text(attachment.sizeText).text(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                }
                .padding(.leading, 12)
                .padding(.trailing, 28)
                .frame(maxWidth: 220, minHeight: Self.side, maxHeight: Self.side, alignment: .leading)
                // A fill over the field, not the bubble colour, which in dark is the field's own.
                .background(.fill.tertiary)
            }
        }
        .clipShape(.rect(cornerRadius: 12))
        .overlay(alignment: .topTrailing) {
            Button(action: remove) {
                Icon(.close, size: 9).foregroundStyle(.white).frame(width: 18, height: 18).background(.black.opacity(0.6), in: .circle)
            }
            .buttonStyle(.plain)
            .padding(4)
            .opacity(hovered ? 1 : 0)
            .accessibilityLabel("去掉 \(attachment.name)")
        }
        #if os(macOS)
        .onHover { hovered = $0 }
        .motion(.press, value: hovered)
        #endif
    }
}

#if os(macOS)
import AppKit

/// A growing field: Return sends, Shift-Return starts a new line. An `NSTextView`, because only its `insertNewline` arrives
/// after the input method has committed, so the Return that confirms pinyin never sends. Files and pictures pasted or
/// dropped on it become attachments, not their paths as text.
struct MessageField: NSViewRepresentable {
    @Binding var text: String
    /// Takes the keyboard each time this becomes something new: the message chosen to answer.
    var focus: Replying?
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
        if !textView.hasMarkedText(), textView.string != text { textView.string = text }
        if context.coordinator.focused != focus {
            context.coordinator.focused = focus
            if focus != nil { DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) } }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        // Its ideal width is the words on one line, so the row can tell when they outgrow it.
        guard let width = proposal.width else {
            return NSAttributedString(string: text, attributes: [.font: font]).size()
        }
        return CGSize(width: width, height: min(context.coordinator.height(of: text, font: font, width: width), 168))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MessageField
        var focused: Replying?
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
        let files = Attachment.files(at: urls)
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
    /// Takes the keyboard each time this becomes something new: the message chosen to answer.
    var focus: Replying?
    var onSubmit: () -> Void
    var onHold: (Hold) -> Void
    var onAttach: ([Attachment]) -> Void

    private static let inset: CGFloat = 6
    /// One line of words, with the inset above and below that widens where a tap or a hold lands.
    static var line: CGFloat { ceil(UIFont.preferredFont(forTextStyle: .body).lineHeight + 2 * inset) }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, onHold: onHold) }

    func makeUIView(context: Context) -> PastingTextView {
        let view = PastingTextView()
        view.delegate = context.coordinator
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.3
        hold.delegate = context.coordinator
        view.addGestureRecognizer(hold)
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        // Built-in vertical inset widens the UITextView hit area cleanly for both tap-to-focus and hold-to-talk,
        // and keeps bottom-line descenders clear when scrolled to the end.
        view.textContainerInset = UIEdgeInsets(top: Self.inset, left: 0, bottom: Self.inset, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = true
        view.alwaysBounceVertical = false
        view.showsVerticalScrollIndicator = false
        view.accessibilityLabel = "消息"
        return view
    }

    func updateUIView(_ view: PastingTextView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onHold = onHold
        view.onAttach = onAttach
        if text.isEmpty, !view.text.isEmpty {
            // Submitting while a word is still marked (e.g. Pinyin or English predictive underline) must still clear the field
            // without letting `unmarkText()`'s synchronous `textViewDidChange` bounce the old text back into `draft`.
            context.coordinator.syncing = true
            view.unmarkText()
            view.text = ""
            context.coordinator.syncing = false
            view.invalidateIntrinsicContentSize()
            view.setContentOffset(.zero, animated: false)
        } else if view.markedTextRange == nil, view.text != text {
            // Never overwrite text while an IME (e.g. Chinese Pinyin) is composing marked text.
            context.coordinator.syncing = true
            view.text = text
            context.coordinator.syncing = false
            view.invalidateIntrinsicContentSize()
            view.scheduleCaretScroll()
        }
        if context.coordinator.focused != focus {
            context.coordinator.focused = focus
            if focus != nil { DispatchQueue.main.async { view.becomeFirstResponder() } }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PastingTextView, context: Context) -> CGSize? {
        // Its ideal width is the words on one line, so the row can tell when they outgrow it.
        guard let width = proposal.width else {
            return CGSize(width: ceil((view.text as NSString).size(withAttributes: [.font: view.font as Any]).width), height: Self.line)
        }
        let lineHeight = view.font?.lineHeight ?? 20
        let insetV = view.textContainerInset.top + view.textContainerInset.bottom
        let limit = ceil(lineHeight * 6 + insetV)
        let measured = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        let height = max(ceil(lineHeight + insetV), measured)
        let overflows = height > limit
        if view.showsVerticalScrollIndicator != overflows {
            view.showsVerticalScrollIndicator = overflows
            if overflows { view.scheduleCaretScroll() }
        }
        return CGSize(width: width, height: min(height, limit))
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var text: Binding<String>
        var focused: Replying?
        var onHold: (Hold) -> Void
        var syncing = false
        init(text: Binding<String>, onHold: @escaping (Hold) -> Void) {
            self.text = text
            self.onHold = onHold
        }

        func textViewDidChange(_ view: UITextView) {
            guard !syncing else { return }
            // Always sync to SwiftUI so Send activates immediately (even while iOS marks the current English/Pinyin word);
            // updateUIView protects active markedTextRange from being overwritten back into UITextView.
            if text.wrappedValue != view.text {
                text.wrappedValue = view.text
            }
            view.invalidateIntrinsicContentSize()
            (view as? PastingTextView)?.scheduleCaretScroll()
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            (view as? PastingTextView)?.scheduleCaretScroll()
        }

        @objc func held(_ hold: UILongPressGestureRecognizer) {
            let point = hold.location(in: nil)
            switch hold.state {
            case .began, .changed: onHold(.moved(point))
            case .ended, .cancelled: onHold(.lifted)
            default: break
            }
        }

        // Without the keyboard a held press talks; with the keyboard up the field keeps its long press for selecting and
        // pasting. Beginning at 0.3 s it wins over the field's loupe on its own. Making the field's recognizers wait for it
        // deadlocked: among them are UIKit's relationship recognizers, which it waits for in turn, so it began only at the lift.
        func gestureRecognizerShouldBegin(_ hold: UIGestureRecognizer) -> Bool { hold.view?.isFirstResponder == false }
    }
}

/// A press held on the mic or the field: how far the finger has gone from where it began, then its lift.
enum Hold {
    case moved(CGPoint)
    case lifted
}

final class PastingTextView: UITextView {
    var onAttach: ([Attachment]) -> Void = { _ in }
    private var needsCaretScroll = false

    func scheduleCaretScroll() {
        needsCaretScroll = true
        setNeedsLayout()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.needsCaretScroll else { return }
            self.ensureCaretVisible()
            self.needsCaretScroll = false
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if needsCaretScroll {
            ensureCaretVisible()
        } else if contentSize.height <= bounds.height, contentOffset.y != 0 {
            contentOffset.y = 0
        }
    }

    private func ensureCaretVisible() {
        guard !isTracking, !isDragging, !isDecelerating, bounds.height > 0 else { return }
        if let manager = textLayoutManager {
            manager.ensureLayout(for: manager.documentRange)
        }
        guard contentSize.height > bounds.height else {
            if contentOffset.y != 0 { setContentOffset(.zero, animated: false) }
            return
        }
        guard let position = markedTextRange?.end ?? selectedTextRange?.end else { return }
        let rect = caretRect(for: position)
        guard !rect.isNull, !rect.isInfinite else { return }
        scrollRectToVisible(rect.insetBy(dx: 0, dy: -textContainerInset.bottom), animated: false)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(paste(_:)) ? UIPasteboard.general.numberOfItems > 0 : super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        let providers = UIPasteboard.general.itemProviders.filter { $0.attachmentType != nil }
        guard !providers.isEmpty else { return super.paste(sender) }
        Task { onAttach(await Attachment.load(providers)) }
    }
}

/// The system camera, full screen; a photo taken comes back as its bytes.
private struct Camera: UIViewControllerRepresentable {
    let take: (Data) -> Void
    let close: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) { context.coordinator.parent = self }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var parent: Camera
        init(_ parent: Camera) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let data = (info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9) { parent.take(data) }
            parent.close()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.close() }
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
