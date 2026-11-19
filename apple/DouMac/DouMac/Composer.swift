import DouKit
import SwiftUI

/// The message field, and while Dou works on a task in the conversation, the controls to stop it or send it away.
struct Composer: View {
    @Environment(Model.self) private var model
    @State private var text = ""

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let current = model.conversation.current {
                HStack(spacing: 8) {
                    Text("Dou 正在处理：\(current.prompt)").lineLimit(1).foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Button("转到后台") { Task { await model.background(current) } }
                    Button("停止", systemImage: "stop.fill") { Task { await model.stop(current) } }
                        .keyboardShortcut(".", modifiers: .command)
                }
                .font(.callout)
                .buttonBorderShape(.capsule)
                .padding(.horizontal, 6)
            }
            HStack(alignment: .bottom, spacing: 10) {
                MessageField(text: $text, onSubmit: send)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("问 Dou，或者让它记下来…").foregroundStyle(.secondary).allowsHitTesting(false)
                        }
                    }
                    .padding(.vertical, 6)
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .fontWeight(.semibold)
                        .foregroundStyle(.background)
                        .frame(width: 28, height: 28)
                        .background(canSend ? .primary : .tertiary, in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("发送")
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            .background(.background, in: .rect(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.separator))
            .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
        }
        .frame(maxWidth: 760)
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
    }

    private func send() {
        guard canSend else { return }
        let message = text
        text = ""
        Task { if !(await model.send(message)) { text = message } }
    }
}
