import AppKit
import DouKit
import SwiftUI

struct ConversationPhoto {
    let name: String
    let data: Data
    let image: NSImage

    func openInPreview() async throws {
        let workspace = NSWorkspace.shared
        guard let preview = workspace.urlForApplication(withBundleIdentifier: "com.apple.Preview") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let folder = URL.cachesDirectory.appending(path: "Dou Images", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appending(component: URL(fileURLWithPath: name).lastPathComponent)
        try data.write(to: file, options: .atomic)
        _ = try await workspace.open([file], withApplicationAt: preview, configuration: .init())
    }
}

struct ImageViewer: View {
    @Environment(Model.self) private var model
    let photo: ConversationPhoto
    @State private var openFailed = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            PhotoScrollView(image: photo.image, close: close)
            HStack(spacing: 8) {
                Button("用「预览」打开") {
                    Task {
                        do { try await photo.openInPreview() } catch { openFailed = true }
                    }
                }
                Button(action: close) { Image(systemName: "xmark").frame(width: 12) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("关闭大图")
                    .help("关闭（Esc）")
            }
            .buttonStyle(PhotoButtonStyle())
            .padding(.horizontal, 16)
            .frame(height: 44)
        }
        .alert("无法用「预览」打开这张图片", isPresented: $openFailed) { Button("好") {} }
        .ignoresSafeArea()
    }

    private func close() { model.viewing = nil }

    private struct PhotoButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .douFont(13, weight: .medium)
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(.black.opacity(configuration.isPressed ? 0.9 : 0.72), in: .capsule)
                .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.75))
                .contentShape(.capsule)
        }
    }
}

/// AppKit handles trackpad magnification, scrolling and their limits around the point under the fingers.
private struct PhotoScrollView: NSViewRepresentable {
    let image: NSImage
    let close: () -> Void

    func makeNSView(context: Context) -> PhotoScroll {
        let scroll = PhotoScroll()
        scroll.drawsBackground = true
        scroll.backgroundColor = .black
        scroll.allowsMagnification = true
        scroll.minMagnification = 1
        scroll.maxMagnification = 6
        let canvas = Canvas()
        canvas.setAccessibilityElement(true)
        canvas.setAccessibilityRole(.image)
        canvas.setAccessibilityLabel("图片")
        canvas.image = image
        canvas.close = close
        scroll.documentView = canvas
        return scroll
    }

    func updateNSView(_ scroll: PhotoScroll, context: Context) {}

    final class PhotoScroll: NSScrollView {
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            documentView?.setFrameSize(newSize)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            documentView?.setFrameSize(bounds.size)
            if let window { window.makeFirstResponder(self) }
        }

        override var acceptsFirstResponder: Bool { true }
        override func cancelOperation(_ sender: Any?) { (documentView as? Canvas)?.close?() }

        override func scrollWheel(with event: NSEvent) {
            guard !event.hasPreciseScrollingDeltas, event.scrollingDeltaY != 0, let canvas = documentView else {
                super.scrollWheel(with: event)
                return
            }
            let factor = pow(1.15, max(-4, min(4, event.scrollingDeltaY)))
            setMagnification(min(maxMagnification, max(minMagnification, magnification * factor)),
                             centeredAt: canvas.convert(event.locationInWindow, from: nil))
        }
    }

    final class Canvas: NSView {
        var image: NSImage?
        var close: (() -> Void)?
        override var isOpaque: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private var imageRect: NSRect {
            guard let size = image?.size, size.width > 0, size.height > 0 else { return .zero }
            let ratio = min((bounds.width - 80) / size.width, (bounds.height - 96) / size.height, 1)
            let s = NSSize(width: size.width * ratio, height: size.height * ratio)
            return NSRect(x: bounds.midX - s.width / 2, y: bounds.midY - s.height / 2, width: s.width, height: s.height)
        }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.black.setFill()
            dirtyRect.fill()
            image?.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1)
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard imageRect.contains(point) else { close?(); return }
            if event.clickCount == 2, let scroll = enclosingScrollView {
                scroll.setMagnification(scroll.magnification > 1 ? 1 : 2.5, centeredAt: point)
            }
        }
    }
}
