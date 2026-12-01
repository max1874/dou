import Darwin
import Foundation
import ServiceManagement

// Opened as an app, at login or by `open`, on a machine that serves a workspace by itself (the Mac mini behind Feishu):
// ~/.config/dou/autostart holds the launcher, state directory, node, client script and workspace, one per line. The app
// keeps itself a login item and becomes the host through the launcher, which adds the keys.
func autostart() throws {
    let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/dou/autostart")
    guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
    let lines = text.split(separator: "\n").map(String.init)
    guard lines.count == 5, let executable = Bundle.main.executablePath else { throw CocoaError(.fileReadCorruptFile) }
    let log = open(lines[1] + "/host.log", O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
    guard log >= 0 else { throw POSIXError(.EIO) }
    dup2(log, STDOUT_FILENO)
    dup2(log, STDERR_FILENO)
    close(log)
    // Serving now matters more than starting at the next login; a refusal is logged.
    if SMAppService.mainApp.status != .enabled {
        do { try SMAppService.mainApp.register() } catch {
            FileHandle.standardError.write(Data(("Dou host: not a login item: " + error.localizedDescription + "\n").utf8))
        }
    }
    let argv = [lines[0], executable] + lines[1...]
    var pointers = argv.map { strdup($0) } + [nil]
    execv(lines[0], &pointers)
    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
}

@main
struct DouHost {
    static func main() {
        do {
            let args = CommandLine.arguments
            if args.count == 1 { try autostart(); return }
            if args.count == 3 && args[1] == "--notebook-identity" {
                let identity = try NotebookBinding.identity(at: URL(fileURLWithPath: args[2], isDirectory: true))
                var json = try JSONEncoder().encode(identity)
                json.append(0x0A)
                FileHandle.standardOutput.write(json)
                return
            }
            guard args.count == 5 else { throw CocoaError(.fileReadInvalidFileName) }
            try supervise(state: args[1], node: args[2], script: args[3], workspace: args[4])
        } catch {
            FileHandle.standardError.write(Data(("Dou host: " + error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}
