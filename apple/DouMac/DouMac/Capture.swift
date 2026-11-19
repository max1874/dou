import AppKit
import SwiftUI

/// Development screenshots on a Mac someone is working on. `DOU_CAPTURE=1` puts the window just above the desktop picture,
/// under every other window, and orders it in without activating Dou, so `screencapture -l` takes it while focus stays put.
/// `DOU_APPEARANCE=dark|light` sets this app's appearance only, never the system's. Compiled into Debug builds only.
enum Capture {
    #if DEBUG
    static let environment = ProcessInfo.processInfo.environment
    static let isOn = environment["DOU_CAPTURE"] == "1"
    #endif

    static func configure() {
        #if DEBUG
        if let appearance = environment["DOU_APPEARANCE"] {
            NSApplication.shared.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        #endif
    }
}

extension View {
    func capture() -> some View {
        #if DEBUG
        background { if Capture.isOn { CaptureWindow() } }
        #else
        self
        #endif
    }
}

#if DEBUG
private struct CaptureWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Hook() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Hook: NSView {
        override func viewDidMoveToWindow() {
            guard let window else { return }
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
            window.setFrame(NSRect(x: 60, y: 60, width: 1280, height: 820), display: true)
            window.orderFront(nil)
        }
    }
}
#endif
