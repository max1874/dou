import DouKit
import SwiftUI

/// Whatever was last clicked: a note at a line, a task, or a scheduled job.
struct Inspector: View {
    @Environment(Model.self) private var model

    var body: some View {
        switch model.focus {
        case .note(let path, let line):
            NoteInspector(path: path, line: line).id(model.inspection)
        case .task(let id):
            if let item = model.conversation.items.first(where: { $0.id == id }) {
                TaskInspector(item: item)
            } else {
                ContentUnavailableView("这个任务不在对话里了", systemImage: "bubble.left.and.exclamationmark.bubble.right")
            }
        case .job(let key):
            if let job = model.schedule?.jobs.first(where: { $0.id == key }) {
                JobInspector(job: job, sends: model.schedule?.sends ?? false)
            } else {
                ContentUnavailableView("这个定时任务已经没有了", systemImage: "clock.badge.questionmark")
            }
        case nil:
            ContentUnavailableView("没有选中的内容", systemImage: "sidebar.trailing",
                                   description: Text("点回答下的引用、改动的查看，或侧栏里的任务和定时任务，在这里看详情。"))
        }
    }
}
