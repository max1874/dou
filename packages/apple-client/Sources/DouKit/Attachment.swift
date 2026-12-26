import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Something pasted or dropped into the composer, sent with the words as its bytes: Dou runs on the primary Mac, where a path
/// from this device names nothing (2026-11-30: a pasted CleanShot image arrived as its path).
public struct Attachment: Identifiable, Sendable {
    public let id = UUID()
    public let name: String
    public let data: Data
    /// A picture Dou looks at; anything else is a file he reads.
    public let isImage: Bool

    /// A picture is redrawn as a JPEG at most 2048 px on its long side, the size the service keeps (docs/apps.md), so a
    /// pasted TIFF or a 48-megapixel photo arrives as one it accepts and fits a relay frame. A GIF goes as it is, so it still
    /// moves, unless it alone would fill the frame.
    public init(name: String, data: Data) {
        if data.count <= Self.most, CGImageSourceCreateWithData(data as CFData, nil)?.moves == true {
            self.name = name
            self.data = data
            isImage = true
            return
        }
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }), type.conforms(to: .image),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: 2048,
           ] as CFDictionary) {
            let jpeg = NSMutableData()
            if let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
                if CGImageDestinationFinalize(destination) {
                    self.name = name
                    self.data = jpeg as Data
                    isImage = true
                    return
                }
            }
        }
        self.name = name
        self.data = data
        isImage = false
    }

    /// The bytes one message carries: in base64, with its words, they fit the 12 MiB it may be (docs/apps.md).
    static let most = 9_400_000

    /// The files at these URLs, in order, leaving out a Live Photo's movie: AirDrop and Finder hand over the still and a
    /// movie of the same name, and the picture is what was meant (2026-12-14: eight photos came with eight MOVs, 32 MB, and
    /// the message was refused as too big).
    public static func files(at urls: [URL]) -> [Attachment] {
        func kind(_ url: URL) -> UTType? { UTType(filenameExtension: url.pathExtension) }
        func stem(_ url: URL) -> String { url.deletingPathExtension().path.lowercased() }
        let stills = Set(urls.filter { kind($0)?.conforms(to: .image) == true }.map(stem))
        return urls.filter { !(kind($0)?.conforms(to: .movie) == true && stills.contains(stem($0))) }
            .compactMap { url in (try? Data(contentsOf: url)).map { Attachment(name: url.lastPathComponent, data: $0) } }
    }

    /// What a file shows in the composer and under the message: its name and size.
    public var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file) }
}

/// A file sent with a message, as the conversation shows it.
public struct SentFile: Codable, Hashable, Sendable {
    public var name: String
    public var size: Int

    public var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }
}

extension CGImageSource {
    /// Whether this is a GIF of more than one frame.
    var moves: Bool { CGImageSourceGetType(self) as String? == UTType.gif.identifier && CGImageSourceGetCount(self) > 1 }
}
