import AppKit
import DouKit
import Observation
import OSLog
import Sparkle

/// Keeps the installed Mac app current through Sparkle (`SUFeedURL`, `SUPublicEDKey` in Info.plist).
/// Automatic updates wait until Dou has no active running or queued tasks before replacing and relaunching the app.
@MainActor
final class Updater: NSObject, SPUUpdaterDelegate {
    static let shared = Updater()
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.max1874.dou.mac", category: "updater")

    weak var model: Model?
    private var started = false
    private var pendingInstall: (() -> Void)?
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil
    )

    static var versionText: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    func start(with model: Model) {
        self.model = model
        guard !started else { return }
        #if DEBUG
        if Capture.mode != nil { return }
        #endif
        started = true
        controller.startUpdater()
    }

    func checkForUpdates() {
        if !started {
            started = true
            controller.startUpdater()
        }
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    nonisolated func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock: @escaping () -> Void
    ) -> Bool {
        let version = item.displayVersionString
        // Sparkle invokes delegate methods and expects immediateInstallationBlock on the main thread.
        nonisolated(unsafe) let install = immediateInstallationBlock
        MainActor.assumeIsolated {
            Self.log.notice("Update \(version, privacy: .public) downloaded; installing when idle")
            pendingInstall = install
            installWhenIdle()
        }
        return true
    }

    private func installWhenIdle() {
        guard let install = pendingInstall else { return }
        guard let conversation = model?.conversation else {
            pendingInstall = nil
            install()
            return
        }
        let busy = withObservationTracking {
            conversation.items.contains { $0.isActive && $0.asking == nil }
        } onChange: { [weak self] in
            Task { @MainActor in self?.installWhenIdle() }
        }
        guard !busy else { return }
        pendingInstall = nil
        install()
    }
}
