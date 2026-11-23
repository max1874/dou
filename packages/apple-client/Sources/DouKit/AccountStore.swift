import Foundation
import Security

extension Account {
    private struct File: Decodable { var address: URL; var token: String; var pairing: String? }

    #if os(macOS)
    /// The service on this Mac, from the `app.json` it writes in its state directory (`~/.local/state/dou/<workspace id>/`).
    /// `DOU_ACCOUNT_FILE` names another file, for a development service.
    public static func local() -> Account? {
        localFile().map { Account(address: $0.address, token: $0.token) }
    }

    /// The pairing link for a phone (docs/relay.md), from the same file; nil when the service has no relay.
    public static func localPairing() -> String? { localFile()?.pairing }

    /// A remote Dou saved on a second Mac (e.g. MacBook connecting to Mac mini), stored mode-600 in `~/.config/dou/remote.json`
    /// so ad-hoc macOS builds never trigger Keychain prompts on rebuild.
    public static func savedRemote() -> Account? {
        guard let data = try? Data(contentsOf: remoteFileURL) else { return nil }
        return try? JSONDecoder().decode(Account.self, from: data)
    }

    public func saveRemote() throws {
        let dir = Self.remoteFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(self)
        try data.write(to: Self.remoteFileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.remoteFileURL.path)
    }

    public static func forgetRemote() {
        try? FileManager.default.removeItem(at: remoteFileURL)
    }

    /// Reconstructs the `dou://pair?...` link when this account carries a relay, so a paired Mac can also display its QR code.
    public var pairingLink: String? {
        guard let relay else { return nil }
        var components = URLComponents()
        components.scheme = "dou"
        components.host = "pair"
        let key = relay.key.base64EncodedString()
            .replacing("+", with: "-")
            .replacing("/", with: "_")
            .replacing("=", with: "")
        var items = [
            URLQueryItem(name: "relay", value: relay.url.absoluteString),
            URLQueryItem(name: "id", value: relay.id),
            URLQueryItem(name: "key", value: key),
        ]
        if let address { items.append(URLQueryItem(name: "lan", value: address.absoluteString)) }
        items.append(URLQueryItem(name: "token", value: token))
        components.queryItems = items
        return components.string
    }

    private static var remoteFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/dou/remote.json")
    }

    private static func localFile() -> File? {
        let files: [URL]
        if let path = ProcessInfo.processInfo.environment["DOU_ACCOUNT_FILE"] {
            files = [URL(filePath: path)]
        } else {
            let base = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/state/dou")
            let directories = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
            files = directories.map { $0.appending(path: "app.json") }
        }
        return files.compactMap { file -> (Date, File)? in
            guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(File.self, from: data),
                  let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
            return (date, saved)
        }.max { $0.0 < $1.0 }?.1
    }
    #endif

    private static var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Dou",
        kSecAttrAccount as String: "service",
    ] }

    /// The account kept in the keychain, where the iPhone app stores what it was given once. An account saved before pairing
    /// links (address and token) reads as one without a relay.
    public static func saved() -> Account? {
        var query = query
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Account.self, from: data)
    }

    public func save() throws {
        let data = try JSONEncoder().encode(self)
        SecItemDelete(Self.query as CFDictionary)
        var item = Self.query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw DouError(message: "钥匙串没存上（\(status)）。") }
    }

    public static func forget() {
        SecItemDelete(query as CFDictionary)
    }
}
