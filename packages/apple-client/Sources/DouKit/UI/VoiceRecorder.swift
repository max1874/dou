#if os(iOS)
import AVFoundation
import Foundation
import Observation
import SwiftUI
import UIKit

@Observable @MainActor
final class VoiceRecorder {
    enum Mode { case send, edit, cancel }

    /// The finger is on the mic or the field. Starting is asynchronous, so a press can lift before recording begins.
    private(set) var held = false
    /// A tap on the mic records with the finger off, until ✕, ■ or ↑ ends it.
    private(set) var handsFree = false
    private(set) var recording = false
    private(set) var transcribing = false
    private(set) var elapsed: TimeInterval = 0
    /// What lifting the finger does: the target it is over.
    private(set) var mode: Mode = .send
    /// Loudness, 0 to 1, one value per bar of the waveform, oldest first.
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

    func select(_ next: Mode) {
        guard held, recording, next != mode else { return }
        mode = next
        UISelectionFeedbackGenerator().selectionChanged()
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
                var loudest: CGFloat = 0
                for step in 1... {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled, let self, let startedAt = self.startedAt, let recorder = self.recorder else { return }
                    self.elapsed = Date.now.timeIntervalSince(startedAt)
                    recorder.updateMeters()
                    // A quiet room sits near -50 dB and speech near -10 dB; the square keeps the room's hum at the floor.
                    let level = CGFloat(max(0, min(1, (recorder.averagePower(forChannel: 0) + 50) / 40)))
                    loudest = max(loudest, level * level)
                    // A bar every 150 ms, as Muse's waveform moves.
                    if step % 3 == 0 {
                        self.levels = Array((self.levels + [loudest]).suffix(Waveform.capacity))
                        loudest = 0
                    }
                }
            }
        } catch {
            (held, handsFree) = (false, false)
            self.error = "没能开始录音，请再试一次。"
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

/// The last moments of speech as rounded bars, newest at the right, older ones fading out at the left (after Meta Muse:
/// 4 pt bars 8 pt apart, a dot when quiet, in the send button's colour).
struct Waveform: View {
    static let capacity = 48
    let levels: [CGFloat]

    var body: some View {
        Canvas { context, size in
            let pitch: CGFloat = 8, bar: CGFloat = 4, top = size.height
            let shown = levels.suffix(Int(size.width / pitch))
            for (index, level) in shown.reversed().enumerated() {
                let height = bar + level * (top - bar)
                let rect = CGRect(x: size.width - CGFloat(index + 1) * pitch + (pitch - bar) / 2, y: (top - height) / 2,
                                  width: bar, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: bar / 2), with: .foreground)
            }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3)],
                             startPoint: .leading, endPoint: .trailing))
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}
#endif
