import Darwin
import Dispatch
import Foundation
import notify

struct NotebookBinding: Codable, Equatable {
    struct Identity: Codable, Equatable {
        let volume: String
        let inode: String
        let birth: String
    }

    let original: String
    let path: String
    let identity: Identity

    fileprivate enum Failure: String, LocalizedError {
        case missing = "还没有确认原来的笔记文件夹，请在主 Mac 打开 Dou。"
        case record = "无法读取笔记文件夹的连接记录，请在主 Mac 打开 Dou 查看。"
        case folder = "原来的笔记文件夹已移走或暂时无法读取。请放回文件夹，或在主 Mac 选择它现在的位置。"
        case different = "这里的文件夹和原来选的不同。请在主 Mac 选择原来的笔记文件夹。"
        case identity = "这个位置无法提供可核对的文件夹标识，请在主 Mac 查看笔记位置。"
        var errorDescription: String? { rawValue }
    }

    static func read(in state: URL) throws -> Self? {
        let fd = open(state.appendingPathComponent("notebook.json").path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw Failure.record
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let data = try? FileHandle(fileDescriptor: fd).read(upToCount: 65536), data.count < 65536,
              let binding = try? JSONDecoder().decode(Self.self, from: data) else { throw Failure.record }
        return binding
    }

    func write(in state: URL) throws {
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let temp = state.appendingPathComponent(".notebook-" + UUID().uuidString).path
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(fd); unlink(temp) }
        let file = FileHandle(fileDescriptor: fd)
        try file.write(contentsOf: JSONEncoder().encode(self))
        try file.synchronize()
        guard rename(temp, state.appendingPathComponent("notebook.json").path) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }

    private static func openFolder(_ url: URL) throws -> Int32 {
        let path = url.path
        guard !path.utf8.contains(0), let resolved = realpath(path, nil) else { throw Failure.folder }
        defer { free(resolved) }
        guard String(cString: resolved) == path else { throw Failure.different }
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.folder }
        return fd
    }

    fileprivate static func stillOpen(_ fd: Int32, at url: URL) -> Bool {
        var file = stat(), current = stat()
        return fstat(fd, &file) == 0 && lstat(url.path, &current) == 0 &&
            file.st_dev == current.st_dev && file.st_ino == current.st_ino
    }

    private static func identity(of fd: Int32, at url: URL) throws -> Identity {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_ino != 0 else { throw Failure.identity }
        let birth = info.st_birthtimespec
        let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeSupportsPersistentIDsKey])
        let volume: String
        if values?.volumeSupportsPersistentIDs == true, let uuid = values?.volumeUUIDString.flatMap(UUID.init(uuidString:)),
           birth.tv_sec != 0 || birth.tv_nsec != 0 {
            volume = uuid.uuidString.lowercased()
        } else {
            // Device numbers on volumes without persistent IDs are meaningful only during this boot.
            var bytes = [CChar](repeating: 0, count: 64), size = 64
            guard sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0,
                  let boot = UUID(uuidString: String(cString: bytes)) else { throw Failure.identity }
            volume = "boot:\(boot.uuidString.lowercased()):\(info.st_dev)"
        }
        guard stillOpen(fd, at: url) else { throw Failure.folder }
        return Identity(volume: volume, inode: String(info.st_ino),
                        birth: String(Int64(birth.tv_sec) * 1_000_000_000 + Int64(birth.tv_nsec)))
    }

    static func identity(at url: URL) throws -> Identity {
        let fd = try openFolder(url)
        defer { close(fd) }
        return try identity(of: fd, at: url)
    }

    fileprivate static func openVerified(original: URL, state: URL, allowFirstRun: Bool = false) throws -> (URL, Int32) {
        let binding = try read(in: state)
        let folder: URL
        if let binding {
            guard binding.original == original.path, binding.path.hasPrefix("/"), !binding.path.utf8.contains(0) else {
                throw Failure.record
            }
            folder = URL(fileURLWithPath: binding.path, isDirectory: true)
            guard folder.path == binding.path else { throw Failure.record }
        } else {
            guard allowFirstRun, try FileManager.default.contentsOfDirectory(atPath: state.path)
                .allSatisfy({ $0 == "host.lock" || $0 == "host.log" }) else { throw Failure.missing }
            folder = original
        }
        let fd = try openFolder(folder)
        do {
            let found = try identity(of: fd, at: folder)
            if let binding, found != binding.identity { throw Failure.different }
            return (folder, fd)
        } catch {
            close(fd)
            throw error
        }
    }

    static func verifiedFolder(original: URL, state: URL) throws -> URL {
        let (url, fd) = try openVerified(original: original, state: state)
        close(fd)
        return url
    }
}

/// Both Mac supervisors hold the terminal's lock. Only a fresh primary reads
/// its own Keychain item and sends updates down the child's private lifetime pipe.
func supervise(state: String, node: String, script: String, workspace: String,
               environment: [String: String]? = nil,
               providerKey: (() throws -> (key: String?, revision: String?))? = nil,
               changeNotification: String? = nil) throws {
    let lock = open(state + "/host.lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard lock >= 0 else { throw POSIXError(.EIO) }
    defer { close(lock) }
    func acquire() throws -> Bool {
        if flock(lock, LOCK_EX | LOCK_NB) == 0 { return true }
        if errno == EWOULDBLOCK { return false }
        throw POSIXError(.EIO)
    }
    guard try acquire() else { return }
    let original = URL(fileURLWithPath: workspace), stateURL = URL(fileURLWithPath: state)

    // Only this loop touches the child or reads a credential. The asynchronous
    // callbacks wake it; an update that races a restart is read for the new child.
    let changed = DispatchSemaphore(value: 0)
    let stopping = DispatchSemaphore(value: 0)
    let refresh = DispatchSemaphore(value: 0)
    var token: Int32 = -1
    if let changeNotification {
        let status = notify_register_dispatch(changeNotification, &token, .global()) { @Sendable _ in
            refresh.signal()
            changed.signal()
        }
        guard status == NOTIFY_STATUS_OK else { throw POSIXError(.EIO) }
    }
    defer { if token != -1 { notify_cancel(token) } }

    let handlers = [SIGINT, SIGTERM].map { number in
        signal(number, SIG_IGN)
        let handler = DispatchSource.makeSignalSource(signal: number, queue: .global())
        handler.setEventHandler { @Sendable in stopping.signal(); changed.signal() }
        handler.resume()
        return handler
    }
    defer { for handler in handlers { handler.cancel() } }

    var failures = 0
    while stopping.wait(timeout: .now()) == .timedOut {
        let (folder, fd) = try NotebookBinding.openVerified(original: original, state: stateURL, allowFirstRun: true)
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.rename, .delete, .revoke], queue: .global())
        watcher.setEventHandler { @Sendable in changed.signal() }
        watcher.setCancelHandler { @Sendable in close(fd) }
        watcher.resume()
        defer { watcher.cancel() }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: node)
        child.arguments = [script, "--serve", "--workspace", folder.path]
        child.currentDirectoryURL = folder
        // Legacy launchers export their settings before starting the supervisor.
        var env = environment ?? ProcessInfo.processInfo.environment
        env["DOU_HOST_STATE"] = state
        let lifetime = Pipe()
        let writer = lifetime.fileHandleForWriting
        child.standardInput = lifetime
        var current: (key: String?, revision: String?)?
        if let providerKey {
            // A just-exited Core can close stdin before its termination callback.
            guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw POSIXError(.EIO) }
            do { current = try providerKey() } catch { throw POSIXError(.EACCES) }
            env["DOU_API_KEY"] = current?.key
            env["DOU_KEY_REVISION"] = current?.revision
            env["DOU_KEY_UPDATES"] = "1"
        }
        child.environment = env

        let finished = DispatchSemaphore(value: 0)
        child.terminationHandler = { @Sendable _ in finished.signal(); changed.signal() }
        let started = ProcessInfo.processInfo.systemUptime
        guard NotebookBinding.stillOpen(fd, at: folder) else { throw NotebookBinding.Failure.folder }
        try child.run()
        var stop = false
        var moved = false
        while true {
            // Renaming an ancestor need not post a vnode event on the notebook itself.
            _ = changed.wait(timeout: .now() + .seconds(1))
            moved = !NotebookBinding.stillOpen(fd, at: folder)
            stop = stopping.wait(timeout: .now()) == .success
            if moved || stop || finished.wait(timeout: .now()) == .success { break }
            if refresh.wait(timeout: .now()) == .success, let providerKey {
                do {
                    let latest = try providerKey()
                    if latest.key == current?.key && latest.revision == current?.revision { continue }
                    var message = ["providerKey": latest.key ?? ""]
                    message["revision"] = latest.revision
                    var line = try JSONEncoder().encode(message)
                    line.append(0x0A)
                    try writer.write(contentsOf: line)
                    current = latest
                } catch {
                    if child.isRunning {
                        FileHandle.standardError.write(Data("Dou host: could not update the running model credential.\n".utf8))
                    }
                }
            }
        }
        try? writer.close()
        if moved || stop {
            if moved && child.isRunning { child.terminate() }
            if finished.wait(timeout: .now() + .seconds(3)) == .timedOut && child.isRunning {
                kill(child.processIdentifier, SIGKILL)
            }
            child.waitUntilExit()
            if stop { return }
            // A paired device must reconnect even if the primary window has quit.
            // While the notes are away, release the writer's lock so the owner can confirm a move.
            watcher.cancel()
            guard flock(lock, LOCK_UN) == 0 else { throw POSIXError(.EIO) }
            while true {
                if stopping.wait(timeout: .now() + .seconds(2)) == .success { return }
                guard (try? NotebookBinding.verifiedFolder(original: original, state: stateURL)) != nil else { continue }
                guard try acquire() else { return }
                break
            }
            continue
        }
        child.waitUntilExit()
        if child.terminationStatus == 0 { return }
        failures = ProcessInfo.processInfo.systemUptime - started > 5 ? 1 : failures + 1
        if failures >= 3 { throw CocoaError(.executableLoad) }
        if stopping.wait(timeout: .now() + .milliseconds(350)) == .success { return }
    }
}
