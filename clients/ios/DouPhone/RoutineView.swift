import DouKit
import SwiftUI

/// One scheduled job as a sheet, after Grok Bot's Routine: on or off, a test run, what it sends and when, what happened, and
/// where it is written. It follows `conversation.schedule`, so it shows each action's result and closes once the job is gone.
struct RoutineView: View {
    let key: String
    @Environment(Conversation.self) private var conversation
    @Environment(\.dismiss) private var dismiss
    /// The switch's position while a pause or resume is on its way, until the schedule says so.
    @State private var enabling: Bool?
    /// A switch on its way: the next one waits for it, so the last one Max made is the one that lands.
    @State private var switching = false
    @State private var trial: Trial?
    private enum Trial { case running, sent }
    @State private var deleting = false
    @State private var error: String?

    private var job: Schedule.Job? { conversation.schedule?.jobs.first { $0.key == key } }

    var body: some View {
        ScrollView {
            if let job { content(job) }
        }
        .navigationTitle("定时任务")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { CloseItem() }
        .navigationDestination(for: NoteReference.self) { NoteView(reference: $0) }
        .onChange(of: job?.paused) { enabling = nil }
        .onChange(of: job == nil) { _, gone in if gone { dismiss() } }
    }

    private func content(_ job: Schedule.Job) -> some View {
        let on = enabling ?? !job.paused
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Toggle(on ? "已启用" : "已暂停", isOn: Binding(get: { on }, set: { on in
                    guard !switching else { return }
                    enabling = on
                    switching = true
                    act(on ? .resume : .pause) { switching = false }
                }))
                .labelsHidden()
                .tint(Color.ok)
                Text(on ? "已启用" : "已暂停").font(.dou(13)).contentTransition(.opacity).motion(.swap, value: on)
                Spacer()
                Button("删除") { deleting = true }.buttonStyle(.pill)
                Button { run() } label: {
                    Text(trial == .running ? "正在试跑" : trial == .sent ? "已试跑" : "试跑")
                        .contentTransition(.opacity)
                        // As wide as the longest word, so the buttons beside it stay put.
                        .frame(minWidth: 50)
                }
                .buttonStyle(.primaryPill)
                .disabled(!(conversation.schedule?.sends ?? false) || trial != nil)
                .motion(.swap, value: trial)
            }
            .rehearsal("启用") { enabling = job.paused; act(job.paused ? .resume : .pause) }
            .rehearsal("删除") { deleting = true }
            .rehearsal("确认删除") { act(.delete) }
            .rehearsal("试跑") { run() }
            .confirmationDialog("删除这条定时任务？", isPresented: $deleting, titleVisibility: .visible) {
                Button("删除", role: .destructive) { act(.delete) }
            } message: {
                Text("删掉「\(job.title)」后，到点不再执行。")
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").font(.dou(12)).foregroundStyle(.red)
            }
            Field(job.action == "做" ? "到点交给 Dou 做（回答发到飞书）" : "到点提醒你（发到飞书）") {
                if let name = job.name { Text(name).fontWeight(.semibold) }
                Text(job.text)
            }
            Field("什么时候") {
                Text("\(Text(Image(systemName: "clock")).font(.dou(11))) \(job.when)")
                if let next = job.paused ? "已暂停" : job.next.map({ "下次：\($0.scheduledDateAndTime)" }) {
                    Text(next).font(.dou(12)).foregroundStyle(Color.sub).contentTransition(.opacity)
                }
            }
            .motion(.swap, value: job.paused)
            VStack(alignment: .leading, spacing: 7) {
                Text("执行记录").font(.dou(12)).foregroundStyle(Color.sub)
                if job.runs.isEmpty {
                    Text("还没跑过").font(.dou(12.5)).foregroundStyle(Color.faint)
                }
                ForEach(job.runs.reversed(), id: \.self) { run in
                    HStack(spacing: 8) {
                        Circle().fill(Color.ok).frame(width: 7, height: 7)
                        Text(run.label)
                    }
                    .font(.dou(12.5))
                }
            }
            NavigationLink(value: NoteReference(path: "定时任务.md", line: job.line)) {
                Text("在笔记里看 · 定时任务 · 第 \(job.line) 行").font(.dou(12)).foregroundStyle(Color.sub)
            }
            Text("内容和时间跟 Dou 说一声就能改。").font(.dou(12)).foregroundStyle(Color.faint)
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }

    /// A test run lands in Feishu, not on this screen, so the button says it went; it needs Feishu on.
    private func run() {
        guard let job else { return }
        trial = .running
        error = nil
        Task {
            do {
                try await conversation.act(on: job, .run)
                // Says it went for a moment, then can run again.
                trial = .sent
                try? await Task.sleep(for: .seconds(3))
                trial = nil
            } catch {
                self.error = error.localizedDescription
                trial = nil
            }
        }
    }

    /// The result arrives as a schedule event; only a refusal is shown here.
    private func act(_ action: JobAction, then done: @escaping () -> Void = {}) {
        guard let job else { return }
        error = nil
        Task {
            do {
                try await conversation.act(on: job, action)
            } catch {
                self.error = error.localizedDescription
                enabling = nil
            }
            done()
        }
    }
}

/// A labelled, read-only field of the routine.
private struct Field<Content: View>: View {
    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.dou(12)).foregroundStyle(Color.sub)
            VStack(alignment: .leading, spacing: 2) { content }
                .font(.dou(13))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.field, in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line) }
                .textSelection(.enabled)
        }
    }
}
