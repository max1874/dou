import CryptoKit
import Foundation
#if os(macOS)
import IOKit
#else
import UIKit
#endif

/// A device Max reaches Dou from, or the Mac Dou runs on.
public struct Device: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case laptop, desktop, phone }

    /// The Mac Dou runs on. Its app reads its token from a file there, so it is never paired or removed.
    public static let home = "home"

    public var id: String
    public var name: String
    public var kind: Kind
    public var version: String
    public var connected: Bool
    /// Through the relay rather than the home network.
    public var relayed: Bool
    /// The one Max last had in hand, of those connected.
    public var inUse: Bool
    public var seenAt: Date
}

/// What this device tells Dou about itself.
struct ThisDevice: Encodable, Sendable {
    /// The same each time, so pairing again takes its old place in the list.
    var install: String
    var name: String
    var kind: Device.Kind
    var version: String
    /// Whether Dou runs here.
    var home: Bool
    /// Sent once, by a device that has none Dou knows.
    var token: String?

    /// Made here rather than by Dou, so asking again after a lost answer changes nothing.
    static func newToken() -> String {
        SymmetricKey(size: .init(bitCount: 192)).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
    }

    @MainActor init?(home: Bool) {
        self.home = home
        let info = Bundle.main.infoDictionary
        version = "\(info?["CFBundleShortVersionString"] ?? "") (\(info?["CFBundleVersion"] ?? ""))"
        #if os(macOS)
        guard let mark = Self.registry("IOPlatformExpertDevice", kIOPlatformUUIDKey, matching: IOServiceMatching) as? String else { return nil }
        // "MacBook Pro (14-inch, Nov 2024)"
        let product = (Self.registry("product", "product-name", matching: IOServiceNameMatching) as? Data)
            .map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } ?? "Mac"
        name = product.prefix { $0 != "(" }.trimmingCharacters(in: .whitespaces)
        kind = name.hasPrefix("MacBook") ? .laptop : .desktop
        #else
        guard let mark = UIDevice.current.identifierForVendor?.uuidString else { return nil }
        name = UIDevice.current.model
        kind = .phone
        #endif
        install = SHA256.hash(data: Data(mark.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    #if os(macOS)
    private static func registry(_ name: String, _ key: String, matching: (UnsafePointer<CChar>) -> CFMutableDictionary?) -> Any? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching(name))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
    #endif
}
