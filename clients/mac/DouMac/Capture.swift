import AppKit
import DouKit
import SwiftUI

/// Development screenshots on a Mac someone is working on, compiled into Debug builds only. `DOU_CAPTURE=1` keeps Dou out of
/// the Dock and its window transparent, below every other window and as far off-screen as macOS allows, so nothing shows and
/// focus stays put. Once the conversation and schedule are in, it makes the window opaque and prints `ready <window number>`
/// for `screencapture -x -o -l <n>` to take (`-x`: without it every capture plays the shutter sound on that Mac). The window
/// server takes the picture because `cacheDisplay` draws SwiftUI's
/// shapes with stray edges and leaves out freshly inserted rows.
/// - `DOU_CAPTURE=stay` never makes the window opaque, for driving the app through accessibility meanwhile.
/// - `DOU_CAPTURE_JOB=<text>` first opens the scheduled job whose name or text contains it.
/// - `DOU_CAPTURE_NOTE=<path>:<line>` opens that note at that line instead; `DOU_CAPTURE_THREAD=<task>` that task's thread.
/// - `DOU_CAPTURE_REPLY=<item id>[/dou]` answers Max's message of that item (or Dou's answer), as 回复 in its menu does.
/// - `DOU_CAPTURE_AS=primary|secondary` shows the settings rows that Mac would have, over the development service.
/// - `DOU_CAPTURE_SETUP=1` shows first run, whatever this Mac is paired with;
///   `DOU_SHOW=photo` opens the conversation's last picture.
/// - `DOU_CAPTURE_CLICK=<x>,<y>[,2];…` clicks each point (from the window's top left) through the window's own event handling,
///   without the pointer. A trailing 2 makes a double click; `esc` and `return` send those keys, and `key=cmd+shift+t` presses
///   that shortcut, printing `key <shortcut> taken|not taken`.
///   `field=<x>,<y>` clicks a native text field, then `text=<fixture text>` types without using the system pasteboard.
///   `press=<title>` presses that button of an alert, whose own buttons take no such click.
///   `menu=<x>,<y>,<item>` right-clicks through the app's own dispatch, prints `menu <titles>` of what opens, closes it as it
///   opens and chooses that item.
///   It prints `clicked <x>,<y> <section>`: what a click reaches, the title bar zone included. A
///   click on a traffic light never returns, because the button waits for the real pointer to come up.
/// - `DOU_CAPTURE_PASTE=<path>;…` pastes those files into the composer from a private pasteboard, as ⌘V or a drop would,
///   leaving Max's clipboard alone.
/// - `DOU_CAPTURE_STEPS=<n>` waits for the task in the conversation to have taken n steps (send it with curl).
/// - `DOU_CAPTURE_SCROLL=<text>` scrolls the conversation to the first message that contains it.
/// - `DOU_CAPTURE_SECTION=things|later|search|general|connections|devices` goes to that page, or opens the settings window at
///   it, which is then the one clicked and taken; `DOU_CAPTURE_SEARCH=<text>` searches everything said for it.
/// - `DOU_CAPTURE_SIZE=<width>x<height>` sizes the main window, for a narrow one.
/// - `DOU_CAPTURE_OFFLINE=1` takes the window as soon as it shows a conversation, connected or not: what it opens on from its cache.
/// - `DOU_APPEARANCE=dark|light` sets this app's appearance only, never the system's.
/// - `DOU_CAPTURE_OLDER=<n>` loads n older pages first, for a long conversation.
/// - `DOU_CAPTURE_PLAY=panel|idle` plays that change once the window is ready: it opens and closes the panel,
///   or changes nothing (the baseline), printing `step` before each change and
///   `frames <count> longest <ms> slow <count>` for the 0.8 s after it, timed by the window's display link.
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

extension View {
    func capture(settings: Bool = false) -> some View {
        #if DEBUG
        modifier(CaptureModifier(settings: settings))
        #else
        self
        #endif
    }
}

#if DEBUG
private struct CaptureModifier: ViewModifier {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow
    let settings: Bool
    @State private var window: NSWindow?
    /// The settings window, once it is open: it is over the main one, and what is clicked and taken.
    @MainActor private static var front: NSWindow?

    func body(content: Content) -> some View {
        if Capture.mode != nil {
            content
                .background(WindowReader(window: $window))
                .task(id: window) {
                    guard let window else { return }
                    if settings {
                        window.setFrameAutosaveName("")
                        window.setFrameOrigin(NSPoint(x: 20000, y: -20000))
                        Self.front = window
                    } else {
                        await prepare(window)
                    }
                }
        } else {
            content
        }
    }

    private func prepare(_ window: NSWindow) async {
        let environment = Capture.environment
        // Placed below and right of every screen; macOS keeps a corner on one. It takes the size of the approved drawings.
        let asked = environment["DOU_CAPTURE_SIZE"]?.split(separator: "x").compactMap { Double($0) } ?? []
        let size = asked.count == 2 ? NSSize(width: asked[0], height: asked[1]) : NSSize(width: 1180, height: 800)
        // A capture leaves no trace in the window position the installed app remembers: it shares the bundle identifier, and
        // SwiftUI names the frame `main` only after the window is found, so the name is cleared here, just before the move.
        window.setFrameAutosaveName("")
        window.setFrame(NSRect(origin: NSPoint(x: 20000, y: -20000), size: size), display: true)
        if environment["DOU_CAPTURE_OFFLINE"] != nil {
            await until { !model.conversation.items.isEmpty }
        } else if model.account != nil {
            await until { model.conversation.connection == .online && model.conversation.schedule != nil }
        }
        switch environment["DOU_CAPTURE_SECTION"] {
        case "things": model.show(.things)
        case "later":
            model.show(.things)
            model.open(.later(after: Date.now.beijingDay))
        case "search": model.show(.search)
        case let section?:
            guard let page = ["general": Model.Settings.general, "connections": .connections, "devices": .devices][section] else { break }
            model.settings = page
            openWindow(id: "settings")
            await until { Self.front != nil }
        default: break
        }
        if let text = environment["DOU_CAPTURE_SEARCH"] {
            model.search = text
            model.show(.search)
        }
        if let text = environment["DOU_CAPTURE_JOB"], let job = model.conversation.schedule?.jobs.first(where: { $0.title.contains(text) || $0.text.contains(text) }) {
            model.open(.job(job.id))
        }
        if let task = environment["DOU_CAPTURE_THREAD"].flatMap(Int.init) { model.open(.thread(task)) }
        if let reply = environment["DOU_CAPTURE_REPLY"]?.split(separator: "/"),
           let item = model.conversation.items.first(where: { $0.id == reply[0] }) {
            model.conversation.replying = reply.count > 1 ? item.answered : item.asked
        }
        if let note = environment["DOU_CAPTURE_NOTE"]?.split(separator: ":") {
            model.open(.note(NoteReference(path: String(note[0]), line: note.count > 1 ? Int(note[1]) : nil)))
        }
        for _ in 0..<(environment["DOU_CAPTURE_OLDER"].flatMap(Int.init) ?? 0) {
            await model.conversation.loadOlder(in: Conversation.everywhere)
        }
        if let steps = environment["DOU_CAPTURE_STEPS"].flatMap(Int.init) {
            await until { (model.conversation.current?.steps.count ?? 0) >= steps }
        } else {
            try? await Task.sleep(for: .seconds(1.5))
        }
        if let paths = environment["DOU_CAPTURE_PASTE"]?.split(separator: ";"), let field = window.contentView?.first(AttachingTextView.self) {
            let board = NSPasteboard(name: .init("dou.capture"))
            board.clearContents()
            board.writeObjects(paths.map { URL(fileURLWithPath: String($0)) as NSURL })
            _ = field.readSelection(from: board, type: .fileURL)
            try? await Task.sleep(for: .milliseconds(600))
        }
        // The conversation settles at its end and its pictures load before anything in it is clicked.
        if environment["DOU_CAPTURE_CLICK"] != nil { try? await Task.sleep(for: .seconds(1.5)) }
        for point in environment["DOU_CAPTURE_CLICK"]?.split(separator: ";") ?? [] {
            let window = front(over: window)
            if point.hasPrefix("text=") {
                if let editor = window.firstResponder as? NSTextView {
                    editor.insertText(String(point.dropFirst(5)), replacementRange: editor.selectedRange())
                }
                continue
            }
            if point.hasPrefix("press=") {
                let title = String(point.dropFirst(6))
                let button = window.contentView?.first(NSButton.self, where: { $0.title == title })
                button?.performClick(nil)
                print("press \(title) \(button == nil ? "not found" : "done")")
                fflush(stdout)
                try? await Task.sleep(for: .milliseconds(800))
                continue
            }
            if point == "esc" || point == "return" {
                let key = point == "esc" ? "\u{1b}" : "\r"
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false,
                                                keyCode: point == "esc" ? 53 : 36) {
                    window.sendEvent(event)
                }
                try? await Task.sleep(for: .milliseconds(400))
                continue
            }
            if point.hasPrefix("key=") {
                let parts = point.dropFirst(4).split(separator: "+")
                let flags: NSEvent.ModifierFlags = [parts.contains("cmd") ? .command : [], parts.contains("shift") ? .shift : []]
                if let key = parts.last.map(String.init),
                   let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false,
                                                keyCode: 0) {
                    let taken = window.performKeyEquivalent(with: event) || NSApp.mainMenu?.performKeyEquivalent(with: event) == true
                    print("key \(parts.joined(separator: "+")) \(taken ? "taken" : "not taken")")
                    fflush(stdout)
                }
                try? await Task.sleep(for: .milliseconds(600))
                continue
            }
            if point.hasPrefix("menu=") {
                let parts = point.dropFirst(5).split(separator: ",")
                guard parts.count == 3, let x = Double(parts[0]), let y = Double(parts[1]) else { continue }
                let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
                    nonisolated(unsafe) let opened = note.object as? NSMenu
                    MainActor.assumeIsolated {
                        guard let menu = opened else { return }
                        print("menu " + menu.items.map(\.title).joined(separator: "|"))
                        let index = menu.items.firstIndex(where: { $0.title == parts[2] })
                        // The menu takes a cancel only once its own loop runs.
                        RunLoop.main.perform(inModes: [.common, .eventTracking]) {
                            MainActor.assumeIsolated {
                                opened?.cancelTrackingWithoutAnimation()
                                if let index { opened?.performActionForItem(at: index) }
                            }
                        }
                    }
                }
                for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                    if let event = NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: x, y: window.frame.height - y), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                        eventNumber: 0, clickCount: 1, pressure: type == .rightMouseDown ? 1 : 0
                    ) { NSApp.postEvent(event, atStart: false) }
                }
                try? await Task.sleep(for: .milliseconds(800))
                NotificationCenter.default.removeObserver(observer)
                fflush(stdout)
                continue
            }
            let field = point.hasPrefix("field=")
            let xy = (field ? point.dropFirst(6) : point).split(separator: ",").compactMap { Double($0) }
            guard xy.count == 2 || xy.count == 3 else { continue }
            let clicks = xy.count == 3 && xy[2] == 2 ? 2 : 1
            for count in 1...clicks {
                // AppKit's field editor waits for mouse-up before returning from mouse-down.
                let types: [NSEvent.EventType] = field ? [.leftMouseUp, .leftMouseDown] : [.leftMouseDown, .leftMouseUp]
                for type in types {
                    let event = NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: xy[0], y: window.frame.height - xy[1]), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                        eventNumber: 0, clickCount: count, pressure: type == .leftMouseDown ? 1 : 0
                    )
                    if let event {
                        if field && type == .leftMouseUp { NSApp.postEvent(event, atStart: true) }
                        else { window.sendEvent(event) }
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(400))
            print("clicked \(point)")
            fflush(stdout)
        }
        guard Capture.mode != "stay" else { return }
        let main = window, window = front(over: main)
        window.alphaValue = 1
        window.attachedSheet?.alphaValue = 1
        for child in window.childWindows ?? [] { child.alphaValue = 1 }
        try? await Task.sleep(for: .milliseconds(150))
        if let path = environment["DOU_CAPTURE_CONTENT"], let view = (window.attachedSheet ?? window.childWindows?.last ?? window).contentView {
            view.displayIfNeeded()
            if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
        }
        print("ready \(window.windowNumber)")
        fflush(stdout)
        if let play = environment["DOU_CAPTURE_PLAY"] { await self.play(play, in: main) }
    }

    private func front(over window: NSWindow) -> NSWindow {
        if let settings = Self.front, settings.isVisible { return settings.attachedSheet ?? settings }
        return window.attachedSheet ?? window
    }

    private func play(_ change: String, in window: NSWindow) async {
        let steps: [() -> Void] = switch change {
        case "panel":
            [{ model.open(.note(NoteReference(path: scheduleNote, line: nil))) }, { model.closePanel() }]
        default: [{}, {}]
        }
        try? await Task.sleep(for: .seconds(1))
        for step in steps {
            print("step")
            fflush(stdout)
            let meter = FrameMeter(window: window)
            step()
            try? await Task.sleep(for: .seconds(0.8))
            print(meter.finish())
            fflush(stdout)
            try? await Task.sleep(for: .seconds(0.6))
        }
        print("played")
        fflush(stdout)
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(50)) }
    }
}

/// Frame intervals from the window's display link while a change plays: a frame over 1.5 refresh intervals was dropped.
@MainActor private final class FrameMeter: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var gaps: [CFTimeInterval] = []
    private var interval: CFTimeInterval = 1.0 / 60

    init(window: NSWindow) {
        super.init()
        link = window.contentView?.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
        interval = link.duration
        if let last { gaps.append(link.timestamp - last) }
        last = link.timestamp
    }

    func finish() -> String {
        link?.invalidate()
        let longest = (gaps.max() ?? 0) * 1000
        let slow = gaps.count { $0 > interval * 1.5 }
        return "frames \(gaps.count) longest \(Int(longest.rounded())) slow \(slow) refresh \(Int((1 / interval).rounded()))"
    }
}

private extension NSView {
    func first<View: NSView>(_ type: View.Type, where matches: (View) -> Bool = { _ in true }) -> View? {
        if let view = self as? View, matches(view) { return view }
        for view in subviews { if let found = view.first(type, where: matches) { return found } }
        return nil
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
            window.isRestorable = false
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
            DispatchQueue.main.async { self.found(window) }
        }
    }
}
#endif
