import CryptoKit
import Darwin
import Foundation
import Security
import ServiceManagement
import SystemConfiguration

/// The folder and provider belong to the primary Mac. A paired Mac never starts this supervisor.
@MainActor
final class PrimaryMac {
    private struct Settings: Codable {
        var folder: String
        var baseURL: String
        var model: String
        var hasKey: Bool
    }

    private struct Installation {
        let folder: URL
        let state: URL
        let launcher: URL?
        let settings: Settings?
    }

    private static let files = FileManager.default
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }
    private static var isolated: Bool { environment["DOU_CONFIG_DIR"] != nil || environment["DOU_STATE_DIR"] != nil }
    private static var config: URL {
        environment["DOU_CONFIG_DIR"].map { URL(filePath: $0) } ?? files.homeDirectoryForCurrentUser.appending(path: ".config/dou")
    }
    private static var base: URL {
        environment["DOU_STATE_DIR"].map { URL(filePath: $0) } ?? files.homeDirectoryForCurrentUser.appending(path: ".local/state/dou")
    }
    private static var saved: URL { config.appending(path: "primary.json") }
    private static var remote: URL { config.appending(path: "remote.json") }
    private static var autostart: URL { config.appending(path: "autostart") }
    private static var migrated: URL { config.appending(path: "autostart.primary") }
    private static var core: URL { Bundle.main.bundleURL.appending(path: "Contents/Resources/DouCore") }
    private static var node: URL { Bundle.main.bundleURL.appending(path: "Contents/Helpers/dou-node") }
    private static var script: URL { core.appending(path: "src/client.ts") }
    private static var launchEnvironment: [String: String] {
        var env = environment.filter { ["HOME", "PATH", "TMPDIR", "LANG", "LC_ALL"].contains($0.key) }
        env["PATH"] = core.appending(path: "bin").path + ":" + (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        return env
    }
    static var configured: Bool { [saved, migrated, autostart].contains { files.fileExists(atPath: $0.path) } }
    static var workspace: URL? { try? installation().folder }
    static var stateDirectory: URL? { try? installation().state }
    private var child: Process?
    private var checkedLogin = false
    private(set) var loginNotice: String?

    private static func message(_ text: String, code: Int = 1) -> NSError {
        NSError(domain: "Dou.PrimaryMac", code: code, userInfo: [NSLocalizedDescriptionKey: text])
    }

    // Match src/local.ts exactly, so the terminal and the Mac use the same lock and archive.
    private static func workspaceID(_ folder: URL) -> String {
        SHA256.hash(data: Data(folder.path.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    private static func canonicalFolder(_ path: String) throws -> URL {
        guard let resolved = realpath(path, nil) else { throw message("找不到原来的笔记文件夹，请检查它是否已移动或尚未挂载。") }
        defer { free(resolved) }
        return URL(filePath: String(cString: resolved))
    }

    private static func prepareWorkspace(_ folder: URL, authorName: String, authorEmail: String) async throws {
        let executable = node
        let arguments = [script.path, "--prepare-workspace", "--workspace", folder.path] +
            (authorName.isEmpty ? [] : ["--author-name=" + authorName]) + (authorEmail.isEmpty ? [] : ["--author-email=" + authorEmail])
        let env = launchEnvironment
        let (status, errorText) = try await Task.detached {
            let process = Process(), errors = Pipe()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = env
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try process.run()
            let output = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(decoding: output.suffix(2048), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return (process.terminationStatus, text)
        }.value
        let reason = errorText.hasPrefix("dou: ") ? String(errorText.dropFirst(5)) : errorText
        if status != 0 { throw message(reason.isEmpty ? "Dou 无法准备这个笔记文件夹。" : reason, code: Int(status)) }
    }

    private static func installation() throws -> Installation {
        if let file = [migrated, autostart].first(where: { files.fileExists(atPath: $0.path) }) {
            let lines = try legacyLines(file)
            let folder = URL(filePath: lines[4])
            let state = URL(filePath: lines[1])
            return Installation(folder: folder, state: state, launcher: URL(filePath: lines[0]), settings: nil)
        }
        guard let settings = try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: saved)) else {
            throw message("主 Mac 的设置文件无法读取。请还原 " + saved.path + " 后再重试。")
        }
        let folder = URL(filePath: settings.folder)
        return Installation(folder: folder, state: base.appending(path: workspaceID(folder)), launcher: nil, settings: settings)
    }

    private static func legacyLines(_ file: URL) throws -> [String] {
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        guard lines.count == 5, lines.allSatisfy({ $0.hasPrefix("/") }) else {
            throw message("原来的 Dou 启动配置不完整，请检查 " + file.path)
        }
        return lines
    }

    private static func roleLock() throws -> Int32 {
        try files.createDirectory(at: config, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(config.appending(path: "primary.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw message("无法保存这台 Mac 的设置。") }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
        let reason = errno
        close(fd)
        throw message(reason == EWOULDBLOCK ? "另一个 Dou 正在设置这台 Mac，请稍后重试。" : "无法保存这台 Mac 的设置。", code: Int(reason))
    }

    static func chooseSecondary(_ save: () throws -> Void) throws {
        let lock = try roleLock()
        defer { close(lock) }
        guard !configured || files.fileExists(atPath: remote.path) else { throw message("这台 Mac 已经选为主 Mac。") }
        try save()
    }

    // The shipped old login item reads only "autostart". While it is our only
    // approved login item, let even that old binary start this app's Core.
    static func migrateLegacy(loginEnabled: Bool) throws {
        let bundle = Bundle.main.bundleURL
        let home = files.homeDirectoryForCurrentUser
        guard isolated || ["/Applications", home.appending(path: "Applications").path].contains(bundle.deletingLastPathComponent().path) else { return }
        let lock: Int32
        do { lock = try roleLock() }
        catch let error as NSError where error.domain == "Dou.PrimaryMac" && error.code == Int(EWOULDBLOCK) { return }
        defer { close(lock) }
        let original = files.fileExists(atPath: autostart.path) ? try legacyLines(autostart) : nil
        let prior = files.fileExists(atPath: migrated.path) ? try legacyLines(migrated) : nil
        guard var lines = prior ?? original else { return }
        if let original, [0, 1, 4].contains(where: { original[$0] != lines[$0] }) { throw message("原启动器的笔记位置或设置已经变了，请检查 " + autostart.path) }
        let backup = config.appending(path: "autostart.before-dou-app")
        if !files.fileExists(atPath: backup.path) {
            try Data(contentsOf: autostart).write(to: backup, options: .atomic)
        }
        lines[2] = node.path
        lines[3] = script.path
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        if lines != prior { try data.write(to: migrated, options: .atomic) }
        if loginEnabled {
            if original != nil { try files.removeItem(at: autostart) }
        } else if lines != original {
            try data.write(to: autostart, options: .atomic)
        }
        // Only claim the exact symlink our old installer made. A hand-installed
        // command or a Mac without the terminal command is the owner's choice.
        let commandHome = isolated ? environment["HOME"].map { URL(filePath: $0) } : home
        guard let commandHome, !isolated || commandHome.standardizedFileURL != home.standardizedFileURL else { return }
        let command = commandHome.appending(path: ".local/bin/dou")
        let old = commandHome.appending(path: ".local/lib/dou-agent/bin/dou")
        guard (try? files.destinationOfSymbolicLink(atPath: command.path)) == old.path else { return }
        let cli = core.appending(path: "bin/dou")
        guard files.isExecutableFile(atPath: cli.path) else { throw message("这份 Dou.app 缺少终端入口，请重新安装。") }
        let temp = command.deletingLastPathComponent().appending(path: ".dou-" + UUID().uuidString)
        try files.createSymbolicLink(at: temp, withDestinationURL: cli)
        defer { try? files.removeItem(at: temp) }
        guard rename(temp.path, command.path) == 0 else { throw message("无法迁移原来的 Dou 终端入口。") }
    }

    static func configure(workspace: URL, apiKey: String, baseURL: String = "", model: String = "",
                          authorName: String = "", authorEmail: String = "") async throws {
        let folder = try canonicalFolder(workspace.path)
        var directory: ObjCBool = false
        guard files.fileExists(atPath: folder.path, isDirectory: &directory), directory.boolValue,
              files.isReadableFile(atPath: folder.path), files.isWritableFile(atPath: folder.path) else {
            throw message("请选择一个可以读写的笔记文件夹。")
        }
        let endpoint = (baseURL.isEmpty && isolated ? environment["DOU_BASE_URL"] ?? "" : baseURL).trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = (model.isEmpty && isolated ? environment["DOU_MODEL"] ?? "" : model).trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URLComponents(string: endpoint.isEmpty ? "https://api.deepseek.com" : endpoint),
              let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            throw message("请填写模型服务的地址，不要在地址里填写密钥。")
        }
        let local = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
        guard url.scheme?.lowercased() == "https" || local && url.scheme?.lowercased() == "http" else {
            throw message("模型服务需要 HTTPS。运行在本机的服务也可以使用 HTTP。")
        }
        guard !key.isEmpty || local else { throw message("请输入模型服务的 API 密钥。") }
        guard !modelName.isEmpty || host == "api.deepseek.com" else { throw message("请输入模型名称。") }
        let lock = try roleLock()
        defer { close(lock) }
        guard !files.fileExists(atPath: remote.path) else { throw message("这台 Mac 已选择连接已有的 Dou。") }
        if configured {
            let current = try installation()
            guard current.launcher == nil, current.folder.path == folder.path else {
                throw message("这台 Mac 已经有自己的 Dou。请打开原来的笔记文件夹。")
            }
        } else { try await prepareWorkspace(folder, authorName: authorName, authorEmail: authorEmail) }
        let settings = Settings(folder: folder.path, baseURL: endpoint, model: modelName, hasKey: !key.isEmpty)
        if !key.isEmpty { try saveKey(key, for: folder) }
        try JSONEncoder().encode(settings).write(to: saved, options: .atomic)
    }

    private static func keyItem(for folder: URL) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.max1874.dou.mac.model",
         kSecAttrAccount as String: workspaceID(folder)]
    }

    private static func saveKey(_ key: String, for folder: URL) throws {
        let item = keyItem(for: folder)
        let value = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(item as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var added = item.merging(value) { _, new in new }
            added[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            added[kSecAttrLabel as String] = "Dou 模型服务"
            status = SecItemAdd(added as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw message("API 密钥未能存入这台 Mac 的钥匙串（\(status)）。") }
    }

    private static func readKey(for folder: URL) throws -> String {
        var item = keyItem(for: folder)
        item[kSecReturnData as String] = true
        var raw: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &raw)
        guard status == errSecSuccess, let data = raw as? Data, let key = String(data: data, encoding: .utf8) else {
            throw message("Dou 无法读取模型密钥，请解锁这台 Mac 的钥匙串后重试。")
        }
        return key
    }

    func start() throws {
        let install = try Self.installation()
        let folder = try Self.canonicalFolder(install.folder.path)
        guard install.state.lastPathComponent == Self.workspaceID(folder) else { throw Self.message("这份笔记文件夹的位置变了，请检查后重试。") }
        if !Self.isolated && !checkedLogin {
            checkedLogin = true
            do {
                if SMAppService.mainApp.status == .notRegistered { try SMAppService.mainApp.register() }
                if SMAppService.mainApp.status != .enabled { loginNotice = "要在登录时自动运行 Dou，请到系统设置的「登录项」允许 Dou。" }
            } catch { loginNotice = "Dou 没能设为登录项。请在系统设置的「登录项」允许 Dou。" }
        }
        let node = Self.node, script = Self.script
        let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/DouHost")
        guard [node, helper].allSatisfy({ Self.files.isExecutableFile(atPath: $0.path) }),
              Self.files.isReadableFile(atPath: script.path) else { throw Self.message("这份 Dou.app 缺少运行文件，请重新安装。") }
        if install.launcher != nil {
            try Self.migrateLegacy(loginEnabled: !Self.isolated && SMAppService.mainApp.status == .enabled)
        }
        if child?.isRunning == true { return }
        for dir in [install.state.deletingLastPathComponent(), install.state] {
            try Self.files.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        // If the terminal or the previous host already owns this workspace, leave its live work alone.
        // The helper takes this same lock again before spawning Node, closing the race between starters.
        let lock = open(install.state.appending(path: "host.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw Self.message("无法打开这份笔记的 Dou 状态目录。") }
        let locked = flock(lock, LOCK_EX | LOCK_NB)
        let lockError = errno
        close(lock)
        if locked != 0 {
            if lockError == EWOULDBLOCK { return }
            throw Self.message("无法判断这份笔记的 Dou 是否正在运行。")
        }

        let inherited = Self.environment
        var env = Self.launchEnvironment
        // Setting DOU_STATE_DIR also changes the default plugin root. Keep it absent on a normal legacy install.
        if inherited["DOU_STATE_DIR"] != nil || install.state.deletingLastPathComponent().path != Self.files.homeDirectoryForCurrentUser.appending(path: ".local/state/dou").path {
            env["DOU_STATE_DIR"] = install.state.deletingLastPathComponent().path
        }
        if let settings = install.settings {
            if settings.hasKey { env["DOU_API_KEY"] = try Self.readKey(for: install.folder) }
            env["DOU_BASE_URL"] = settings.baseURL
            env["DOU_MODEL"] = settings.model
            env["DOU_HTTP"] = Self.isolated ? inherited["DOU_HTTP"] ?? "127.0.0.1:8686" : "0.0.0.0:8686"
            if Self.isolated {
                if let relay = inherited["DOU_RELAY"], let host = URLComponents(string: relay)?.host?.lowercased(),
                   ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) { env["DOU_RELAY"] = relay }
                env["DOU_LAN"] = inherited["DOU_LAN"]
            } else {
                env["DOU_RELAY"] = "wss://relay.yourdou.com"
                if let name = SCDynamicStoreCopyLocalHostName(nil) as String? { env["DOU_LAN"] = "http://\(name).local:8686" }
            }
        }
        let log = open(install.state.appending(path: "host.log").path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard log >= 0 else { throw Self.message("无法打开 Dou 的运行日志。") }
        let output = FileHandle(fileDescriptor: log, closeOnDealloc: true)
        let process = Process()
        process.executableURL = install.launcher ?? helper
        process.arguments = (install.launcher == nil ? [] : [helper.path]) + [install.state.path, node.path, script.path, install.folder.path]
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        try process.run()
        child = process
    }
}
