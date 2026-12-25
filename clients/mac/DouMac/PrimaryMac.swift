import CryptoKit
import Darwin
import Foundation
import notify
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

    /// The notes are not where this Dou last had them; the owner picks their current place.
    struct NotesMissing: LocalizedError {
        let path: String
        var errorDescription: String? { "找不到笔记文件夹 \(path)。请选择它现在的位置。" }
    }

    private static let files = FileManager.default
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }
    private static var isolated: Bool { environment["DOU_CONFIG_DIR"] != nil || environment["DOU_STATE_DIR"] != nil }
    private static var config: URL {
        environment["DOU_CONFIG_DIR"].map { URL(filePath: $0) } ?? files.homeDirectoryForCurrentUser.appending(path: ".config/dou")
    }
    private static var defaultBase: URL { files.homeDirectoryForCurrentUser.appending(path: ".local/state/dou") }
    private static var base: URL { environment["DOU_STATE_DIR"].map { URL(filePath: $0) } ?? defaultBase }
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
    static var workspace: URL? { (try? installation()).map(notes) }
    static var stateDirectory: URL? { try? installation().state }
    static var managesModelKey: Bool { !files.fileExists(atPath: remote.path) && (try? installation().settings) != nil }
    private var checkedLogin = false
    private(set) var loginNotice: String?
    /// Whether a host is running and watched from here until it ends.
    private var watching = false { didSet { if watching { retry?.cancel() } } }
    private var tried = ContinuousClock.now
    private var pause = Duration.seconds(1)
    private var retry: Task<Void, Never>?
    /// Told that a host that ended was started again, or why it could not be.
    var restarted: ((Error?) -> Void)?

    private static func message(_ text: String, code: Int = 1) -> NSError {
        NSError(domain: "Dou.PrimaryMac", code: code, userInfo: [NSLocalizedDescriptionKey: text])
    }

    // Match src/local.ts exactly, so the Core and the Mac use the same lock and archive.
    private static func workspaceID(_ folder: URL) -> String {
        SHA256.hash(data: Data(folder.path.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    private static func canonicalFolder(_ path: String) -> URL? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return URL(filePath: String(cString: resolved))
    }

    static func selectFolder(_ url: URL) throws -> URL {
        var directory: ObjCBool = false
        guard let folder = canonicalFolder(url.path), files.fileExists(atPath: folder.path, isDirectory: &directory), directory.boolValue,
              files.isReadableFile(atPath: folder.path), files.isWritableFile(atPath: folder.path) else {
            throw message("请选择一个可以读写的笔记文件夹。")
        }
        return folder
    }

    /// Where the notes are now: where the owner last picked them, or the first selection.
    private static func notes(_ install: Installation) -> URL {
        NotesLocation.read(in: install.state).map { URL(filePath: $0.path) } ?? install.folder
    }

    static func notesFolder() throws -> URL {
        let path = notes(try installation()).path
        guard let folder = canonicalFolder(path) else { throw NotesMissing(path: path) }
        return folder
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

    // A Mac set up before Dou.app (the Mac mini) starts through its own launcher, which holds its keys.
    private static func installation() throws -> Installation {
        if let file = [migrated, autostart].first(where: { files.fileExists(atPath: $0.path) }) {
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
            guard lines.count == 5, lines.allSatisfy({ $0.hasPrefix("/") }) else {
                throw message("原来的 Dou 启动配置不完整，请检查 " + file.path)
            }
            let folder = URL(filePath: lines[4])
            let state = URL(filePath: lines[1])
            guard state.lastPathComponent == workspaceID(folder) else { throw message("原来的 Dou 启动配置与笔记记录不一致，请检查 " + file.path) }
            return Installation(folder: folder, state: state, launcher: URL(filePath: lines[0]), settings: nil)
        }
        guard let settings = try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: saved)) else {
            throw message("主 Mac 的设置文件无法读取。请还原 " + saved.path + " 后再重试。")
        }
        let folder = URL(filePath: settings.folder)
        return Installation(folder: folder, state: base.appending(path: workspaceID(folder)), launcher: nil, settings: settings)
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

    // Returning an open descriptor keeps the same lock as both supervisors.
    private static func hostLock(in state: URL) throws -> Int32 {
        for dir in [state.deletingLastPathComponent(), state] {
            try files.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var info = stat()
            guard lstat(dir.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
                  info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { throw message("Dou 的状态文件夹需要仅限当前用户访问。") }
        }
        let fd = open(state.appending(path: "host.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw message("无法打开 Dou 的运行记录。") }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
        let reason = errno
        close(fd)
        throw message(reason == EWOULDBLOCK ? "Dou 仍在运行。请等当前工作结束、原来的 Dou 停下后，再接回笔记。" : "无法锁定 Dou 的运行记录。", code: Int(reason))
    }

    /// Points this Dou at the notes' new place. Its conversation, tasks and pairings stay where they were.
    static func recover(_ folder: URL, authorName: String, authorEmail: String) async throws {
        let role = try roleLock()
        defer { close(role) }
        let install = try installation()
        guard !files.fileExists(atPath: remote.path) else { throw message("这台 Mac 已选择连接已有的 Dou。") }
        let host = try hostLock(in: install.state)
        defer { close(host) }
        // A folder can have been served under its own state before this Mac was set up.
        let otherState = install.state.deletingLastPathComponent().appending(path: workspaceID(folder))
        let otherHost = otherState.path != install.state.path && files.fileExists(atPath: otherState.path) ? try hostLock(in: otherState) : nil
        defer { if let otherHost { close(otherHost) } }
        try await prepareWorkspace(folder, authorName: authorName, authorEmail: authorEmail)
        try NotesLocation(original: install.folder.path, path: folder.path).write(in: install.state)
    }

    static func configure(workspace: URL, apiKey: String, baseURL: String = "", model: String = "",
                          authorName: String = "", authorEmail: String = "") async throws {
        let folder = try selectFolder(workspace)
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
        } else {
            let host = try hostLock(in: base.appending(path: workspaceID(folder)))
            defer { close(host) }
            try await prepareWorkspace(folder, authorName: authorName, authorEmail: authorEmail)
        }
        if !key.isEmpty { try saveKey(key, for: folder) }
        try JSONEncoder().encode(Settings(folder: folder.path, baseURL: endpoint, model: modelName, hasKey: !key.isEmpty))
            .write(to: saved, options: .atomic)
    }

    private static func keyItem(for folder: URL, adding: Bool = false) throws -> [String: Any] {
        var item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: "com.max1874.dou.mac.model",
                                   kSecAttrAccount as String: workspaceID(folder)]
        if isolated {
            // Isolated instances must never search or write the user's login keychain.
            let path = config.appending(path: "provider.keychain-db").path
            var keychain: SecKeychain?
            guard environment["DOU_CONFIG_DIR"] != nil, files.fileExists(atPath: path),
                  SecKeychainOpen(path, &keychain) == errSecSuccess, let keychain else {
                throw message("隔离配置没有可用的专用钥匙串。")
            }
            SecKeychainSetUserInteractionAllowed(false)
            if adding { item[kSecUseKeychain as String] = keychain }
            else { item[kSecMatchSearchList as String] = [keychain] }
        }
        return item
    }

    private static func saveKey(_ key: String, for folder: URL) throws {
        let value = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(try keyItem(for: folder) as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            var added = try keyItem(for: folder, adding: true).merging(value) { _, new in new }
            added[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            added[kSecAttrLabel as String] = "Dou 模型服务"
            status = SecItemAdd(added as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw message("API 密钥未能存入这台 Mac 的钥匙串（\(status)）。") }
    }

    private static func readKey(for folder: URL) throws -> String {
        var item = try keyItem(for: folder)
        item[kSecReturnData as String] = true
        var raw: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &raw) == errSecSuccess, let data = raw as? Data,
              let key = String(data: data, encoding: .utf8) else {
            throw message("Dou 无法读取模型密钥，请解锁这台 Mac 的钥匙串后重试。")
        }
        return key
    }

    private static func restartNotification(for state: URL) -> String {
        "com.max1874.dou.restart." + workspaceID(state)
    }

    /// Saves the key and restarts the Core with it; as after any restart, a task interrupted before it changed anything starts again.
    static func replaceModelKey(_ input: String) throws {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 8192, key.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            throw message("请输入完整的模型密钥。")
        }
        let lock = try roleLock()
        defer { close(lock) }
        let install = try installation()
        guard !files.fileExists(atPath: remote.path), var settings = install.settings else {
            throw message("请在最初配置模型密钥的主 Mac 上更换。")
        }
        try saveKey(key, for: install.folder)
        if !settings.hasKey {
            settings.hasKey = true
            try JSONEncoder().encode(settings).write(to: saved, options: .atomic)
        }
        notify_post(restartNotification(for: install.state))
    }

    // The same signed executable that saved the item reads it for its fixed,
    // bundled Core. The supervisor stays alive when the user closes the app.
    static func superviseSelectedNotes() throws {
        SecKeychainSetUserInteractionAllowed(false)
        let install = try installation()
        let folder = install.folder
        guard !files.fileExists(atPath: remote.path), install.settings != nil,
              install.state.lastPathComponent == workspaceID(folder) else { throw message("这台 Mac 没有选择在本机运行 Dou。") }
        var env = launchEnvironment
        if isolated {
            // A test instance keeps to its own folders and to this Mac: loopback addresses, and a relay only on this Mac.
            env["DOU_STATE_DIR"] = base.path
            env["DOU_HTTP"] = environment["DOU_HTTP"] ?? "127.0.0.1:8686"
            env["DOU_LAN"] = environment["DOU_LAN"]
            if let relay = environment["DOU_RELAY"], let host = URLComponents(string: relay)?.host?.lowercased(),
               ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) { env["DOU_RELAY"] = relay }
        } else {
            env["DOU_HTTP"] = "0.0.0.0:8686"
            env["DOU_RELAY"] = "wss://relay.yourdou.com"
            if let name = SCDynamicStoreCopyLocalHostName(nil) as String? { env["DOU_LAN"] = "http://\(name).local:8686" }
        }
        // Each start reads the settings and key again, so a restart after a new key uses it.
        try supervise(state: install.state.path, node: node.path, script: script.path, workspace: folder.path, environment: { [env] in
            guard let settings = try installation().settings, settings.folder == folder.path else { throw message("主 Mac 的笔记配置已变更。") }
            var current = env
            current["DOU_BASE_URL"] = settings.baseURL
            current["DOU_MODEL"] = settings.model
            current["DOU_API_KEY"] = try settings.hasKey ? readKey(for: folder) : nil
            return current
        }, restartNotification: restartNotification(for: install.state))
    }

    /// Runs this Mac's Dou for as long as the app is open: a host that ends, however it ends, is started again. So whoever
    /// means to stop it quits the app first.
    func start() throws {
        guard !watching else { return }
        tried = .now
        let install = try Self.installation()
        _ = try Self.notesFolder()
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
        // If the previous host already owns this workspace, leave its live work alone and wait for its lock.
        // The helper takes this same lock again before spawning Node, closing the race between starters.
        do { close(try Self.hostLock(in: install.state)) }
        catch let error as NSError where error.domain == "Dou.PrimaryMac" && error.code == Int(EWOULDBLOCK) {
            watching = true
            let path = install.state.appending(path: "host.lock").path
            Thread.detachNewThread {
                let lock = open(path, O_RDWR | O_CLOEXEC | O_NOFOLLOW)
                if lock >= 0 {
                    while flock(lock, LOCK_EX) != 0, errno == EINTR {}
                    close(lock)
                }
                Task { @MainActor in self.hostEnded() }
            }
            return
        }

        var env = Self.launchEnvironment
        // DOU_STATE_DIR also moves the plugin settings, so it is set only for a state outside the default folder.
        let stateBase = install.state.deletingLastPathComponent()
        if stateBase.path != Self.defaultBase.path { env["DOU_STATE_DIR"] = stateBase.path }
        if Self.isolated {
            for key in ["DOU_CONFIG_DIR", "DOU_HTTP", "DOU_RELAY", "DOU_LAN"] { env[key] = Self.environment[key] }
        }
        let log = open(install.state.appending(path: "host.log").path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard log >= 0 else { throw Self.message("无法打开 Dou 的运行日志。") }
        let output = FileHandle(fileDescriptor: log, closeOnDealloc: true)
        let process = Process()
        if let launcher = install.launcher {
            process.executableURL = launcher
            process.arguments = [helper.path, install.state.path, node.path, script.path, install.folder.path]
        } else {
            process.executableURL = Bundle.main.executableURL
            process.arguments = ["--supervise-primary"]
        }
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        process.terminationHandler = { _ in Task { @MainActor in self.hostEnded() } }
        try process.run()
        watching = true
    }

    private func hostEnded() {
        watching = false
        // One that keeps ending soon after it starts is tried less and less often, down to once a minute.
        pause = tried.duration(to: .now) > .seconds(60) ? .seconds(1) : min(pause * 2, .seconds(60))
        retry = Task {
            guard (try? await Task.sleep(for: pause)) != nil else { return }
            do {
                try start()
                restarted?(nil)
            } catch {
                restarted?(error)
                // Missing notes wait for the owner to pick them again.
                if !(error is NotesMissing) { hostEnded() }
            }
        }
    }
}
