import DouKit
import SwiftUI

/// A scheduled job as Grok's Routine panel shows one: switch it on or off, delete it, try it now, and see what it sends,
/// when, and when it ran. Its text and time change by asking Dou, so the fields only show them.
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
                    Text("启用")
                    Spacer()
                    Button("删除") { confirmsDelete = true }.buttonStyle(.pill)
                    Button("试跑") { act(.run) }.buttonStyle(.primaryPill)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").font(.system(size: 12)).foregroundStyle(.red)
                }
                Field(label: job.sends ? "到点发出" : "到点去做") { Text(job.text) }
                Field(label: "怎么做") { Text(job.sends ? "发：原样发到飞书" : "做：交给 Dou 去做，回答发到飞书") }
                Field(label: "什么时候") {
                    HStack(spacing: 4) {
                        Image(systemName: "clock").font(.system(size: 9))
                        Text(job.when)
                    }
                    Text(job.paused ? "已暂停，不会到" : job.next.map { "下次：" + $0.spelledWithWeekday } ?? "不会再到")
                        .font(.system(size: 12))
                        .foregroundStyle(.sub)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("执行记录").font(.system(size: 12)).foregroundStyle(.sub)
                    if job.runs.isEmpty {
                        Text("还没跑过").font(.system(size: 12.5)).foregroundStyle(.faint)
                    }
                    ForEach(job.runs.reversed(), id: \.self) { run in
                        HStack(spacing: 8) {
                            Circle().fill(.ok).frame(width: 7, height: 7)
                            Text(run.line)
                        }
                        .font(.system(size: 12.5))
                    }
                }
                Button("写在 ~/AI/\(scheduleNote) 第 \(job.line) 行") { model.inspect(.note(path: scheduleNote, line: job.line)) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.sub)
                Text("内容和时间跟 Dou 说一声就能改。" + (sends ? "" : "这个 Dou 的飞书没开，到点不会发出。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.faint)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 20)
        }
        .confirmationDialog("删除这个定时任务？", isPresented: $confirmsDelete) {
            Button("删除", role: .destructive) { act(.delete) }
        } message: {
            Text("「\(job.text)」会从 \(scheduleNote) 里删掉，不再提醒。")
        }
        .id(job.id)
    }

    private func act(_ action: JobAction) {
        Task { error = await model.act(on: job, action) }
    }
}

/// A labelled box holding one of the job's settings.
private struct Field<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 12)).foregroundStyle(.sub)
            VStack(alignment: .leading, spacing: 0) { content }
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.field, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.line))
        }
    }
}
