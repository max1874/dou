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
        VStack(spacing: 10) {
            if let line { lineView(line) } else if case .offline(let reason) = conversation.connection {
                Label("连不上 Dou：\(reason)", systemImage: "wifi.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let current = conversation.current { controls(current) }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("问 Dou，或者让它记下来…", text: $text, axis: .vertical)
                    .lineLimit(1...6)
                    .padding(.vertical, 8)
                    .padding(.leading, 8)
                Button("发送", systemImage: "arrow.up") { Task { await send() } }
                    .labelStyle(.iconOnly)
                    .font(.body.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || conversation.client == nil)
            }
            .padding(6)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func controls(_ item: Item) -> some View {
        HStack(spacing: 8) {
            Spacer()
            Button("转到后台", systemImage: "arrow.down.right.circle") {
                act { if try await !conversation.background(item) { line = .error("后台满了，等一个后台任务做完再转。") } }
            }
            Button("停止", systemImage: "stop.fill") {
                act { try await conversation.stop(item) }
            }
        }
        .buttonStyle(.glass)
        .font(.subheadline)
    }

    private func lineView(_ line: Line) -> some View {
        HStack(alignment: .firstTextBaseline) {
            switch line {
            case .reply(let reply): Text(reply).foregroundStyle(.secondary).textSelection(.enabled)
            case .error(let error): Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            }
            Spacer(minLength: 8)
            Button("关闭", systemImage: "xmark") { self.line = nil }
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
        }
        .font(.footnote)
        .padding(.horizontal, 4)
    }

    private func send() async {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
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
