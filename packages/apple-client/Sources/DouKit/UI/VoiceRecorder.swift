#if os(iOS)
import AVFoundation
import Foundation
import Observation
import UIKit

@Observable @MainActor
final class VoiceRecorder {
    enum Mode { case send, edit, cancel }

    /// The finger is on the button. Starting is asynchronous, so a press can lift before recording begins.
    private var held = false
    private(set) var recording = false
    private(set) var transcribing = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var mode: Mode = .send
    var error: String?

    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var startedAt: Date?
    private var tick: Task<Void, Never>?

    func press() {
        guard !held, !transcribing else { return }
        held = true
        error = nil
        Task { await start() }
    }

    /// The finger lifted: the clip to send or edit, or nil when there is none.
    func release() -> (data: Data, mode: Mode)? {
        guard held else { return nil }
        held = false
        return finish()
    }

    private func start() async {
        guard await requestPermission() else {
            held = false
            error = "请在系统设置里允许 Dou 使用麦克风。"
            return
        }
        // Lifted while the permission prompt or the hop to this task was pending, or pressed again meanwhile.
        guard held, recorder == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            // Doubao takes 16-bit PCM, not AAC; a minute is about 1.9 MB.
            let url = FileManager.default.temporaryDirectory.appending(path: "dou-voice-\(UUID().uuidString).wav")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ]
            let rec = try AVAudioRecorder(url: url, settings: settings)
            guard rec.record() else { throw NSError(domain: "DouVoice", code: 1) }
            recorder = rec
            fileURL = url
            startedAt = .now
            elapsed = 0
            mode = .send
            recording = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            tick?.cancel()
            tick = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                    guard let self, let startedAt = self.startedAt, self.recording else { return }
                    self.elapsed = Date.now.timeIntervalSince(startedAt)
                }
            }
        } catch {
            held = false
            self.error = "没能开始录音，请再试一次。"
        }
    }

    func update(translation: CGSize) {
        guard recording else { return }
        let next: Mode
        if translation.width < -60 {
            next = .cancel
        } else if translation.height < -48 {
            next = .edit
        } else {
            next = .send
        }
        if next != mode {
            mode = next
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func finish() -> (data: Data, mode: Mode)? {
        tick?.cancel()
        tick = nil
        let duration = startedAt.map { Date.now.timeIntervalSince($0) } ?? 0
        let chosen = mode
        recorder?.stop()
        recorder = nil
        recording = false
        startedAt = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        defer {
            if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
            fileURL = nil
        }
        guard chosen != .cancel, duration >= 0.35, let fileURL, let data = try? Data(contentsOf: fileURL), !data.isEmpty else {
            return nil
        }
        return (data, chosen)
    }

    func setTranscribing(_ value: Bool) {
        transcribing = value
    }

    var clockText: String {
        let total = max(0, Int(elapsed))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func requestPermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: true
        case .denied: false
        case .undetermined: await AVAudioApplication.requestRecordPermission()
        @unknown default: false
        }
    }
}
#endif
