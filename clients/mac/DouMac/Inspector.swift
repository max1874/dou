import DouKit
import SwiftUI

/// Whatever was last clicked, under its name: a scheduled job, a 频道's settings, or a note open at the line an answer drew on.
struct Inspector: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Bar {
                if model.previous != nil {
                    Button(action: model.back) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.coss(.ghost, size: .icon))
                    .padding(.leading, -8)
                    .help("返回")
                    .transition(.opacity)
                }
                Text(title).douFont(14, weight: .semibold).lineLimit(1).contentTransition(.opacity)
                if let detail {
                    Text(detail).douFont(12.5).foregroundStyle(.faint).lineLimit(1).truncationMode(.head)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 8)
                Button { model.showsInspector = false } label: {
                    Image(systemName: "xmark").font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.coss(.ghost, size: .icon))
                .help("关闭")
                .padding(.trailing, -8)
            }
            content
                .frame(maxHeight: .infinity, alignment: .top)
                .id(model.focus)
                .transition(.opacity)
        }
        .background(.sidePanel)
        .motion(.swap, value: model.focus)
        .motion(.swap, value: model.previous == nil)
    }

    /// The folder a note is in, beside its name.
    private var detail: String? {
        guard case .note(let path, _) = model.focus else { return nil }
        let folder = (path as NSString).deletingLastPathComponent
        return folder.isEmpty ? nil : folder
    }

    private var title: String {
        switch model.focus {
        case .note(let path, _): ((path as NSString).lastPathComponent as NSString).deletingPathExtension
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
