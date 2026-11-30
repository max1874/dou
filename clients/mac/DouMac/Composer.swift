import DouKit
import SwiftUI

/// Where Max talks to Dou: one rounded field the width of the column, growing with what he types, holding what he pasted or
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
        let fieldSize = round(15 * scale * 2) / 2
        let current = model.conversation.current
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                if !model.attachments.isEmpty {
                    Attachments().padding(.top, 5)
                }
                // No placeholder: an empty field beside Dou needs no words saying what it is for (Max, 2026-11-30).
                MessageField(text: Bindable(model).draft, fontSize: fieldSize, onSubmit: send) { model.attachments += $0 }
                    .padding(.vertical, 5)
            }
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
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(canSend ? .ink : .onInk)
                            .frame(width: 32, height: 32)
                            .background(canSend ? .selected : .ink, in: .circle)
                    }
                    .disabled(stopping)
                    .keyboardShortcut(".", modifiers: .command)
                    .help("停止 Dou 正在做的事（⌘.）")
                    .accessibilityLabel("停止")
                }
                if current == nil || canSend {
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(.onInk)
                            .frame(width: 32, height: 32)
                            .background(.ink, in: .circle)
                    }
                    .opacity(canSend ? 1 : 0)
                    .disabled(!canSend)
                    .accessibilityLabel("发送")
                }
            }
            .buttonStyle(.plain)
            .transition(.opacity)
            .motion(.press, value: [canSend, current != nil])
        }
        .padding(.leading, 18)
        .padding(.trailing, 7)
        .padding(.vertical, 7)
        .background(.composer, in: .rect(cornerRadius: 23, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(.line, lineWidth: 1))
        .shadow(color: .black.opacity(scheme == .dark ? 0.22 : 0.045), radius: 5, y: 2)
        .frame(maxWidth: ConversationView.column)
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 20)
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
