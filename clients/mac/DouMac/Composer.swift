import DouKit
import SwiftUI

/// Lightweight pill composer modeled on `coss.com/ui/chat`:
/// compact single-row rounded capsule that grows cleanly on multi-line input, with zero dead vertical chrome.
struct Composer: View {
    @Environment(Model.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.douScale) private var scale
    @State private var text = ""

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var placeholder: String {
        if let topic = model.activeTopic { return "在 \(topic.name) 里问 Dou" }
        return "问 Dou"
    }

    var body: some View {
        let fieldSize = round(15.5 * scale * 2) / 2
        VStack(alignment: .trailing, spacing: 8) {
            if let current = model.conversation.current(in: model.activeTopicId) {
                Button { Task { await model.stop(current) } } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "stop.fill").font(.system(size: 8))
                        Text("停止")
                    }
                }
                .buttonStyle(.coss(.outline, size: .xs))
                .keyboardShortcut(".", modifiers: .command)
            }

            HStack(alignment: .bottom, spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.sub)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)

                MessageField(text: $text, fontSize: fieldSize, onSubmit: send)
                    .overlay(alignment: .leading) {
                        if text.isEmpty {
                            Text(placeholder)
                                .font(.system(size: fieldSize))
                                .foregroundStyle(.faint)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.vertical, 6)

                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(canSend ? .onInk : .surface)
                        .frame(width: 32, height: 32)
                        .background(canSend ? .ink : .faint.opacity(0.36), in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("发送")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.composer, in: .rect(cornerRadius: 23, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(.line, lineWidth: 0.75))
            .shadow(color: .black.opacity(scheme == .dark ? 0.24 : 0.05), radius: 10, y: 2)
        }
        .frame(maxWidth: 720)
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
    }

    private func send() {
        guard canSend else { return }
        let message = text
        text = ""
        Task { if !(await model.send(message)) { text = message } }
    }
}
