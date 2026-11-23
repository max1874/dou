import DouKit
import SwiftUI

/// Curated monochrome SF Symbols for Topics.
let topicIconChoices = [
    "envelope",
    "sparkles",
    "chart.line.uptrend.xyaxis",
    "briefcase",
    "heart",
    "book.closed",
    "house",
    "cart",
    "folder",
]

/// Inspector panel for a Topic: edit name, icon and focus instructions, see connected mailboxes (for Mail), or delete.
struct TopicInspector: View {
    @Environment(Model.self) private var model
    let topic: Topic

    @State private var name: String
    @State private var icon: String
    @State private var instructions: String
    @State private var saving = false
    @State private var error: String?
    @State private var confirmingDelete = false

    init(topic: Topic) {
        self.topic = topic
        _name = State(initialValue: topic.name)
        _icon = State(initialValue: topic.icon)
        _instructions = State(initialValue: topic.instructions)
    }

    private var dirty: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines) != topic.name ||
        icon != topic.icon ||
        instructions.trimmingCharacters(in: .whitespacesAndNewlines) != topic.instructions
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    TopicBadge(icon: icon, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(topic.name).font(.system(size: 14, weight: .semibold))
                        Text("id: \(topic.id)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.faint)
                    }
                    Spacer()
                    if dirty {
                        Button("保存") { save() }
                            .buttonStyle(.primaryPill)
                            .disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("名称").font(.system(size: 12)).foregroundStyle(.sub)
                    TextField("频道名称", text: $name)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.field, in: .rect(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("图标").font(.system(size: 12)).foregroundStyle(.sub)
                    HStack(spacing: 6) {
                        ForEach(topicIconChoices, id: \.self) { symbol in
                            let selected = icon == symbol
                            Button { icon = symbol } label: {
                                Image(systemName: symbol)
                                    .font(.system(size: 13))
                                    .foregroundStyle(selected ? .onInk : .sub)
                                    .frame(width: 28, height: 28)
                                    .background(selected ? .ink : .field, in: .circle)
                                    .overlay(Circle().strokeBorder(selected ? .clear : .line))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("专属指令").font(.system(size: 12)).foregroundStyle(.sub)
                    TextEditor(text: $instructions)
                        .font(.system(size: 12.5))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 88)
                        .padding(8)
                        .background(.field, in: .rect(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line))
                    Text("这个频道和主线共享同一个 Dou 与 ~/AI，只分开对话上下文。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.faint)
                }

                if topic.id == "mail" && !model.conversation.mailAccounts.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("已连接邮箱（mail 插件）").font(.system(size: 12)).foregroundStyle(.sub)
                        VStack(spacing: 0) {
                            ForEach(Array(model.conversation.mailAccounts.enumerated()), id: \.element.id) { index, account in
                                HStack(spacing: 8) {
                                    Text(account.email)
                                        .font(.system(size: 12.5))
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Circle().fill(account.authorized ? .ok : .orange).frame(width: 6, height: 6)
                                    Text(account.authorized ? "正常" : "待授权")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.sub)
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                if index < model.conversation.mailAccounts.count - 1 {
                                    Rectangle().fill(.line).frame(height: 1)
                                }
                            }
                        }
                        .background(.field, in: .rect(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line))
                    }
                }

                if let error {
                    Text(error).font(.system(size: 12)).foregroundStyle(.red)
                }

                Divider()

                Button("删除这个 Topic") { confirmingDelete = true }
                    .buttonStyle(.pill)
                    .foregroundStyle(.red)
                    .confirmationDialog("删除「\(topic.name)」？", isPresented: $confirmingDelete) {
                        Button("删除", role: .destructive) {
                            Task { error = await model.deleteTopic(id: topic.id) }
                        }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("会从侧栏移除该频道；已经记进 ~/AI 和长期记忆里的内容都会保留。")
                    }
            }
            .padding(20)
        }
        .onChange(of: topic) { _, next in
            name = next.name
            icon = next.icon
            instructions = next.instructions
            error = nil
        }
    }

    private func save() {
        saving = true
        error = nil
        Task {
            error = await model.updateTopic(id: topic.id, name: name, icon: icon, instructions: instructions)
            saving = false
        }
    }
}
