import DouKit
import SwiftUI

/// Lightweight pill composer modeled on `coss.com/ui/chat`:
/// compact single-row rounded capsule that grows cleanly on multi-line input, with zero dead vertical chrome.
struct Composer: View {
    @Environment(Model.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.douScale) private var scale
    @State private var text = ""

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
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.sub)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)

                MessageField(text: $text, fontSize: fieldSize, onSubmit: send)
                    .overlay(alignment: .leading) {
                        if text.isEmpty {
                            Text(placeholder)
                                .font(.system(size: fieldSize))
                                .foregroundStyle(.faint)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.vertical, 6)

                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(canSend ? .onInk : .surface)
                        .frame(width: 32, height: 32)
                        .background(canSend ? .ink : .faint.opacity(0.36), in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("发送")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.composer, in: .rect(cornerRadius: 23, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(.line, lineWidth: 0.75))
            .shadow(color: .black.opacity(scheme == .dark ? 0.24 : 0.05), radius: 10, y: 2)
        }
        .frame(maxWidth: 720)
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
private struct StatusLine: View {
    @Environment(Model.self) private var model

    var body: some View {
        let conversation = model.conversation
        let current = conversation.current(in: model.activeTopicId)
        let elsewhere = conversation.items.filter { $0.isActive && $0.id != current?.id }
        let status: (Color, String)? = switch conversation.connection {
        case .connecting: (.warning, "正在连接 Dou…")
        case .offline(let reason): (.danger, "连不上 Dou：\(reason)")
        case .online: elsewhere.first.map { (.ok, line(for: $0, count: elsewhere.count)) }
        }

        if status != nil || current != nil {
            HStack(spacing: 7) {
                if let status {
                    Button {
                        if let item = elsewhere.first { model.select(item.topic.map(Section.topic) ?? .dou) }
                    } label: {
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
                    Button { Task { await model.stop(current) } } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "stop.fill").font(.system(size: 8))
                            Text("停止")
                        }
                    }
                    .buttonStyle(.coss(.ghost, size: .xs))
                    .keyboardShortcut(".", modifiers: .command)
                }
            }
            .douFont(12.5)
            .foregroundStyle(.sub)
            .padding(.leading, 18)
        }
    }

    private func line(for item: Item, count: Int) -> String {
        let doing = item.status == .queued ? "排着队" : (item.background ? "在后台做" : "在做")
        let more = count > 1 ? " · 还有 \(count - 1) 件" : ""
        return "Dou \(doing)：\(item.prompt.split(separator: "\n").first.map(String.init) ?? "")\(more)"
    }
}
