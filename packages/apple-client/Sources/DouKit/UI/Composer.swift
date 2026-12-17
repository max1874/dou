import PhotosUI
import SwiftUI

/// Where Max talks to Dou: one field floating over the foot of the conversation, growing with what he types, holding what
/// he pasted, dropped or added with its + above the words. Its button sends; with nothing to send while Dou works on
/// something here, the same button stops that, and with a draft the stop stays beside it, so stopping never costs what is
/// typed.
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
        VStack(alignment: .leading, spacing: 8) {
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
                Pending(attachments: $attachments).padding(.top, 6).padding(.horizontal, -8)
            }
            HStack(alignment: .bottom, spacing: 8) {
                #if os(iOS)
                let talking = voice.recording || voice.transcribing
                if voice.handsFree {
                    RoundButton(icon: .close, label: "不发了", prominent: false) { stopTalking(.cancel) }
                } else if attaches && !talking {
                    AttachMenu { attachments += $0 }
                }
                // The field stays while Max talks, only hidden: a hold that began on it must outlive the recording it starts.
                ZStack(alignment: .leading) {
                    MessageField(text: $draft, focus: replying, onSubmit: submit, onHold: { hold($0) }) { attachments += $0 }
                        .padding(.vertical, 5)
                        .frame(minHeight: 30)
                        .opacity(talking ? 0 : 1)
                        .allowsHitTesting(!voice.handsFree)
                    if voice.recording {
                        let holding = voice.held
                        HStack(spacing: 10) {
                            RecordingDot(still: voice.mode == .cancel)
                            Text(voice.clockText).text(.callout, weight: .semibold).monospacedDigit()
                            Waveform(levels: voice.levels, color: voice.mode == .cancel ? .secondary : .primary)
                                .frame(height: 24)
                                .frame(maxWidth: .infinity)
                            if holding {
                                // Points the way a held press is dropped, and fades as the finger goes there.
                                Icon(.back, size: 15)
                                    .foregroundStyle(.secondary)
                                    .opacity(1 + voice.drag.width / VoiceRecorder.cancelDistance)
                                    .offset(x: voice.drag.width * 0.3)
                            }
                        }
                        .padding(.leading, 8)
                        // Clear of the big circle that covers the mic while it is held.
                        .padding(.trailing, holding ? HoldCircle.side / 2 - buttonSide / 2 - 8 + 16 : 8)
                        .frame(minHeight: 36)
                    } else if voice.transcribing {
                        Typing(dot: 4, relativeTo: .callout)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 36)
                    }
                }
                #else
                if attaches { AttachMenu { attachments += $0 } }
                // No placeholder: an empty field beside Dou needs no words saying what it is for.
                MessageField(text: $draft, focus: replying, onSubmit: submit) { attachments += $0 }
                    .padding(.vertical, 5)
                    .frame(minHeight: 30)
                #endif
                if let current {
                    RoundButton(icon: .stop, label: "停止", prominent: !canSend) {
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
                #if os(iOS)
                if voice.handsFree {
                    RoundButton(icon: .pencil, label: "放进输入框", prominent: false) { stopTalking(.edit) }
                    RoundButton(icon: .send, label: "发送", prominent: true) { stopTalking(.send) }
                } else if current == nil && attaches && !canSend {
                    voiceButton
                } else if current == nil || canSend {
                    RoundButton(icon: .send, label: "发送", prominent: canSend, action: submit).disabled(!canSend)
                }
                #else
                if current == nil || canSend {
                    RoundButton(icon: .send, label: "发送", prominent: canSend, action: submit).disabled(!canSend)
                }
                #endif
            }
        }
        .padding(.leading, attaches ? 8 : 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: Tokens.fieldRadius, style: .continuous))
        #if os(macOS)
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.fieldRadius, style: .continuous)
                .strokeBorder(.primary.opacity(0.075), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.06), radius: 14, y: 4)
        .frame(maxWidth: 740)
        .padding(.horizontal, 28)
        .padding(.bottom, 14)
        #else
        .overlay(alignment: .bottomTrailing) {
            if voice.held && voice.recording {
                // Centred on the mic: the composer's 8 pt inset plus half the button.
                HoldCircle(drag: voice.drag, mode: voice.mode, level: voice.levels.last ?? 0)
                    .offset(x: HoldCircle.side / 2 - 8 - buttonSide / 2, y: HoldCircle.side / 2 - 8 - buttonSide / 2)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottomTrailing)))
            }
        }
        .motion(.presence, value: voice.held && voice.recording)
        .motion(.swap, value: voice.handsFree)
        .frame(maxWidth: Tokens.column)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
        #endif
        .padding(.top, 6)
        .frame(maxWidth: .infinity)
        .motion(.presence, value: attachments.isEmpty)
        .motion(.presence, value: replying)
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

    #if os(iOS)
    private var voiceButton: some View {
        let active = voice.recording
        // The press is held by a shape that stays put while the button turns into the recording one: a gesture whose view
        // is redrawn under the finger is cancelled without ending, and the lift never reaches it.
        return Color.clear
            .frame(width: buttonSide, height: buttonSide)
            .overlay {
                Icon(.mic, size: 16, filled: active)
                    .foregroundStyle(active ? AnyShapeStyle(.background) : AnyShapeStyle(.secondary))
                    .frame(width: buttonSide, height: buttonSide)
                    .background(active ? AnyShapeStyle(voice.mode == .cancel ? Color.secondary : Tokens.danger) : AnyShapeStyle(.quaternary), in: .circle)
                    .opacity(voice.held && active ? 0 : 1)
                    .allowsHitTesting(false)
            }
            .contentShape(.circle)
            .accessibilityLabel("按住说话")
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { hold(.moved($0.translation)) }
                    .onEnded { _ in hold(.lifted, locks: true) }
            )
    }

    /// A finger held on the mic, or on the field while it has no keyboard: talking until it lifts. A tap that `locks` (on
    /// the mic) goes on recording without the finger.
    private func hold(_ phase: Hold, locks: Bool = false) {
        switch phase {
        case .moved(let translation) where voice.recording: voice.update(translation: translation)
        case .moved: voice.press()
        case .lifted: if let captured = voice.release(locks: locks) { talked(captured) }
        }
    }

    private func stopTalking(_ mode: VoiceRecorder.Mode) {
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

#if os(iOS)
/// The last moments' loudness as bars, newest at the trailing end; before there is any, a row of dots.
private struct Waveform: View {
    let levels: [CGFloat]
    let color: Color

    var body: some View {
        Canvas { context, size in
            let (bar, gap): (CGFloat, CGFloat) = (3, 2)
            let count = Int((size.width + gap) / (bar + gap))
            let shown = Array(repeating: 0, count: max(0, count - levels.count)) + levels.suffix(count)
            for (index, level) in shown.enumerated() {
                let height = bar + level * (size.height - bar)
                let rect = CGRect(x: CGFloat(index) * (bar + gap), y: (size.height - height) / 2, width: bar, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: bar / 2), with: .color(color))
            }
        }
    }
}

/// What the mic becomes while it is held: a big red circle under the finger that follows it left or up, swelling with
/// the voice, and above it a glass capsule with the pencil, where going up keeps the words in the field instead of
/// sending them. Left far enough, the circle greys and turns into the ✕.
private struct HoldCircle: View {
    static let side: CGFloat = 88
    let drag: CGSize
    let mode: VoiceRecorder.Mode
    let level: CGFloat
    @State private var shown = false

    var body: some View {
        let cancelling = mode == .cancel
        let up = -drag.height / VoiceRecorder.editDistance
        ZStack(alignment: .bottom) {
            ZStack {
                Circle()
                    .fill((cancelling ? Color.secondary : Tokens.danger).opacity(0.22))
                    .scaleEffect(1 + 0.4 * level)
                    .animation(.linear(duration: 0.08), value: level)
                Circle().fill(cancelling ? AnyShapeStyle(.secondary) : AnyShapeStyle(Tokens.danger))
                Icon(cancelling ? .close : .mic, size: 26, filled: true).foregroundStyle(.white)
            }
            .frame(width: Self.side, height: Self.side)
            .offset(drag)
            EditCapsule(progress: min(1, max(0, up)), active: mode == .edit)
                .padding(.bottom, Self.side + 40)
                .opacity(shown ? 1 : 0)
                .scaleEffect(shown ? 1 : 0.9)
        }
        .frame(width: Self.side)
        .scaleEffect(shown ? 1 : 0.9, anchor: .bottom)
        .allowsHitTesting(false)
        .onAppear { withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { shown = true } }
        .motion(.swap, value: mode)
        .accessibilityHidden(true)
    }
}

/// Glass, 40 by 72, the pencil at its top and an arrow under it nodding upwards; the finger going up closes the two
/// together and the capsule shortens, and once it is reached it fills.
private struct EditCapsule: View {
    let progress: CGFloat
    let active: Bool
    @State private var nod = false

    var body: some View {
        VStack(spacing: 16 * (1 - progress)) {
            Icon(.pencil, size: 16, filled: active)
            Icon(.down, size: 12)
                .rotationEffect(.degrees(180))
                .offset(y: nod && progress == 0 ? -2 : 0)
                .opacity(1 - progress)
        }
        .foregroundStyle(active ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
        .frame(width: 40, height: 72 - 24 * progress)
        .background {
            if active { Capsule().fill(.primary) } else { Color.clear.glassEffect(.regular, in: .capsule) }
        }
        .onAppear { withAnimation(.easeInOut(duration: 1).repeatForever()) { nod = true } }
    }
}

/// Red while it records, blinking every half second as a recording light does; still and grey while the clip is about to
/// be dropped.
private struct RecordingDot: View {
    let still: Bool
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(still ? AnyShapeStyle(.secondary) : AnyShapeStyle(Tokens.danger))
            .frame(width: 8, height: 8)
            .opacity(dim && !still ? 0.2 : 1)
            .onAppear { withAnimation(.easeIn(duration: 0.5).delay(0.2).repeatForever()) { dim = true } }
    }
}
#endif

/// The round buttons' side, the + included, so the field's two ends match.
#if os(macOS)
private let buttonSide: CGFloat = 30
#else
private let buttonSide: CGFloat = 36
#endif

private struct RoundButton: View {
    let icon: Icon.Kind
    let label: String
    let prominent: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Icon(icon, size: icon == .stop ? 12 : 15, filled: true)
                .foregroundStyle(prominent ? AnyShapeStyle(.background) : AnyShapeStyle(.secondary))
                .frame(width: buttonSide, height: buttonSide)
                .background(prominent ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary), in: .circle)
                .opacity(enabled || !prominent ? 1 : 0.5)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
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
            Icon(.plus, size: 18)
                .foregroundStyle(.secondary)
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
        if textView.string != text { textView.string = text }
        if context.coordinator.focused != focus {
            context.coordinator.focused = focus
            if focus != nil { DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) } }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? 400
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
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.accessibilityLabel = "消息"
        return view
    }

    func updateUIView(_ view: PastingTextView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onHold = onHold
        view.onAttach = onAttach
        if view.text != text { view.text = text }
        if context.coordinator.focused != focus {
            context.coordinator.focused = focus
            if focus != nil { DispatchQueue.main.async { view.becomeFirstResponder() } }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PastingTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        let limit = ceil((view.font?.lineHeight ?? 20) * 6)
        let height = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        view.isScrollEnabled = height > limit
        return CGSize(width: width, height: min(height, limit))
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var text: Binding<String>
        var focused: Replying?
        var onHold: (Hold) -> Void
        private var origin = CGPoint.zero
        init(text: Binding<String>, onHold: @escaping (Hold) -> Void) {
            self.text = text
            self.onHold = onHold
        }

        func textViewDidChange(_ view: UITextView) { text.wrappedValue = view.text }

        @objc func held(_ hold: UILongPressGestureRecognizer) {
            let point = hold.location(in: hold.view)
            switch hold.state {
            case .began:
                origin = point
                onHold(.moved(.zero))
            case .changed: onHold(.moved(CGSize(width: point.x - origin.x, height: point.y - origin.y)))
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
    case moved(CGSize)
    case lifted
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
