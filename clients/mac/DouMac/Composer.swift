import DouKit
import SwiftUI

/// Where Max talks to Dou: one quiet rounded field the width of the reading column, growing with what he types. The send
/// button is there once there is something to send; Return sends either way.
struct Composer: View {
    @Environment(Model.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.douScale) private var scale

    private var text: String {
        get { model.draft }
        nonmutating set { model.draft = newValue }
    }
    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var placeholder: String {
        if let topic = model.activeTopic { return "跟 Dou 说 \(topic.name) 的事" }
        return "跟 Dou 说"
    }

    var body: some View {
        let fieldSize = round(15.5 * scale * 2) / 2
        VStack(alignment: .leading, spacing: 8) {
            StatusLine()

            HStack(alignment: .bottom, spacing: 8) {
                MessageField(text: Bindable(model).draft, fontSize: fieldSize, onSubmit: send)
                    .overlay(alignment: .leading) {
                        if text.isEmpty {
                            Text(placeholder)
                                .font(.system(size: fieldSize))
                                .foregroundStyle(.faint)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.vertical, 5)

                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.onInk)
                        .frame(width: 32, height: 32)
                        .background(.ink, in: .circle)
                }
                .buttonStyle(.plain)
                .opacity(canSend ? 1 : 0)
                .disabled(!canSend)
                .motion(.press, value: canSend)
                .accessibilityLabel("发送")
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .background(.composer, in: .rect(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.line, lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.22 : 0.045), radius: 5, y: 2)
        }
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

/// What Dou is doing right now, just above where Max talks to it: the connection when it is not up, work running elsewhere
/// (the background, another Topic), and a stop button for the task in this thread. Nothing at all when Dou is idle.
struct StatusLine: View {
    @Environment(Model.self) private var model
    @State private var stopping = false

    /// Whether the line shows, for the conversation to make room for it smoothly.
    static func shows(in model: Model) -> Bool {
        model.conversation.connection != .online || model.conversation.items.contains(where: \.isActive)
    }

    var body: some View {
        let conversation = model.conversation
        let current = conversation.current(in: model.activeTopicId)
        let elsewhere = conversation.items.filter { $0.isActive && $0.id != current?.id }
        let status: (Color, String)? = switch conversation.connection {
        case .connecting: (.warning, "正在连接 Dou…")
        case .offline(let reason): (.danger, "连不上 Dou：\(reason)")
        case .unpaired: (.danger, "这台 Mac 的配对失效了，点这里重新配对")
        case .online: elsewhere.first.map { (.ok, line(for: $0, count: elsewhere.count)) }
        }

        if status != nil || current != nil {
            HStack(spacing: 7) {
                if let status {
                    Button {
                        if conversation.connection == .unpaired {
                            model.disconnectRemote()
                        } else if let item = elsewhere.first {
                            model.select(item.topic.map(Section.topic) ?? .dou)
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Circle().fill(status.0).frame(width: 6.5, height: 6.5)
                            Text(status.1).lineLimit(1).contentTransition(.opacity)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                if let current {
                    Button {
                        stopping = true
                        Task {
                            await model.stop(current)
                            stopping = false
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "stop.fill").font(.system(size: 8))
                            Text(stopping ? "正在停止" : "停止").contentTransition(.opacity)
                        }
                    }
                    .buttonStyle(.coss(.ghost, size: .xs))
                    .disabled(stopping)
                    .keyboardShortcut(".", modifiers: .command)
                }
            }
            .douFont(12.5)
            .foregroundStyle(.sub)
            .padding(.leading, 16)
            .motion(.swap, value: [status?.1, stopping ? "stopping" : nil])
            .transition(.presence(from: .bottom))
        }
    }

    private func line(for item: Item, count: Int) -> String {
        let doing = item.status == .queued ? "排着队" : (item.background ? "在后台做" : "在做")
        let more = count > 1 ? " · 还有 \(count - 1) 件" : ""
        return "Dou \(doing)：\(item.prompt.split(separator: "\n").first.map(String.init) ?? "")\(more)"
    }
}
