import Darwin
import Dispatch
import Foundation
import notify

/// Both Mac supervisors hold the terminal's lock. Only a fresh primary reads
/// its own Keychain item and sends updates down the child's private lifetime pipe.
func supervise(state: String, node: String, script: String, workspace: String,
               environment: [String: String]? = nil,
               providerKey: (() throws -> (key: String?, revision: String?))? = nil,
               changeNotification: String? = nil) throws {
    let lock = open(state + "/host.lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard lock >= 0 else { throw POSIXError(.EIO) }
    defer { close(lock) }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
        if errno == EWOULDBLOCK { return }
        throw POSIXError(.EIO)
    }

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
        let child = Process()
        child.executableURL = URL(fileURLWithPath: node)
        child.arguments = [script, "--serve", "--workspace", workspace]
        child.currentDirectoryURL = URL(fileURLWithPath: workspace)
        // An external launcher exports its settings. On macOS an explicit nil
        // clears that environment; leaving the property unset inherits it.
        if let environment { child.environment = environment }
        let lifetime = Pipe()
        let writer = lifetime.fileHandleForWriting
        child.standardInput = lifetime
        var current: (key: String?, revision: String?)?
        if let providerKey {
            // A just-exited Core can close stdin before its termination callback.
            guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw POSIXError(.EIO) }
            do { current = try providerKey() } catch { throw POSIXError(.EACCES) }
            var env = environment ?? ProcessInfo.processInfo.environment
            env["DOU_API_KEY"] = current?.key
            env["DOU_KEY_REVISION"] = current?.revision
            env["DOU_KEY_UPDATES"] = "1"
            child.environment = env
        }

        let finished = DispatchSemaphore(value: 0)
        child.terminationHandler = { @Sendable _ in finished.signal(); changed.signal() }
        let started = ProcessInfo.processInfo.systemUptime
        try child.run()
        var stop = false
        while true {
            changed.wait()
            stop = stopping.wait(timeout: .now()) == .success
            if stop || finished.wait(timeout: .now()) == .success { break }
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
        if stop {
            if finished.wait(timeout: .now() + .seconds(3)) == .timedOut {
                kill(child.processIdentifier, SIGKILL)
                child.waitUntilExit()
            }
            return
        }
        child.waitUntilExit()
        if child.terminationStatus == 0 { return }
        failures = ProcessInfo.processInfo.systemUptime - started > 5 ? 1 : failures + 1
        if failures >= 3 { throw CocoaError(.executableLoad) }
        if stopping.wait(timeout: .now() + .milliseconds(350)) == .success { return }
    }
}
