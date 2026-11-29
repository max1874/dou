import DouKit
import SwiftUI

/// Where Max talks to Dou: one rounded field the width of the column, growing with what he types. Its button sends what is
/// typed; with nothing typed while Dou works on something here, it stops that (⌘.). What Dou is doing elsewhere, and
/// whether he can be reached, is in his column beside the conversation.
struct Composer: View {
    @Environment(Model.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.douScale) private var scale
    @State private var stopping = false

    private var text: String {
        get { model.draft }
        nonmutating set { model.draft = newValue }
    }
    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let fieldSize = round(15 * scale * 2) / 2
        let current = model.conversation.current
        HStack(alignment: .bottom, spacing: 8) {
            MessageField(text: Bindable(model).draft, fontSize: fieldSize, onSubmit: send)
                .overlay(alignment: .leading) {
                    if text.isEmpty {
                        Text("跟 Dou 说")
                            .font(.system(size: fieldSize))
                            .foregroundStyle(.faint)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.vertical, 5)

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
        let message = text
        text = ""
        Task { if !(await model.send(message)) { text = message } }
    }
}
