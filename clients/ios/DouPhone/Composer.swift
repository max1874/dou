import DouKit
import SwiftUI

/// The message field, with what Dou is doing above it (work elsewhere, the stop button for the task in the conversation) and,
/// above that, why the last action failed.
struct Composer: View {
    @Environment(Conversation.self) private var conversation
    /// Opens the background tasks, or the connection while there is none, from the status line.
    let showTasks: () -> Void
    let showConnection: () -> Void
    @State private var text = ""
    @State private var error: String?

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Nothing at all when Dou is online and idle.
    private var status: (color: Color, text: String)? {
        switch conversation.connection {
        case .connecting: return (.orange, "正在连接 Dou…")
        case .offline(let reason): return (.red, "连不上 Dou：\(reason)")
        case .unpaired: return (.red, "这台设备的配对失效了")
        case .online:
            let elsewhere = conversation.items.filter { $0.isActive && $0.id != conversation.current?.id }
            return elsewhere.first.map { (Color.ok, describe($0, count: elsewhere.count)) }
        }
    }

    var body: some View {
        let status = status
        VStack(spacing: 8) {
            if let error { errorLine(error).transition(.presence(from: .bottom)) }
            if status != nil || conversation.current != nil {
                statusLine(status).transition(.presence(from: .bottom))
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("消息", text: $text, prompt: Text("跟 Dou 说").foregroundStyle(Color.faint), axis: .vertical)
                    .font(.dou(16))
                    .lineLimit(1...6)
                    .padding(.vertical, 6)
                Button { Task { await send() } } label: { Image(systemName: "arrow.up") }
                    .buttonStyle(SendButtonStyle())
                    .disabled(!hasText)
                    .accessibilityLabel("发送")
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            .background(Color.composer, in: .capsule)
            // The shadow lifts the field off a white page; on the dark one only the edge shows where it is.
            .overlay { Capsule().strokeBorder(Color.line) }
            .shadow(color: .black.opacity(0.08), radius: 14, y: 4)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .motion(.presence, value: [error != nil, status != nil || conversation.current != nil])
        // A failure from before the connection came back no longer holds.
        .onChange(of: conversation.connection) { _, connection in
            if connection == .online { error = nil }
        }
    }

    private func statusLine(_ status: (color: Color, text: String)?) -> some View {
        HStack(spacing: 7) {
            if let status {
                Button(action: conversation.connection == .online ? showTasks : showConnection) {
                    HStack(spacing: 7) {
                        Circle().fill(status.color).frame(width: 6.5, height: 6.5)
                        Text(status.text).lineLimit(1)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            if let current = conversation.current {
                StopButton(item: current) { error = $0 }.id(current.id)
            }
        }
        .font(.dou(12.5))
        .foregroundStyle(Color.sub)
        .padding(.horizontal, 6)
    }

    private func describe(_ item: Item, count: Int) -> String {
        let doing = item.status == .queued ? "排着队" : (item.background ? "在后台做" : "在做")
        let more = count > 1 ? " · 还有 \(count - 1) 件" : ""
        return "Dou \(doing)：\(item.prompt.split(separator: "\n").first.map(String.init) ?? "")\(more)"
    }

    private func errorLine(_ error: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            Spacer(minLength: 8)
            Button("关闭", systemImage: "xmark") { self.error = nil }
                .labelStyle(.iconOnly)
                .foregroundStyle(Color.sub)
        }
        .font(.dou(12))
        .padding(.horizontal, 4)
    }

    private func send() async {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        text = ""
        error = nil
        do {
            _ = try await conversation.send(message)
        } catch {
            // Give the message back without losing anything typed since.
            text = text.isEmpty ? message : message + "\n" + text
            self.error = error.localizedDescription
        }
    }
}

/// The round send button: there once there is something to send, and it gives a little under the finger.
private struct SendButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.dou(15, .semibold))
            .foregroundStyle(Color.onInk)
            .frame(width: 32, height: 32)
            .background(Color.ink, in: .circle)
            .opacity(enabled ? 1 : 0)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .motion(.press, value: [configuration.isPressed, enabled])
    }
}

/// 停止 for a task: it says it is stopping until the task's own event takes it away, and comes back if the stop fails.
struct StopButton: View {
    @Environment(Conversation.self) private var conversation
    let item: Item
    let failed: (String) -> Void
    @State private var stopping = false

    var body: some View {
        Button(action: stop) {
            Text(stopping ? "正在停止" : "\(Image(systemName: "stop.fill")) 停止").contentTransition(.opacity)
        }
        .buttonStyle(.pill)
        .disabled(stopping)
        .motion(.swap, value: stopping)
        .rehearsal("停止", stop)
    }

    private func stop() {
        stopping = true
        Task {
            do { try await conversation.stop(item) } catch {
                stopping = false
                failed(error.localizedDescription)
            }
        }
    }
}
