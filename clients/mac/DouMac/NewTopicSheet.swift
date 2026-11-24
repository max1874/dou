import DouKit
import SwiftUI

/// Modal dialog to add a persistent Topic, styled with `coss.com/ui`.
struct NewTopicSheet: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    /// Starts on an icon no other 频道 has, so a new face is told apart without Max choosing one.
    @State private var icon = ""
    @State private var instructions = ""
    @FocusState private var naming: Bool
    @State private var submitting = false
    @State private var error: String?

    private var canCreate: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !submitting }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                TopicBadge(icon: icon, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("新建频道").font(.system(size: 15, weight: .semibold))
                    Text("把一类事放在一起说，比如邮件。还是同一个 Dou。").font(.system(size: 12)).foregroundStyle(.sub)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("名称").font(.system(size: 12, weight: .medium)).foregroundStyle(.sub)
                TextField("例如：邮件、投资、健康", text: $name)
                    .textFieldStyle(.plain)
                    .focused($naming)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .cossInputChrome(radius: 8)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("图标").font(.system(size: 12, weight: .medium)).foregroundStyle(.sub)
                HStack(spacing: 8) {
                    ForEach(topicIconChoices, id: \.self) { symbol in
                        let selected = icon == symbol
                        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                        Button { icon = symbol } label: {
                            Image(systemName: symbol)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(selected ? .onInk : .sub)
                                .frame(width: 32, height: 32)
                                .background(selected ? .ink : .card, in: shape)
                                .overlay(shape.strokeBorder(selected ? .ink : .inputLine, lineWidth: 0.75))
                                .motion(.press, value: selected)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Dou 在这里要注意什么（可不填）").font(.system(size: 12, weight: .medium)).foregroundStyle(.sub)
                TextEditor(text: $instructions)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .frame(height: 84)
                    .padding(8)
                    .cossInputChrome(radius: 9)
            }

            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(.dangerFg)
            }

            CossSeparator()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.coss(.outline, size: .sm))
                    .keyboardShortcut(.cancelAction)
                Button("创建") { create() }
                    .buttonStyle(.coss(.primary, size: .sm))
                    .disabled(!canCreate)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 420)
        .background(.surface)
        .foregroundStyle(.ink)
        .onAppear {
            let taken = Set(model.conversation.topics.map(\.icon))
            icon = topicIconChoices.first { !taken.contains($0) } ?? "folder"
            naming = true
        }
    }

    private func create() {
        submitting = true
        error = nil
        Task {
            if let message = await model.createTopic(name: name, icon: icon, instructions: instructions) {
                error = message
                submitting = false
            } else {
                dismiss()
            }
        }
    }
}
