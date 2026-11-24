import DouKit
import SwiftUI

/// Whatever was last clicked, under a crisp `coss.com/ui` bar with its title: a scheduled job, topic settings, or a cited note.
struct Inspector: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Bar {
                Button(action: model.back) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.coss(.ghost, size: .icon))
                // Nothing to go back to: gone, but still holding its place so the title stays centred.
                .opacity(model.previous == nil ? 0 : 1)
                .disabled(model.previous == nil)
                .help("返回")
                Spacer()
                Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.ink).lineLimit(1)
                    .contentTransition(.opacity)
                Spacer()
                Button { model.showsInspector = false } label: {
                    Image(systemName: "xmark").font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.coss(.ghost, size: .icon))
                .help("关闭")
            }
            CossSeparator()
            content
                .frame(maxHeight: .infinity, alignment: .top)
                .id(model.focus)
                .transition(.opacity)
        }
        .background(.surface)
        .motion(.swap, value: model.focus)
    }

    private var title: String {
        switch model.focus {
        case .note(let path, _): (path as NSString).lastPathComponent
        case .job: "定时任务"
        case .topic(let id):
            model.conversation.topics.first(where: { $0.id == id }).map { "\($0.name) 频道设置" } ?? "频道设置"
        case nil: ""
        }
    }

    @ViewBuilder private var content: some View {
        switch model.focus {
        case .note(let path, let line):
            NoteInspector(path: path, line: line).id(model.inspection)
        case .job(let key):
            if let job = model.conversation.schedule?.jobs.first(where: { $0.id == key }) {
                JobInspector(job: job, sends: model.conversation.schedule?.sends ?? false)
            } else {
                CossEmpty(title: "这个定时任务已经没有了", icon: "clock.badge.questionmark")
            }
        case .topic(let id):
            if let topic = model.conversation.topics.first(where: { $0.id == id }) {
                TopicInspector(topic: topic).id(topic.id)
            } else {
                CossEmpty(title: "这个频道已经删掉了", icon: "folder.badge.questionmark")
            }
        case nil:
            CossEmpty(
                title: "没有选中的内容",
                icon: "sidebar.trailing",
                description: "点定时任务、频道设置、回答下的出处或改动的查看，在这里看。"
            )
        }
    }
}
