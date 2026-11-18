import Darwin
import Foundation

func supervise() throws {
    let args = CommandLine.arguments
    guard args.count == 5 else { throw CocoaError(.fileReadInvalidFileName) }
    let lock = open(args[1] + "/host.lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard lock >= 0 else { throw POSIXError(.EIO) }
    defer { close(lock) }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
        if errno == EWOULDBLOCK { return }
        throw POSIXError(.EIO)
    }
    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    let stopping = DispatchSemaphore(value: 0)
    let changed = DispatchSemaphore(value: 0)
    let handlers = [SIGINT, SIGTERM].map { number in
        let handler = DispatchSource.makeSignalSource(signal: number, queue: .global())
        handler.setEventHandler { stopping.signal(); changed.signal() }
        handler.resume()
        return handler
    }
    defer { for handler in handlers { handler.cancel() } }
    var failures = 0
    while stopping.wait(timeout: .now()) == .timedOut {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: args[2])
        child.arguments = [args[3], "--serve", "--workspace", args[4]]
        child.currentDirectoryURL = URL(fileURLWithPath: args[4])
        let lifetime = Pipe()
        child.standardInput = lifetime
        let finished = DispatchSemaphore(value: 0)
        child.terminationHandler = { _ in finished.signal(); changed.signal() }
        let started = ProcessInfo.processInfo.systemUptime
        try child.run()
        changed.wait()
        try? lifetime.fileHandleForWriting.close()
        if stopping.wait(timeout: .now()) == .success {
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

do {
    try supervise()
} catch {
    FileHandle.standardError.write(Data(("Dou host: " + error.localizedDescription + "\n").utf8))
    exit(1)
}
