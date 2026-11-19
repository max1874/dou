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
