import ImageIO
import SwiftUI

/// A picture of the conversation: the whole of it for the viewer, decoded only when drawn, and its tile decoded at the tile's
/// size. Drawn from the whole picture, each tile held a full-size bitmap, about 4 MB a photo (2026-12-15).
public struct ConversationPhoto: Identifiable, @unchecked Sendable {
    public let name: String
    public let data: Data
    public let image: PlatformImage
    let thumbnail: PlatformImage
    public var id: String { name }

    init?(name: String, data: Data) {
        guard let image = PlatformImage(data: data), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Its shorter side fills the largest tile's width, in pixels of the platform's screens.
        let pixels = Tokens.thumbnail * Self.scale * max(image.size.width, image.size.height) / max(min(image.size.width, image.size.height), 1)
        guard let tile = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary) else { return nil }
        (self.name, self.data, self.image) = (name, data, image)
        #if os(macOS)
        thumbnail = NSImage(cgImage: tile, size: .zero)
        #else
        thumbnail = UIImage(cgImage: tile)
        #endif
    }

    #if os(macOS)
    private static let scale: CGFloat = 2
    #else
    private static let scale: CGFloat = 3
    #endif
}

/// A file sent, or about to be: its name and size.
public struct FileChip: View {
    let name: String
    let size: String

    public init(name: String, size: String) {
        self.name = name
        self.size = size
    }

    public var body: some View {
        HStack(spacing: 8) {
            Icon(.doc, size: 15)
            Text("\(name)\(Text("  " + size).foregroundStyle(.secondary))").lineLimit(1).truncationMode(.middle)
        }
        .text(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Tokens.line))
    }
}

struct MessageImages: View {
    let names: [String]

    var body: some View {
        Flow(spacing: 6) {
            ForEach(names, id: \.self) { Thumbnail(name: $0, alone: names.count == 1) }
        }
    }
}

private struct Thumbnail: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    let name: String
    let alone: Bool
    @State private var photo: ConversationPhoto?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let photo {
                Button { actions.viewPhoto(photo) } label: { PhotoTile(photo: photo, alone: alone) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("看大图")
            } else if failed {
                Label("图片不可用", icon: .photo).text(.footnote).foregroundStyle(.secondary)
            } else {
                PhotoTile.shape.fill(Tokens.field)
                    .frame(width: alone ? Tokens.thumbnail : PhotoTile.small * 0.75, height: alone ? PhotoTile.tallest : PhotoTile.small)
                    .overlay { ProgressView().controlSize(.small) }
            }
        }
        .motion(.presence, value: photo != nil || failed)
        // Asked again on each connection: the conversation shows from the cache before Dou answers, and a picture asked for
        // then, or over a connection that dropped, stayed 图片不可用 for good (2026-12-11).
        .task(id: conversation.connection == .online ? name : nil) {
            guard photo == nil, conversation.connection == .online else { return }
            if let data = await conversation.imageData(name),
               let decoded = await Task.detached(operation: { ConversationPhoto(name: name, data: data) }).value {
                photo = decoded
                #if DEBUG
                if ProcessInfo.processInfo.environment["DOU_SHOW"] == "photo", let photo { actions.viewPhoto(photo) }
                #endif
            } else {
                failed = true
            }
        }
    }
}

/// A picture in the conversation, in its own proportions within limits, so a screenshot is not cropped to a portrait. One
/// alone is large; several are rows of one height.
struct PhotoTile: View {
    let photo: ConversationPhoto
    var alone = true
    static let shape = RoundedRectangle(cornerRadius: BubbleSize.radius, style: .continuous)
    static let tallest: CGFloat = 283
    static let small: CGFloat = 132

    private var size: CGSize {
        let picture = photo.thumbnail.size
        guard picture.width > 0, picture.height > 0 else { return CGSize(width: Self.small, height: Self.small) }
        let ratio = picture.width / picture.height
        if !alone { return CGSize(width: min(max(Self.small * ratio, 74), 198), height: Self.small) }
        let width = min(max(Tokens.thumbnail, min(268, 200 * ratio)), Self.tallest * ratio)
        return CGSize(width: max(width, 110), height: min(max(width / ratio, 90), Self.tallest))
    }

    var body: some View {
        let size = size
        Image(platformImage: photo.thumbnail)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipShape(Self.shape)
            // A screenshot is often the page's own colour; the edge says where it ends.
            .overlay(Self.shape.strokeBorder(Tokens.line))
            .contentShape(Self.shape)
    }
}
