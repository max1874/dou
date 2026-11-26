import DouKit
import SwiftUI

/// Clean flat job inspector: hairline-separated metadata sections and crisp action buttons, no nested frames.
struct JobInspector: View {
    @Environment(Model.self) private var model
    let job: Schedule.Job
    let sends: Bool
    @State private var error: String?
    @State private var confirmsDelete = false
    /// 试跑 in flight, then done: a run lands in Feishu, not on this screen, so the button says it went.
    @State private var trial: Trial?
    private enum Trial { case running, sent }
    /// What Max just switched to, shown at once until the schedule confirms it.
    @State private var paused: Bool?
    /// A switch on its way: the next one waits for it, so the last one Max made is the one that lands.
    @State private var switching = false

    private var isPaused: Bool { paused ?? job.paused }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Toggle("启用", isOn: Binding(get: { !isPaused }, set: { on in
                        guard !switching else { return }
                        withMotion(.swap) { paused = !on }
                        switching = true
                        Task {
                            error = await model.act(on: job, on ? .resume : .pause)
                            if error != nil { withMotion(.swap) { paused = nil } }
                            switching = false
                        }
                    }))
                        .toggleStyle(.switch)
                        .tint(.ok)
                        .labelsHidden()
                    Text(isPaused ? "已暂停" : "已启用")
                        .font(.system(size: 13, weight: .medium))
                        .contentTransition(.opacity)
                    Spacer()
                    Button("删除") { confirmsDelete = true }
                        .buttonStyle(.coss(.destructiveOutline, size: .sm))
                    Button(trial == .sent ? "已试跑" : trial == .running ? "正在试跑" : "试跑") {
                        trial = .running
                        Task {
                            error = await model.act(on: job, .run)
                            // Says it went for a moment, then can run again.
                            trial = error == nil ? .sent : nil
                            try? await Task.sleep(for: .seconds(3))
                            trial = nil
                        }
                    }
                    .buttonStyle(.coss(.primary, size: .sm))
                    .disabled(!sends || trial != nil)
                    .motion(.swap, value: trial)
                    .help(sends ? "现在就跑一次，结果发到飞书" : "定时提醒经飞书发出，主 Mac 上的 Dou 连上飞书就能试跑")
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.dangerFg)
                }

                CossSeparator()

                detailBlock(label: job.sends ? "到点提醒你（发到飞书）" : "到点交给 Dou 做（回答发到飞书）") {
                    if let name = job.name { Text(name).font(.system(size: 13, weight: .semibold)) }
                    Text(job.text).font(.system(size: 13)).lineSpacing(3.5)
                }
                CossSeparator()
                detailBlock(label: "什么时候") {
                    HStack(spacing: 5) {
                        Image(systemName: "clock").font(.system(size: 10)).foregroundStyle(.sub)
                        Text(job.when).font(.system(size: 13, weight: .medium))
                    }
                    Text(isPaused ? "已暂停，不会到" : job.next.map { "下次：" + $0.spelledWithWeekday } ?? "不会再到")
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
                    Text("在笔记里看 · \((scheduleNote as NSString).deletingPathExtension) · 第 \(job.line) 行")
                        .font(.system(size: 12))
                        .foregroundStyle(.sub)
                }
                .buttonStyle(.plain)

                Text("内容和时间跟 Dou 说一声就能改。" + (sends ? "" : "定时提醒经飞书发出，主 Mac 上的 Dou 连上飞书就能发。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.faint)
            }
            .padding(18)
        }
        .confirmationDialog("删除这个定时任务？", isPresented: $confirmsDelete) {
            Button("删除", role: .destructive) { act(.delete) }
        } message: {
            Text("删掉「\(job.title)」后，到点不再执行。")
        }
        .onChange(of: job.paused) { paused = nil }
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
