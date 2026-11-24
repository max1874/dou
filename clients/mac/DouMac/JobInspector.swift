import DouKit
import SwiftUI

/// Clean flat job inspector: hairline-separated metadata sections and crisp action buttons, no nested frames.
struct JobInspector: View {
    @Environment(Model.self) private var model
    let job: Schedule.Job
    let sends: Bool
    @State private var error: String?
    @State private var confirmsDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Toggle("启用", isOn: Binding(get: { !job.paused }, set: { act($0 ? .resume : .pause) }))
                        .toggleStyle(.switch)
                        .tint(.ok)
                        .labelsHidden()
                    Text(job.paused ? "已暂停" : "已启用")
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Button("删除") { confirmsDelete = true }
                        .buttonStyle(.coss(.destructiveOutline, size: .sm))
                    Button("试跑") { act(.run) }
                        .buttonStyle(.coss(.primary, size: .sm))
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.dangerFg)
                }

                CossSeparator()

                detailBlock(label: job.sends ? "到点发出" : "到点去做") {
                    Text(job.text).font(.system(size: 13)).lineSpacing(3.5)
                }
                CossSeparator()
                detailBlock(label: "怎么做") {
                    Text(job.sends ? "发：原样发到飞书" : "做：交给 Dou 去做，回答发到飞书")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.sub)
                }
                CossSeparator()
                detailBlock(label: "什么时候") {
                    HStack(spacing: 5) {
                        Image(systemName: "clock").font(.system(size: 10)).foregroundStyle(.sub)
                        Text(job.when).font(.system(size: 13, weight: .medium))
                    }
                    Text(job.paused ? "已暂停，不会到" : job.next.map { "下次：" + $0.spelledWithWeekday } ?? "不会再到")
                        .font(.system(size: 12))
                        .foregroundStyle(.sub)
                        .padding(.top, 2)
                }
                CossSeparator()

                VStack(alignment: .leading, spacing: 8) {
                    Text("执行记录").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.sub)
                    if job.runs.isEmpty {
                        Text("还没跑过").font(.system(size: 12.5)).foregroundStyle(.faint)
                    } else {
                        ForEach(job.runs.reversed(), id: \.self) { run in
                            HStack(spacing: 8) {
                                Circle().fill(.ok).frame(width: 6, height: 6)
                                Text(run.line).monospacedDigit()
                            }
                            .font(.system(size: 12))
                        }
                    }
                }

                CossSeparator()

                Button {
                    model.inspect(.note(path: scheduleNote, line: job.line))
                } label: {
                    Text("~/AI/\(scheduleNote):\(job.line)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.sub)
                }
                .buttonStyle(.plain)

                Text("内容和时间跟 Dou 说一声就能改。" + (sends ? "" : "这个 Dou 的飞书没开，到点不会发出。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.faint)
            }
            .padding(18)
        }
        .confirmationDialog("删除这个定时任务？", isPresented: $confirmsDelete) {
            Button("删除", role: .destructive) { act(.delete) }
        } message: {
            Text("「\(job.text)」会从 \(scheduleNote) 里删掉，不再提醒。")
        }
        .id(job.id)
    }

    @ViewBuilder
    private func detailBlock<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.sub)
            content().textSelection(.enabled)
        }
    }

    private func act(_ action: JobAction) {
        Task { error = await model.act(on: job, action) }
    }
}
