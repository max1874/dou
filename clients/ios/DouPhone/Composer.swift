import DouKit
import SwiftUI

/// The message field, with the controls for the task Dou is working on in the conversation and a line for whatever the
/// last action answered.
struct Composer: View {
    @Environment(Conversation.self) private var conversation
    @State private var text = ""
    @State private var line: Line?

    private enum Line {
        /// A `/command`'s reply, shown here only, never in the conversation.
        case reply(String)
        case error(String)
    }

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 8) {
            if let line { lineView(line) } else if case .offline(let reason) = conversation.connection {
                Label("连不上 Dou：\(reason)", systemImage: "wifi.exclamationmark")
                    .font(.dou(12))
                    .foregroundStyle(Color.sub)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let current = conversation.current { controls(current) }
            HStack(alignment: .bottom, spacing: 8) {
                // The mockup's ＋ has nothing to offer yet, so it is drawn but does nothing.
                Image(systemName: "plus")
                    .font(.dou(16, .medium))
                    .foregroundStyle(Color.ink)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                TextField("消息", text: $text, prompt: Text("问 Dou").foregroundStyle(Color.faint), axis: .vertical)
                    .font(.dou(15))
                    .lineLimit(1...6)
                    .padding(.vertical, 6)
                Button { Task { await send() } } label: {
                    Image(systemName: "arrow.up")
                        .font(.dou(15, .semibold))
                        .foregroundStyle(hasText ? Color.onInk : Color.canvas)
                        .frame(width: 32, height: 32)
                        .background(hasText ? Color.ink : Color.faint.opacity(0.38), in: .circle)
                }
                .accessibilityLabel("发送")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.composer, in: .capsule)
            .shadow(color: .black.opacity(0.08), radius: 14, y: 4)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
    }

    private func controls(_ item: Item) -> some View {
        let stop = { act { try await conversation.stop(item) } }
        return HStack(spacing: 8) {
            Spacer()
            Button(action: stop) { Text("\(Image(systemName: "stop.fill")) 停止") }
        }
        .buttonStyle(.pill)
        .rehearsal("停止", stop)
    }

    private func lineView(_ line: Line) -> some View {
        HStack(alignment: .firstTextBaseline) {
            switch line {
            case .reply(let reply): Text(reply).foregroundStyle(Color.sub).textSelection(.enabled)
            case .error(let error): Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            }
            Spacer(minLength: 8)
            Button("关闭", systemImage: "xmark") { self.line = nil }
                .labelStyle(.iconOnly)
                .foregroundStyle(Color.sub)
        }
        .font(.dou(12))
        .padding(.horizontal, 4)
    }

    /// The send button stays ink like the mockup's even with nothing typed; an empty message is simply not sent.
    private func send() async {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        text = ""
        line = nil
        do {
            if let reply = try await conversation.send(message) { line = .reply(reply) }
        } catch {
            text = message
            line = .error(error.localizedDescription)
        }
    }

    private func act(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() } catch { line = .error(error.localizedDescription) }
        }
    }
}
