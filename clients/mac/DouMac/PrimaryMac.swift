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
        var keySlot: UUID?
    }

    private struct Installation {
        let folder: URL
        let state: URL
        let launcher: URL?
        let settings: Settings?
    }

    struct SelectedFolder: Equatable {
        let folder: URL
        let identity: NotebookBinding.Identity
    }

    struct FolderChoice {
        let selected: SelectedFolder
        fileprivate let installation: URL
        fileprivate let previous: NotebookBinding?
    }

    struct NotebookUnavailable: LocalizedError {
        let reason: String
        let hasBinding: Bool
        var errorDescription: String? { reason }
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
    static var workspace: URL? {
        guard let install = try? installation() else { return nil }
        if let binding = try? NotebookBinding.read(in: install.state) { return URL(filePath: binding.path) }
        return install.folder
    }
    static var stateDirectory: URL? { try? installation().state }
    static var managesModelKey: Bool { !files.fileExists(atPath: remote.path) && (try? installation().settings) != nil }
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

    static func selectFolder(_ url: URL) throws -> SelectedFolder {
        let folder = try canonicalFolder(url.path)
        var directory: ObjCBool = false
        guard files.fileExists(atPath: folder.path, isDirectory: &directory), directory.boolValue,
              files.isReadableFile(atPath: folder.path), files.isWritableFile(atPath: folder.path) else {
            throw message("请选择一个可以读写的笔记文件夹。")
        }
        return try SelectedFolder(folder: folder, identity: NotebookBinding.identity(at: folder))
    }

    private static func prepareWorkspace(_ folder: URL, identity: NotebookBinding.Identity, authorName: String, authorEmail: String) async throws {
        let executable = node
        let expected = String(decoding: try JSONEncoder().encode(identity), as: UTF8.self)
        let arguments = [script.path, "--prepare-workspace", "--workspace", folder.path, "--expected-notebook=" + expected] +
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
            guard state.lastPathComponent == workspaceID(folder) else { throw message("原来的 Dou 启动配置与笔记记录不一致，请检查 " + file.path) }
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

    // Returning an open descriptor keeps the same lock as the terminal and both supervisors.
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

    static func verifiedWorkspace() throws -> URL {
        let install = try installation()
        do { return try NotebookBinding.verifiedFolder(original: install.folder, state: install.state) }
        catch {
            throw NotebookUnavailable(reason: error.localizedDescription, hasBinding: (try? NotebookBinding.read(in: install.state)) != nil)
        }
    }

    static func chooseFolder(_ url: URL) throws -> FolderChoice {
        let install = try installation()
        return try FolderChoice(selected: selectFolder(url), installation: install.state, previous: NotebookBinding.read(in: install.state))
    }

    static func recover(_ choice: FolderChoice, authorName: String, authorEmail: String) async throws {
        let role = try roleLock()
        defer { close(role) }
        let install = try installation()
        guard !files.fileExists(atPath: remote.path), install.state == choice.installation else {
            throw message("这台 Mac 的 Dou 设置已经改变，请重新打开 Dou。")
        }
        let host = try hostLock(in: install.state)
        defer { close(host) }
        // A folder can have been opened separately from a terminal before this Mac was set up.
        let otherState = install.state.deletingLastPathComponent().appending(path: workspaceID(choice.selected.folder))
        let otherHost = otherState.path != install.state.path && files.fileExists(atPath: otherState.path) ? try hostLock(in: otherState) : nil
        defer { if let otherHost { close(otherHost) } }
        guard try NotebookBinding.read(in: install.state) == choice.previous else {
            throw message("笔记位置已经重新确认过，请重新选择。")
        }
        try await prepareAndBind(choice.selected, install: install, authorName: authorName, authorEmail: authorEmail)
    }

    private static func prepareAndBind(_ selection: SelectedFolder, install: Installation, authorName: String, authorEmail: String) async throws {
        let folder = selection.folder
        func verifySelection() throws {
            guard try selectFolder(folder) == selection else {
                throw message("所选文件夹已经改变。请重新选择，再确认一次。")
            }
        }
        try verifySelection()
        try await prepareWorkspace(folder, identity: selection.identity, authorName: authorName, authorEmail: authorEmail)
        try verifySelection()
        try NotebookBinding(original: install.folder.path, path: folder.path, identity: selection.identity).write(in: install.state)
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
                          authorName: String = "", authorEmail: String = "", selected: SelectedFolder? = nil) async throws {
        let selection = try selectFolder(workspace)
        guard selected == nil || selected == selection else { throw message("所选文件夹已经改变。请重新选择，再启动 Dou。") }
        let folder = selection.folder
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
            _ = try verifiedWorkspace()
        } else {
            let install = Installation(folder: folder, state: base.appending(path: workspaceID(folder)), launcher: nil, settings: nil)
            let host = try hostLock(in: install.state)
            defer { close(host) }
            let hasBinding = try NotebookBinding.read(in: install.state) != nil
            if hasBinding {
                guard try NotebookBinding.verifiedFolder(original: folder, state: install.state).path == folder.path else {
                    throw message("这份 Dou 的笔记已经移到别处，请打开原来配置的主 Mac。")
                }
            }
            let newState = try files.contentsOfDirectory(atPath: install.state.path).allSatisfy { $0 == "host.lock" || $0 == "host.log" }
            // A pre-app terminal can have history without a primary.json or a folder identity.
            // Save the role and let the owner recognize it through the same recovery view as all older installations.
            if hasBinding || newState {
                try await prepareAndBind(selection, install: install, authorName: authorName, authorEmail: authorEmail)
            }
        }
        let settings = Settings(folder: folder.path, baseURL: endpoint, model: modelName, hasKey: !key.isEmpty)
        if key.isEmpty { try JSONEncoder().encode(settings).write(to: saved, options: .atomic) }
        else { _ = try store(key: key, for: folder, settings: settings) }
    }

    private static func keyItem(for folder: URL, slot: UUID?, adding: Bool = false) throws -> [String: Any] {
        let account = workspaceID(folder) + (slot.map { "." + $0.uuidString } ?? "")
        var item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: "com.max1874.dou.mac.model",
                                   kSecAttrAccount as String: account]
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

    // Publish the reference only after its new item exists. Replacing a key must
    // still work when an earlier build's signature owns the old item's ACL.
    private static func store(key: String, for folder: URL, settings: Settings) throws -> UUID {
        let slot = UUID()
        var added = try keyItem(for: folder, slot: slot, adding: true)
        added[kSecValueData as String] = Data(key.utf8)
        added[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        added[kSecAttrLabel as String] = "Dou 模型服务"
        let status = SecItemAdd(added as CFDictionary, nil)
        guard status == errSecSuccess else { throw message("API 密钥未能存入这台 Mac 的钥匙串（\(status)）。") }
        var updated = settings
        updated.keySlot = slot
        updated.hasKey = true
        do { try JSONEncoder().encode(updated).write(to: saved, options: .atomic) }
        catch { removeKey(for: folder, slot: slot); throw error }
        if let previous = settings.keySlot { removeKey(for: folder, slot: previous) }
        return slot
    }

    private static func removeKey(for folder: URL, slot: UUID) {
        guard var item = try? keyItem(for: folder, slot: slot) else { return }
        item[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        SecItemDelete(item as CFDictionary)
    }

    private static func readKey(for folder: URL, slot: UUID?) throws -> String? {
        var item = try keyItem(for: folder, slot: slot)
        item[kSecReturnData as String] = true
        var raw: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &raw)
        if [errSecInteractionNotAllowed, errSecAuthFailed, errSecItemNotFound].contains(status) { return nil }
        guard status == errSecSuccess, let data = raw as? Data, let key = String(data: data, encoding: .utf8) else {
            throw message("Dou 无法读取模型密钥，请解锁这台 Mac 的钥匙串后重试。")
        }
        return key
    }

    private static func keyNotification(for state: URL) -> String {
        "com.max1874.dou.model-key." + workspaceID(state)
    }

    func replaceModelKey(_ input: String) async throws {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 8192, key.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            throw Self.message("请输入完整的模型密钥。")
        }
        let revision: UUID
        let state: URL
        do {
            let lock = try Self.roleLock()
            defer { close(lock) }
            let install = try Self.installation()
            guard !Self.files.fileExists(atPath: Self.remote.path), let settings = install.settings else {
                throw Self.message("请在最初配置模型密钥的主 Mac 上更换。")
            }
            revision = try Self.store(key: key, for: install.folder, settings: settings)
            state = install.state
        }
        try start()
        notify_post(Self.keyNotification(for: state))
        let receipt = state.appending(path: "key-applied")
        for _ in 0..<50 {
            if (try? String(contentsOf: receipt, encoding: .utf8)) == revision.uuidString { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Self.message("新密钥已保存，Dou 还没有载入。若服务在升级前就已运行，请在当前任务结束后重新登录这台主 Mac。")
    }

    // The same signed executable that saved the item reads it for its fixed,
    // bundled Core. The supervisor stays alive when the user closes the app.
    static func superviseSelectedNotes() throws {
        SecKeychainSetUserInteractionAllowed(false)
        let install = try installation()
        let folder = install.folder
        guard !files.fileExists(atPath: remote.path), let settings = install.settings,
              install.state.lastPathComponent == workspaceID(folder) else { throw message("这台 Mac 没有选择在本机运行 Dou。") }
        var env = launchEnvironment
        if isolated { env["DOU_STATE_DIR"] = base.path }
        env["DOU_BASE_URL"] = settings.baseURL
        env["DOU_MODEL"] = settings.model
        env["DOU_HTTP"] = isolated ? environment["DOU_HTTP"] ?? "127.0.0.1:8686" : "0.0.0.0:8686"
        if isolated {
            if let relay = environment["DOU_RELAY"], let host = URLComponents(string: relay)?.host?.lowercased(),
               ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) { env["DOU_RELAY"] = relay }
            env["DOU_LAN"] = environment["DOU_LAN"]
        } else {
            env["DOU_RELAY"] = "wss://relay.yourdou.com"
            if let name = SCDynamicStoreCopyLocalHostName(nil) as String? { env["DOU_LAN"] = "http://\(name).local:8686" }
        }
        try supervise(state: install.state.path, node: node.path, script: script.path, workspace: folder.path, environment: env, providerKey: {
            guard let current = try installation().settings, current.folder == settings.folder else { throw message("主 Mac 的笔记配置已变更。") }
            let key = current.hasKey ? try readKey(for: folder, slot: current.keySlot) : nil
            return (key, key == nil ? nil : current.keySlot?.uuidString)
        }, changeNotification: keyNotification(for: install.state))
    }

    func start() throws {
        let install = try Self.installation()
        _ = try Self.verifiedWorkspace()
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
        // If the terminal or the previous host already owns this workspace, leave its live work alone.
        // The helper takes this same lock again before spawning Node, closing the race between starters.
        do { close(try Self.hostLock(in: install.state)) }
        catch let error as NSError where error.domain == "Dou.PrimaryMac" && error.code == Int(EWOULDBLOCK) { return }

        let inherited = Self.environment
        var env = Self.launchEnvironment
        // Setting DOU_STATE_DIR also changes the default plugin root. Keep it absent on a normal legacy install.
        if inherited["DOU_STATE_DIR"] != nil || install.state.deletingLastPathComponent().path != Self.files.homeDirectoryForCurrentUser.appending(path: ".local/state/dou").path {
            env["DOU_STATE_DIR"] = install.state.deletingLastPathComponent().path
        }
        if install.settings != nil && Self.isolated {
            for key in ["DOU_CONFIG_DIR", "DOU_HTTP", "DOU_RELAY", "DOU_LAN"] { env[key] = inherited[key] }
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
        try process.run()
    }
}
