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
    /// pasted TIFF or a 48-megapixel photo arrives as one it accepts and fits a relay frame.
    public init(name: String, data: Data) {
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

    /// What a file shows in the composer and under the message: its name and size.
    public var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file) }
}

/// A file sent with a message, as the conversation shows it.
public struct SentFile: Codable, Hashable, Sendable {
    public var name: String
    public var size: Int

    public var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }
}
