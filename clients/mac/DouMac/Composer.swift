import DouKit
import SwiftUI

/// The message field, and while Dou works on a task in the conversation, the pills to send it away or stop it.
struct Composer: View {
    @Environment(Model.self) private var model
    @State private var text = ""

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let current = model.conversation.current {
                HStack(spacing: 8) {
                    Button("转到后台") { Task { await model.background(current) } }
                    Button { Task { await model.stop(current) } } label: {
                        Label("停止", systemImage: "stop.fill").labelStyle(StopLabel())
                    }
                    .keyboardShortcut(".", modifiers: .command)
                }
                .buttonStyle(.pill)
            }
            HStack(alignment: .bottom, spacing: 10) {
                // Nothing to attach yet: the circle holds the place the mockup gives it.
                Image(systemName: "plus")
                    .font(.system(size: 14))
                    .foregroundStyle(.sub)
                    .frame(width: 30, height: 30)
                    .overlay(Circle().strokeBorder(.line))
                    .accessibilityHidden(true)
                MessageField(text: $text, onSubmit: send)
                    .overlay(alignment: .leading) {
                        if text.isEmpty {
                            Text("问 Dou，或者让它记下来…").font(.system(size: 14)).foregroundStyle(.faint).allowsHitTesting(false)
                        }
                    }
                    .padding(.vertical, 6)
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.onInk)
                        .frame(width: 32, height: 32)
                        .background(.ink, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("发送")
            }
            .padding(7)
            .background(.surface, in: .rect(cornerRadius: 26))
            .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.line))
            .shadow(color: .black.opacity(0.05), radius: 5, y: 2)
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
