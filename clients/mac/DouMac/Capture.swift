import AppKit
import DouKit
import SwiftUI

/// Development screenshots on a Mac someone is working on, compiled into Debug builds only. `DOU_CAPTURE=1` keeps Dou out of
/// the Dock and its window transparent, below every other window and as far off-screen as macOS allows, so nothing shows and
/// focus stays put. Once the conversation and schedule are in, it makes the window opaque and prints `ready <window number>`
/// for `screencapture -l` to take. The window server takes the picture because `cacheDisplay` draws SwiftUI's
/// shapes with stray edges and leaves out freshly inserted rows.
/// - `DOU_CAPTURE=stay` never makes the window opaque, for driving the app through accessibility meanwhile.
/// - `DOU_CAPTURE_JOB=<text>` first opens the scheduled job whose text contains it in the inspector.
/// - `DOU_CAPTURE_NOTE=<path>:<line>` opens that note at that line instead.
/// - `DOU_CAPTURE_SEARCH=<text>` types it into the sidebar's search.
/// - `DOU_CAPTURE_PAIR=1` opens the 连接手机 window and takes that instead.
/// - `DOU_CAPTURE_STEPS=<n>` waits for the task in the conversation to have taken n steps (send it with curl).
/// - `DOU_APPEARANCE=dark|light` sets this app's appearance only, never the system's.
enum Capture {
    #if DEBUG
    static let environment = ProcessInfo.processInfo.environment
    static let mode = environment["DOU_CAPTURE"]
    #endif

    static func configure() {
        #if DEBUG
        if let appearance = environment["DOU_APPEARANCE"] {
            NSApplication.shared.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        if mode != nil { NSApplication.shared.setActivationPolicy(.accessory) }
        #endif
    }
}

/// The windows a capture can take.
enum CaptureWindow { case main, pair }

extension View {
    func capture(_ window: CaptureWindow) -> some View {
        #if DEBUG
        modifier(CaptureModifier(kind: window))
        #else
        self
        #endif
    }
}

#if DEBUG
private struct CaptureModifier: ViewModifier {
    let kind: CaptureWindow
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var window: NSWindow?

    func body(content: Content) -> some View {
        if Capture.mode != nil {
            content
                .background(WindowReader(window: $window))
                .task(id: window) { if let window { await prepare(window) } }
        } else {
            content
        }
    }

    private func prepare(_ window: NSWindow) async {
        let environment = Capture.environment
        // Placed below and right of every screen; macOS keeps a corner on one. The main window takes its size in mockup v2.
        let size = kind == .main ? NSSize(width: 1428, height: 848) : window.frame.size
        window.setFrame(NSRect(origin: NSPoint(x: 20000, y: -20000), size: size), display: true)
        if kind == .main {
            await until { model.conversation.connection == .online && model.conversation.schedule != nil }
            if environment["DOU_CAPTURE_PAIR"] != nil { return openWindow(id: "pair") }
            if let section = environment["DOU_CAPTURE_SECTION"] {
                switch section {
                case "dou": model.select(.dou)
                case "history": model.select(.history)
                case "schedule": model.select(.schedule)
                case "plugins": model.select(.plugins)
                default: model.select(.topic(section))
                }
            }
            if environment["DOU_CAPTURE_TOPIC_INSPECTOR"] != nil, let topicId = model.activeTopicId {
                model.inspect(.topic(topicId))
            }
            if let text = environment["DOU_CAPTURE_JOB"], let job = model.conversation.schedule?.jobs.first(where: { $0.text.contains(text) }) {
                model.inspect(.job(job.id))
            }
            if let note = environment["DOU_CAPTURE_NOTE"]?.split(separator: ":") {
                model.inspect(.note(path: String(note[0]), line: note.count > 1 ? Int(note[1]) : nil))
            }
            model.search = environment["DOU_CAPTURE_SEARCH"] ?? ""
        }
        if let steps = environment["DOU_CAPTURE_STEPS"].flatMap(Int.init), kind == .main {
            await until { (model.conversation.current?.steps.count ?? 0) >= steps }
        } else {
            try? await Task.sleep(for: .seconds(1.5))
        }
        guard Capture.mode != "stay" else { return }
        window.alphaValue = 1
        try? await Task.sleep(for: .milliseconds(100))
        print("ready \(window.windowNumber)")
        fflush(stdout)
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(50)) }
    }
}

private struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView { Hook(found: { window = $0 }) }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Hook: NSView {
        let found: (NSWindow) -> Void
        init(found: @escaping (NSWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            guard let window else { return }
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
            DispatchQueue.main.async { self.found(window) }
        }
    }
}
#endif
