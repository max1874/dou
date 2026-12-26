import DouKit
import Photos
import SwiftUI

/// A conversation photo at screen size. Zoom toward the point under the fingers; keep the
/// shorter axis centred until the photo is large enough to pan along it.
struct ImageViewer: View {
    @Environment(\.dismiss) private var dismiss
    let photo: ConversationPhoto
    @State private var unsaved: String?
    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: MagnifyGesture.Value?
    @GestureState private var drag: CGSize = .zero

    private var pull: CGFloat {
        zoom == 1 && pinch == nil ? max(drag.height, 0) : 0
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(1 - min(pull / 400, 0.6)).ignoresSafeArea()
            GeometryReader { proxy in
                let size = proxy.size
                let scale = clamp(zoom * (pinch?.magnification ?? 1), 1, 6)
                let pan = pinch.map { anchored(at: $0.startLocation, in: size, scale: scale) }
                    ?? CGSize(width: offset.width + drag.width, height: offset.height + drag.height)
                let shift = bounded(pan, in: size, scale: scale)
                PhotoImage(photo)
                    .scaledToFit()
                    .contextMenu {
                        Button("存到照片") { Task { do { try await ConversationPhoto.save([photo]) } catch { unsaved = error.localizedDescription } } }
                        Button("拷贝") { Pasteboard.copy(photo) }
                        share { Text("分享") }
                    }
                    .scaleEffect(scale * (1 - min(pull / 1600, 0.25)))
                    .offset(x: shift.width, y: shift.height + pull)
                    .frame(width: size.width, height: size.height)
                    .contentShape(.rect)
                    .onTapGesture(count: 2, coordinateSpace: .local) { point in
                        withMotion(.expand) {
                            let target: CGFloat = zoom > 1 ? 1 : 2.5
                            offset = bounded(anchored(at: point, in: size, scale: target), in: size, scale: target)
                            zoom = target
                        }
                    }
                    .gesture(MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value }
                        .onEnded { value in
                            let target = clamp(zoom * value.magnification, 1, 6)
                            offset = bounded(anchored(at: value.startLocation, in: size, scale: target), in: size, scale: target)
                            zoom = target
                        })
                    .simultaneousGesture(DragGesture()
                        .updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { value in
                            if zoom > 1 {
                                let pan = CGSize(width: offset.width + value.translation.width, height: offset.height + value.translation.height)
                                offset = bounded(pan, in: size, scale: zoom)
                            } else if pinch == nil, value.translation.height > 120 || value.predictedEndTranslation.height > 400 {
                                dismiss()
                            }
                        })
            }
            // The picture is fitted anew when the screen changes size; the same part of it stays in the middle.
            .onGeometryChange(for: CGSize.self, of: \.size) { old, new in
                guard old != new, fit(in: old) > 0 else { return }
                let ratio = fit(in: new) / fit(in: old)
                offset = bounded(CGSize(width: offset.width * ratio, height: offset.height * ratio), in: new, scale: zoom)
            }
            .ignoresSafeArea()
            HStack {
                share { control(.share) }.accessibilityLabel("分享图片")
                Spacer()
                Button { dismiss() } label: { control(.close) }
                    .accessibilityLabel("关掉")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.bottom, 6)
            .opacity(pull > 0 ? 0 : 1)
        }
        .alert("没存到照片", isPresented: Binding { unsaved != nil } set: { if !$0 { unsaved = nil } }) {} message: { Text(unsaved ?? "") }
        .statusBarHidden()
        .presentationBackground(.clear)
    }

    private func share(@ViewBuilder label: () -> some View) -> some View {
        ShareLink(item: photo, preview: SharePreview("图片", image: Image(uiImage: photo.image)), label: label)
    }

    private func anchored(at point: CGPoint, in size: CGSize, scale: CGFloat) -> CGSize {
        let x = point.x - size.width / 2, y = point.y - size.height / 2
        return CGSize(width: x + (offset.width - x) * scale / zoom, height: y + (offset.height - y) * scale / zoom)
    }

    private func fit(in size: CGSize) -> CGFloat {
        min(size.width / photo.image.size.width, size.height / photo.image.size.height)
    }

    private func bounded(_ offset: CGSize, in size: CGSize, scale: CGFloat) -> CGSize {
        let fit = fit(in: size)
        let x = max((photo.image.size.width * fit * scale - size.width) / 2, 0)
        let y = max((photo.image.size.height * fit * scale - size.height) / 2, 0)
        return CGSize(width: clamp(offset.width, -x, x), height: clamp(offset.height, -y, y))
    }

    private func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        min(max(value, low), high)
    }

    private func control(_ icon: Icon.Kind) -> some View {
        Icon(icon, size: 20)
            .foregroundStyle(.white)
            .frame(width: 48, height: 48)
            .background(.white.opacity(0.14), in: .circle)
            .background(.black.opacity(0.35), in: .circle)
            .contentShape(.circle)
    }
}

extension ConversationPhoto {
    /// Into Photos as the bytes Dou keeps, so a GIF still moves there.
    @MainActor static func save(_ photos: [ConversationPhoto]) async throws {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
            throw DouError(message: "Dou 还不能往照片里存。在「设置」里找到 Dou，把照片打开。")
        }
        try await PHPhotoLibrary.shared().performChanges { @Sendable in
            for photo in photos { PHAssetCreationRequest.forAsset().addResource(with: .photo, data: photo.data, options: nil) }
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
