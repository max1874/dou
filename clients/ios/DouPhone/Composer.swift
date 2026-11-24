import DouKit
import SwiftUI

/// The message field, with one line above it for what Dou is doing (work elsewhere, the stop button for the task in the
/// conversation) or for whatever the last action answered.
struct Composer: View {
    @Environment(Conversation.self) private var conversation
    /// Opens the background tasks, from the status line.
    let showTasks: () -> Void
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
            if let line { lineView(line) } else { statusLine }
            HStack(alignment: .bottom, spacing: 8) {
                // The mockup's ＋ has nothing to offer yet, so it is drawn but does nothing.
                Image(systemName: "plus")
                    .font(.dou(16, .medium))
                    .foregroundStyle(Color.ink)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                TextField("消息", text: $text, prompt: Text("跟 Dou 说").foregroundStyle(Color.faint), axis: .vertical)
                    .font(.dou(16))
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

    /// Nothing at all when Dou is online and idle.
    @ViewBuilder private var statusLine: some View {
        let current = conversation.current
        let elsewhere = conversation.items.filter { $0.isActive && $0.id != current?.id }
        let status: (Color, String)? = switch conversation.connection {
        case .connecting: (.orange, "正在连接 Dou…")
        case .offline(let reason): (.red, "连不上 Dou：\(reason)")
        case .online: elsewhere.first.map { (Color.ok, describe($0, count: elsewhere.count)) }
        }
        if status != nil || current != nil {
            HStack(spacing: 7) {
                if let status {
                    Button(action: showTasks) {
                        HStack(spacing: 7) {
                            Circle().fill(status.0).frame(width: 6.5, height: 6.5)
                            Text(status.1).lineLimit(1)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                if let current {
                    let stop = { act { try await conversation.stop(current) } }
                    Button(action: stop) { Text("\(Image(systemName: "stop.fill")) 停止") }
                        .buttonStyle(.pill)
                        .rehearsal("停止", stop)
                }
            }
            .font(.dou(12.5))
            .foregroundStyle(Color.sub)
            .padding(.horizontal, 6)
        }
    }

    private func describe(_ item: Item, count: Int) -> String {
        let doing = item.status == .queued ? "排着队" : (item.background ? "在后台做" : "在做")
        let more = count > 1 ? " · 还有 \(count - 1) 件" : ""
        return "Dou \(doing)：\(item.prompt.split(separator: "\n").first.map(String.init) ?? "")\(more)"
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
