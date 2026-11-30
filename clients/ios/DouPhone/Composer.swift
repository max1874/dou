import DouKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Where Max talks to Dou (`DESIGN.md`, "大刀阔斧"): one rounded field, growing with what he types, holding what he pasted or
/// dropped above the words. Its button sends; with nothing typed while Dou works on something here, it stops that, and with
/// a draft a quieter stop stands beside it. What Dou does elsewhere, and whether he can be reached, is behind his face.
struct Composer: View {
    @Environment(Conversation.self) private var conversation
    @State private var text = ""
    @State private var attachments: [Attachment] = []
    @State private var error: String?
    @State private var dropping = false

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty }

    var body: some View {
        let current = conversation.current
        VStack(spacing: 8) {
            if let error { errorLine(error).transition(.presence(from: .bottom)) }
            VStack(alignment: .leading, spacing: 8) {
                if !attachments.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(attachments) { attachment in
                                AttachmentView(attachment: attachment) { attachments.removeAll { $0.id == attachment.id } }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .padding(.top, 6)
                    .transition(.presence(from: .bottom))
                    // 发送 is there from launch; a rehearsal presses it once something has been pasted.
                    .rehearsal("发送") { Task { await send() } }
                }
                HStack(alignment: .bottom, spacing: 8) {
                    // No placeholder: an empty field beside Dou needs no words saying what it is for (Max, 2026-11-30).
                    MessageField(text: $text) { attachments += $0 }
                        .padding(.vertical, 6)
                    if let current {
                        StopButton(item: current, failed: { error = $0 }) { stopping in
                            Image(systemName: "stop.fill")
                                .font(.dou(12, .semibold))
                                .accessibilityLabel(stopping ? "正在停止" : "停止")
                        }
                        .buttonStyle(RoundButtonStyle(quiet: canSend))
                        .id(current.id)
                    }
                    // With a draft the stop stays beside 发送, quieter, so stopping never costs what is typed.
                    if current == nil || canSend {
                        Button { Task { await send() } } label: { Image(systemName: "arrow.up") }
                            .buttonStyle(RoundButtonStyle())
                            .opacity(canSend ? 1 : 0)
                            .disabled(!canSend)
                            .accessibilityLabel("发送")
                    }
                }
                .motion(.press, value: [canSend, current != nil])
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .background(Color.composer, in: .rect(cornerRadius: 22, style: .continuous))
            // The shadow lifts the field off a white page; on the dark one only the edge shows where it is.
            .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(dropping ? Color.sub : .line) }
            .shadow(color: .black.opacity(0.08), radius: 14, y: 4)
            .onDrop(of: [.item], isTargeted: $dropping) { providers in
                Task { await take(providers) }
                return true
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .motion(.presence, value: [error != nil, attachments.isEmpty])
        // A failure from before the connection came back no longer holds.
        .onChange(of: conversation.connection) { _, connection in
            if connection == .online { error = nil }
        }
    }

    private func errorLine(_ error: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Color.danger)
            Spacer(minLength: 8)
            Button("关闭", systemImage: "xmark") { self.error = nil }
                .labelStyle(.iconOnly)
                .foregroundStyle(Color.sub)
        }
        .font(.dou(13))
        .padding(.horizontal, 6)
    }

    /// Pictures and files dropped become attachments; dropped words join the draft.
    private func take(_ providers: [NSItemProvider]) async {
        attachments += await Attachment.load(providers)
        for provider in providers where provider.attachmentType == nil && provider.canLoadObject(ofClass: String.self) {
            let words = await withCheckedContinuation { done in
                _ = provider.loadObject(ofClass: String.self) { words, _ in done.resume(returning: words) }
            }
            if let words { text += words }
        }
    }

    private func send() async {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let sending = attachments
        guard !message.isEmpty || !sending.isEmpty else { return }
        text = ""
        attachments = []
        error = nil
        do {
            _ = try await conversation.send(message, attachments: sending)
        } catch {
            // Give the message back without losing anything typed or pasted since.
            text = text.isEmpty ? message : message + "\n" + text
            attachments = sending + attachments
            self.error = error.localizedDescription
        }
    }
}

/// Something pasted or dropped, waiting in the composer: a picture as a thumbnail, a file as a chip, each with a × that takes
/// it back out.
private struct AttachmentView: View {
    let attachment: Attachment
    let remove: () -> Void
    @State private var thumbnail: UIImage?

    var body: some View {
        if attachment.isImage {
            Group {
                if let thumbnail { Image(uiImage: thumbnail).resizable().scaledToFill() } else { Color.card }
            }
            .frame(width: 56, height: 56)
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.line) }
            .overlay(alignment: .topTrailing) {
                Button("去掉", systemImage: "xmark", action: remove)
                    .labelStyle(.iconOnly)
                    .font(.dou(9, .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(.black.opacity(0.55), in: .circle)
                    .padding(3)
            }
            .task { thumbnail = await UIImage(data: attachment.data)?.byPreparingThumbnail(ofSize: CGSize(width: 168, height: 168)) }
        } else {
            FileChip(name: attachment.name, size: attachment.sizeText, remove: remove)
        }
    }
}

/// The composer's round button: 发送 in ink, or 停止 in ink with nothing typed and quieter beside a draft.
private struct RoundButtonStyle: ButtonStyle {
    var quiet = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.dou(15, .semibold))
            .foregroundStyle(quiet ? Color.ink : .onInk)
            .frame(width: 32, height: 32)
            .background(quiet ? Color.selected : .ink, in: .circle)
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .motion(.press, value: [configuration.isPressed, enabled])
    }
}

/// 停止 for a task: it shows it is stopping until the task's own event takes it away, and comes back if the stop fails.
struct StopButton<Face: View>: View {
    @Environment(Conversation.self) private var conversation
    let item: Item
    let failed: (String) -> Void
    @ViewBuilder let face: (_ stopping: Bool) -> Face
    @State private var stopping = false

    var body: some View {
        Button(action: stop) { face(stopping).contentTransition(.opacity) }
            .disabled(stopping)
            .motion(.swap, value: stopping)
            .rehearsal("停止", stop)
    }

    private func stop() {
        stopping = true
        Task {
            do { try await conversation.stop(item) } catch {
                stopping = false
                failed(error.localizedDescription)
            }
        }
    }
}
