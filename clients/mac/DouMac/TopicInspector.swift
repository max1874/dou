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

/// Clean flat Topic inspector without nested gray frames.
struct TopicInspector: View {
    @Environment(Model.self) private var model
    let topic: Topic

    @State private var name: String
    @State private var icon: String
    @State private var instructions: String
    @State private var saving = false
    @State private var saved = false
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
                    Text(topic.name).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Group {
                        if saving {
                            ProgressView().controlSize(.mini)
                        } else if saved {
                            Text("已保存").font(.system(size: 12)).foregroundStyle(.faint)
                        }
                    }
                    .transition(.opacity)
                }
                .motion(.swap, value: [saving, saved])

                VStack(alignment: .leading, spacing: 6) {
                    Text("名称").font(.system(size: 12, weight: .medium)).foregroundStyle(.sub)
                    TextField("频道名称", text: $name)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7.5)
                        .cossInputChrome(radius: 8)
                    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("频道要有个名字，空着不会保存。").font(.system(size: 11.5)).foregroundStyle(.dangerFg)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("图标").font(.system(size: 12, weight: .medium)).foregroundStyle(.sub)
                    HStack(spacing: 6) {
                        ForEach(topicIconChoices, id: \.self) { symbol in
                            let selected = icon == symbol
                            Button { icon = symbol } label: {
                                Image(systemName: symbol)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(selected ? .onInk : .sub)
                                    .frame(width: 28, height: 28)
                                    .background(selected ? .ink : .frameBg, in: .circle)
                                    .motion(.press, value: selected)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Dou 在这里要注意什么").font(.system(size: 12, weight: .medium)).foregroundStyle(.sub)
                    TextEditor(text: $instructions)
                        .font(.system(size: 12.5))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 88)
                        .padding(8)
                        .cossInputChrome(radius: 9)
                    Text("Dou 在这个频道里会先照这段话做。它还是同一个 Dou，记得的事情都一样。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.faint)
                }

                if topic.id == "mail" && !model.conversation.mailAccounts.isEmpty {
                    CossSeparator()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("已连接邮箱（\(model.conversation.mailAccounts.count)）")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.sub)
                        VStack(spacing: 0) {
                            ForEach(Array(model.conversation.mailAccounts.enumerated()), id: \.element.id) { index, account in
                                HStack(spacing: 8) {
                                    Circle().fill(account.authorized ? .ok : .warning).frame(width: 6, height: 6)
                                    Text(account.email)
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(account.authorized ? "已连接" : "需要授权")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.sub)
                                }
                                .padding(.vertical, 6)
                                if index < model.conversation.mailAccounts.count - 1 {
                                    CossSeparator()
                                }
                            }
                        }
                    }
                }

                if let error {
                    Text(error).font(.system(size: 12)).foregroundStyle(.dangerFg)
                }

                CossSeparator()

                Button("删除这个频道") { confirmingDelete = true }
                    .buttonStyle(.coss(.destructiveOutline, size: .sm))
                    .confirmationDialog("删除「\(topic.name)」？", isPresented: $confirmingDelete) {
                        Button("删除", role: .destructive) {
                            Task { error = await model.deleteTopic(id: topic.id) }
                        }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("左边就不再有这个频道了。Dou 记下的笔记和记得的事都还在。")
                    }
            }
            .padding(18)
        }
        // Changed elsewhere: take it, unless Max is in the middle of an edit of his own.
        .onChange(of: topic) { old, next in
            guard name == old.name, icon == old.icon, instructions == old.instructions else { return }
            name = next.name
            icon = next.icon
            instructions = next.instructions
        }
        // Edits save themselves a moment after Max stops typing; there is no save button to forget.
        .task(id: [name, icon, instructions]) {
            guard dirty, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            saved = false
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            saving = true
            error = await model.updateTopic(id: topic.id, name: name, icon: icon, instructions: instructions)
            saving = false
            saved = error == nil
        }
        // Closed or switched away within that moment: the edit still lands, outside the view's own task, and if it cannot,
        // the conversation says so rather than losing it quietly.
        .onDisappear {
            guard dirty, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let (model, id, name, icon, instructions) = (model, topic.id, name, icon, instructions)
            Task {
                if let error = await model.updateTopic(id: id, name: name, icon: icon, instructions: instructions) {
                    model.report("「\(name)」的频道设置没保存上：\(error)", topic: id)
                }
            }
        }
    }
}
