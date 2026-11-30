import DouKit
import SwiftUI

/// Where Max talks to Dou, Grok's composer (`DESIGN.md`, 2026-11-30): one 44-point capsule the width of the column, growing with what he types, holding what he pasted or
/// dropped above the words. Its button sends; with nothing to send while Dou works on something here, it stops that (⌘.).
/// What Dou is doing elsewhere, and whether he can be reached, is in his column beside the conversation.
struct Composer: View {
    @Environment(Model.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.douScale) private var scale
    @State private var stopping = false

    private var text: String {
        get { model.draft }
        nonmutating set { model.draft = newValue }
    }
    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.attachments.isEmpty }

    var body: some View {
        let fieldSize = round(14 * scale * 2) / 2
        let current = model.conversation.current
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                if !model.attachments.isEmpty {
                    Attachments().padding(.top, 6)
                }
                // No placeholder: an empty field beside Dou needs no words saying what it is for (Max, 2026-11-30).
                MessageField(text: Bindable(model).draft, fontSize: fieldSize, onSubmit: send) { model.attachments += $0 }
                    .padding(.vertical, 4)
            }
            .frame(minHeight: 28)
            .motion(.presence, value: model.attachments.isEmpty)

            Group {
                // With a draft in the field the stop stays beside 发送, quieter, so stopping never costs what is typed.
                if let current {
                    Button {
                        stopping = true
                        Task {
                            await model.stop(current)
                            stopping = false
                        }
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(canSend ? .ink : .onInk)
                            .frame(width: 28, height: 28)
                            .background(canSend ? .frameBg : .ink, in: .circle)
                    }
                    .disabled(stopping)
                    .keyboardShortcut(".", modifiers: .command)
                    .help("停止 Dou 正在做的事（⌘.）")
                    .accessibilityLabel("停止")
                }
                if current == nil || canSend {
                    Button(action: send) {
                        // Always there, as Grok's microphone is; black once there is something to send.
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(canSend ? .onInk : .faint)
                            .frame(width: 28, height: 28)
                            .background(canSend ? .ink : .frameBg, in: .circle)
                    }
                    .disabled(!canSend)
                    .accessibilityLabel("发送")
                }
            }
            .buttonStyle(.plain)
            .transition(.opacity)
            .motion(.press, value: [canSend, current != nil])
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(.composer, in: .rect(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.line, lineWidth: 0.5))
        // rgba(0,0,0,.06) 0 2px 4px -2px, rgba(0,0,0,.05) 0 4px 12px -1px
        .shadow(color: .black.opacity(scheme == .dark ? 0.2 : 0.06), radius: 1, y: 2)
        .shadow(color: .black.opacity(scheme == .dark ? 0.2 : 0.05), radius: 5.5, y: 4)
        .frame(maxWidth: ConversationView.column)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
    }

    private func send() {
        guard canSend else { return }
        let (message, attached) = (text, model.attachments)
        (text, model.attachments) = ("", [])
        Task {
            if !(await model.send(message, attachments: attached)) { (text, model.attachments) = (message, attached + model.attachments) }
        }
    }
}

/// What is about to go with the words: pictures as thumbnails, files as chips, each with its × to take it out.
private struct Attachments: View {
    @Environment(Model.self) private var model

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(model.attachments) { attachment in
                Group {
                    if attachment.isImage, let image = NSImage(data: attachment.data) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 56, height: 56)
                            .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    } else {
                        FileChip(name: attachment.name, size: attachment.sizeText)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    Button { withMotion(.presence) { model.attachments.removeAll { $0.id == attachment.id } } } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.onInk, Color.ink)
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
