import DouKit
import SwiftUI

/// `coss.com/ui` Composer (`coss.com/ui/docs/components/composer`):
/// crisp bordered card with growing text area on top and a quiet action toolbar below.
struct Composer: View {
    @Environment(Model.self) private var model
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var placeholder: String {
        if let topic = model.activeTopic { return "在 \(topic.name) 里问 Dou…" }
        return "问 Dou…"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .trailing, spacing: 8) {
            if let current = model.conversation.current(in: model.activeTopicId) {
                HStack(spacing: 8) {
                    Button { Task { await model.stop(current) } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "stop.fill").font(.system(size: 8))
                            Text("停止")
                            CossKbd(keys: "⌘.")
                        }
                    }
                    .buttonStyle(.coss(.outline, size: .xs))
                    .keyboardShortcut(".", modifiers: .command)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                MessageField(text: $text, onSubmit: send)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(placeholder)
                                .font(.system(size: 14.5))
                                .foregroundStyle(.faint)
                                .padding(.top, 1)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 11)
                    .padding(.bottom, 2)

                HStack(spacing: 6) {
                    // Attachment slot placeholder matching coss Composer's persistent toolbar.
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.sub)
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)

                    Spacer()

                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(canSend ? .onInk : .faint)
                            .frame(width: 28, height: 28)
                            .background(
                                canSend ? .ink : .frameBg,
                                in: .rect(cornerRadius: 8, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(canSend ? .ink : .line, lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .accessibilityLabel("发送")
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .background(.composer, in: shape)
            .overlay(shape.strokeBorder(.inputLine, lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.05), radius: 3, y: 1.5)
        }
        .frame(maxWidth: 700)
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity)
    }

    private func send() {
        guard canSend else { return }
        let message = text
        text = ""
        Task { if !(await model.send(message)) { text = message } }
    }
}
