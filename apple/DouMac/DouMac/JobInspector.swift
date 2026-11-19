import DouKit
import SwiftUI

/// A scheduled job as `定时任务.md` defines it. Jobs are changed by asking Dou, so this only shows them.
struct JobInspector: View {
    @Environment(Model.self) private var model
    let job: Schedule.Job
    let sends: Bool

    var body: some View {
        Form {
            Section("定时任务") {
                Text(job.text).textSelection(.enabled)
            }
            Section {
                LabeledContent("状态", value: job.paused ? "已暂停" : "启用")
                LabeledContent("什么时候", value: job.when)
                LabeledContent("怎么做", value: job.actionLine)
                LabeledContent("下次", value: job.paused ? "暂停中，不会到" : job.next?.full ?? "不会再到")
                LabeledContent("上次", value: job.fired?.full ?? "还没到过")
            }
            Section {
                LabeledContent("写在") {
                    Button("\(scheduleNote) 第 \(job.line) 行") { model.inspect(.note(path: scheduleNote, line: job.line)) }
                        .buttonStyle(.link)
                }
            } footer: {
                Text(sends ? "要改定时任务，在对话里告诉 Dou。" : "要改定时任务，在对话里告诉 Dou。这个 Dou 的飞书没开，到点不会发出。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
