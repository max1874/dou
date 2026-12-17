#if os(iOS)
import AVFoundation
import Foundation
import Observation
import UIKit

@Observable @MainActor
final class VoiceRecorder {
    enum Mode { case send, edit, cancel }

    /// The finger is on the button. Starting is asynchronous, so a press can lift before recording begins.
    private(set) var held = false
    /// A tap on the mic records with the finger off, until the clip is sent, kept for editing or dropped.
    private(set) var handsFree = false
    private(set) var recording = false
    private(set) var transcribing = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var mode: Mode = .send
    /// How far a held finger has gone from where it pressed, along the one axis it went furthest: left or up, never both.
    private(set) var drag: CGSize = .zero
    /// The loudness of the last moments, 0 to 1, oldest first.
    private(set) var levels: [CGFloat] = []
    var error: String?

    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var startedAt: Date?
    private var pressedAt: Date?
    private var tick: Task<Void, Never>?

    func press() {
        guard !held, !handsFree, !transcribing else { return }
        held = true
        pressedAt = .now
        mode = .send
        drag = .zero
        error = nil
        Task { await start() }
    }

    /// The finger lifted: the clip to send or edit, or nil when there is none. A lift that `locks` and comes this soon was a
    /// tap, and recording goes on without the finger.
    func release(locks: Bool = false) -> (data: Data, mode: Mode)? {
        guard held else { return nil }
        held = false
        if locks, mode == .send, let pressedAt, Date.now.timeIntervalSince(pressedAt) < 0.3 {
            handsFree = true
            return nil
        }
        return finish()
    }

    /// Ends a hands-free recording as `chosen`: the clip to send or edit, or nil.
    func stop(_ chosen: Mode) -> (data: Data, mode: Mode)? {
        guard handsFree else { return nil }
        mode = chosen
        return finish()
    }

    private func start() async {
        guard await requestPermission() else {
            (held, handsFree) = (false, false)
            error = "请在系统设置里允许 Dou 使用麦克风。"
            return
        }
        // Lifted while the permission prompt or the hop to this task was pending, or pressed again meanwhile.
        guard held || handsFree, recorder == nil else { return }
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
            rec.isMeteringEnabled = true
            guard rec.record() else { throw NSError(domain: "DouVoice", code: 1) }
            recorder = rec
            fileURL = url
            startedAt = .now
            elapsed = 0
            levels = []
            recording = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            tick?.cancel()
            tick = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard let self, let startedAt = self.startedAt, let recorder = self.recorder else { return }
                    self.elapsed = Date.now.timeIntervalSince(startedAt)
                    recorder.updateMeters()
                    // A room's hum stays under -45 dB; speech close to the phone reaches about -10.
                    let level = CGFloat(max(0, min(1, (recorder.averagePower(forChannel: 0) + 45) / 35)))
                    self.levels = Array((self.levels + [level]).suffix(64))
                }
            }
        } catch {
            (held, handsFree) = (false, false)
            self.error = "没能开始录音，请再试一次。"
        }
    }

    /// Left past `cancelDistance` drops the clip, up past `editDistance` keeps its words in the field.
    static let cancelDistance: CGFloat = 150
    static let editDistance: CGFloat = 110

    func update(translation: CGSize) {
        guard held, recording else { return }
        let (left, up) = (max(0, -translation.width), max(0, -translation.height))
        drag = left > up ? CGSize(width: -left, height: 0) : CGSize(width: 0, height: -up)
        let next: Mode = left > up ? (left >= Self.cancelDistance ? .cancel : .send) : (up >= Self.editDistance ? .edit : .send)
        if next != mode {
            mode = next
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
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
        handsFree = false
        startedAt = nil
        levels = []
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
