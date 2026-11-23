import DouKit
import SwiftUI

/// The message field, and while Dou works on a task in the conversation, the pills to send it away or stop it.
struct Composer: View {
    @Environment(Model.self) private var model
    @State private var text = ""

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var placeholder: String {
        if let topic = model.activeTopic { return "在 \(topic.name) 里问 Dou" }
        return "问 Dou"
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let current = model.conversation.current(in: model.activeTopicId) {
                HStack(spacing: 8) {
                    Button { Task { await model.stop(current) } } label: {
                        Label("停止", systemImage: "stop.fill").labelStyle(StopLabel())
                    }
                    .keyboardShortcut(".", modifiers: .command)
                }
                .buttonStyle(.pill)
            }
            HStack(alignment: .bottom, spacing: 8) {
                // Nothing to attach yet: the icon holds the place for attachments.
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.ink)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                MessageField(text: $text, onSubmit: send)
                    .overlay(alignment: .leading) {
                        if text.isEmpty {
                            Text(placeholder).font(.system(size: 15)).foregroundStyle(.faint).allowsHitTesting(false)
                        }
                    }
                    .padding(.vertical, 6)
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(canSend ? .onInk : .surface)
                        .frame(width: 32, height: 32)
                        .background(canSend ? .ink : .faint.opacity(0.38), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("发送")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.composer, in: .capsule)
            .overlay(Capsule().strokeBorder(.line.opacity(0.75), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 3)
        }
        .frame(maxWidth: 680)
        .padding(.horizontal, 28)
        .padding(.top, 10)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity)
    }

    private func send() {
        guard canSend else { return }
        let message = text
        text = ""
        Task { if !(await model.send(message)) { text = message } }
    }
}

/// "■ 停止": a small square before the word.
private struct StopLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 8))
            configuration.title
        }
    }
}
