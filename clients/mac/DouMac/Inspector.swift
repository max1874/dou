import DouKit
import SwiftUI

/// Whatever was last clicked, under a bar with its title: a scheduled job, or a note at a line.
struct Inspector: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Bar {
                Button(action: model.back) { Label("返回", systemImage: "chevron.left") }
                    .disabled(model.previous == nil)
                Spacer()
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.ink).lineLimit(1)
                Spacer()
                Button { model.showsInspector = false } label: { Label("隐藏检查器", systemImage: "chevron.right.2") }
            }
            .buttonStyle(.plain)
            .labelStyle(.iconOnly)
            .font(.system(size: 9))
            .foregroundStyle(.faint)
            content.frame(maxHeight: .infinity, alignment: .top)
        }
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
                ContentUnavailableView("这个定时任务已经没有了", systemImage: "clock.badge.questionmark")
            }
        case .topic(let id):
            if let topic = model.conversation.topics.first(where: { $0.id == id }) {
                TopicInspector(topic: topic).id(topic.id)
            } else {
                ContentUnavailableView("这个 Topic 已经没有了", systemImage: "folder.badge.questionmark")
            }
        case nil:
            ContentUnavailableView("没有选中的内容", systemImage: "sidebar.trailing",
                                   description: Text("点定时任务、频道设置、回答下的引用或改动的查看，在这里看。"))
        }
    }
}
