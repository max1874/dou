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

    var body: some View {
        VStack(spacing: 8) {
            if let line { lineView(line) } else if case .offline(let reason) = conversation.connection {
                Label("连不上 Dou：\(reason)", systemImage: "wifi.exclamationmark")
                    .font(.dou(12))
                    .foregroundStyle(Color.sub)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let current = conversation.current { controls(current) }
            HStack(alignment: .bottom, spacing: 10) {
                // The mockup's ＋ has nothing to offer yet, so it is drawn but does nothing.
                Image(systemName: "plus")
                    .font(.dou(15))
                    .foregroundStyle(Color.sub)
                    .frame(width: 30, height: 30)
                    .overlay { Circle().strokeBorder(Color.line) }
                    .accessibilityHidden(true)
                TextField("消息", text: $text, prompt: Text("问 Dou，或者让它记下来…").foregroundStyle(Color.faint), axis: .vertical)
                    .font(.dou(14))
                    .lineLimit(1...6)
                    .padding(.vertical, 6)
                Button { Task { await send() } } label: {
                    Image(systemName: "arrow.up")
                        .font(.dou(16, .semibold))
                        .foregroundStyle(Color.onInk)
                        .frame(width: 32, height: 32)
                        .background(Color.ink, in: .circle)
                }
                .accessibilityLabel("发送")
            }
            .padding(7)
            .background(Color.canvas, in: .rect(cornerRadius: 26))
            .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(Color.line) }
            .shadow(color: .black.opacity(0.05), radius: 5, y: 2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func controls(_ item: Item) -> some View {
        let background = { act { if try await !conversation.background(item) { line = .error("后台满了，等一个后台任务做完再转。") } } }
        let stop = { act { try await conversation.stop(item) } }
        return HStack(spacing: 8) {
            Spacer()
            Button("转到后台", action: background)
            Button(action: stop) { Text("\(Image(systemName: "stop.fill")) 停止") }
        }
        .buttonStyle(.pill)
        .rehearsal("转到后台", background)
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
