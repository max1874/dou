import Darwin
import Dispatch
import Foundation
import notify

/// Where the notes are when the owner picked them again after they went missing. The state, history and pairings stay
/// named by the first selection, `original`; src/local.ts reads the same file.
struct NotesLocation: Codable {
    let original: String
    let path: String

    static func read(in state: URL) -> Self? {
        try? JSONDecoder().decode(Self.self, from: Data(contentsOf: state.appendingPathComponent("notebook.json")))
    }

    func write(in state: URL) throws {
        try JSONEncoder().encode(self).write(to: state.appendingPathComponent("notebook.json"), options: .atomic)
    }
}

/// Serves the workspace until stopped, restarting a Core that exits with an error or when `restartNotification` is posted.
/// Both Mac supervisors and the terminal take the same lock, so only one Core serves a workspace. `environment` is read for
/// each start; without it the Core inherits this process's environment, which an external launcher filled.
func supervise(state: String, node: String, script: String, workspace: String,
               environment: (() throws -> [String: String])? = nil, restartNotification: String? = nil) throws {
    let lock = open(state + "/host.lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard lock >= 0 else { throw POSIXError(.EIO) }
    defer { close(lock) }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
        if errno == EWOULDBLOCK { return }
        throw POSIXError(.EIO)
    }
    let stopping = DispatchSemaphore(value: 0)
    let restarting = DispatchSemaphore(value: 0)
    let changed = DispatchSemaphore(value: 0)
    var token: Int32 = -1
    if let restartNotification {
        guard notify_register_dispatch(restartNotification, &token, .global(), { @Sendable _ in
            restarting.signal()
            changed.signal()
        }) == NOTIFY_STATUS_OK else { throw POSIXError(.EIO) }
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
        var env = try environment?() ?? ProcessInfo.processInfo.environment
        env["DOU_HOST_STATE"] = state
        child.environment = env
        // The Core ends when this pipe closes: when the supervisor stops, or dies.
        let lifetime = Pipe()
        child.standardInput = lifetime
        let finished = DispatchSemaphore(value: 0)
        child.terminationHandler = { @Sendable _ in finished.signal(); changed.signal() }
        let started = ProcessInfo.processInfo.systemUptime
        try child.run()
        changed.wait()
        try? lifetime.fileHandleForWriting.close()
        let stop = stopping.wait(timeout: .now()) == .success
        if stop || restarting.wait(timeout: .now()) == .success {
            if finished.wait(timeout: .now() + .seconds(3)) == .timedOut { kill(child.processIdentifier, SIGKILL) }
            child.waitUntilExit()
            if stop { return }
            continue
        }
        child.waitUntilExit()
        if child.terminationStatus == 0 { return }
        failures = ProcessInfo.processInfo.systemUptime - started > 5 ? 1 : failures + 1
        if failures >= 3 { throw CocoaError(.executableLoad) }
        if stopping.wait(timeout: .now() + .milliseconds(350)) == .success { return }
    }
}
