import EyelineCore
import Foundation

// eyeline-mcp — a Model Context Protocol server for Eyeline.
//
// An MCP client (Claude Code, Claude Desktop, …) starts this binary and talks JSON-RPC to
// it over stdin/stdout, one message per line. Tool calls are forwarded to the running
// Eyeline app over a Unix domain socket in ~/Library/Application Support/Eyeline. There
// is no network listener anywhere. Diagnostics go to stderr only: stdout carries nothing
// but protocol messages.

func log(_ message: String) {
    FileHandle.standardError.write(Data("eyeline-mcp: \(message)\n".utf8))
}

/// The connection to the app. It is opened on the first tool call, re-opened if the app
/// was restarted, and the app is launched when it is not running.
final class AppBridge {
    private var descriptor: Int32 = -1
    private var buffer = UnixSocket.LineBuffer()
    private var queued: [String] = []
    private let path = ControlChannel.socketPath

    func call(_ tool: String, _ arguments: JSONValue) -> MCPToolResult {
        // One retry: the app may have been quit and reopened since the last call, which
        // leaves us holding a dead socket.
        for attempt in 0..<2 {
            if descriptor < 0 {
                if let problem = connect() { return .failure(problem) }
            }
            if UnixSocket.writeAll(descriptor, ControlChannel.request(tool: tool, arguments: arguments) + "\n"),
               let line = UnixSocket.readLine(descriptor, buffer: &buffer, queued: &queued) {
                return ControlChannel.parseResponse(line)
            }
            log("lost the connection to Eyeline" + (attempt == 0 ? ", reconnecting" : ""))
            disconnect()
        }
        return .failure("Lost the connection to Eyeline while running \(tool). The app may have quit; try again.")
    }

    private func disconnect() {
        if descriptor >= 0 { close(descriptor) }
        descriptor = -1
        buffer = UnixSocket.LineBuffer()
        queued = []
    }

    /// Returns nil on success, or a message for the model.
    private func connect() -> String? {
        if let open = try? UnixSocket.connect(path: path) {
            descriptor = open
            return nil
        }
        if ProcessInfo.processInfo.environment["EYELINE_NO_LAUNCH"] == nil {
            launchApp()
            // The app opens its socket once it has finished launching.
            let deadline = Date().addingTimeInterval(15)
            while Date() < deadline {
                usleep(200_000)
                if let open = try? UnixSocket.connect(path: path) {
                    descriptor = open
                    log("connected to Eyeline")
                    return nil
                }
            }
        }
        return "Eyeline is not reachable. Open the Eyeline app; if it is already open, turn on "
            + "Settings ▸ Agents ▸ \"Let agents control Eyeline\". (Control socket: \(path))"
    }

    private func launchApp() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // -g: do not bring the app to the front; the user may be mid-recording.
        if let bundle = enclosingAppBundle() {
            process.arguments = ["-g", "-a", bundle.path]
            log("starting \(bundle.path)")
        } else {
            process.arguments = ["-g", "-b", EyelineInfo.bundleIdentifier]
            log("starting Eyeline by bundle identifier")
        }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            log("could not start Eyeline: \(error.localizedDescription)")
        }
    }

    /// `…/Eyeline.app` when this binary runs from `…/Eyeline.app/Contents/MacOS/`.
    private func enclosingAppBundle() -> URL? {
        guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        let macOS = executable.deletingLastPathComponent()
        let contents = macOS.deletingLastPathComponent()
        let bundle = contents.deletingLastPathComponent()
        guard macOS.lastPathComponent == "MacOS", contents.lastPathComponent == "Contents",
              bundle.pathExtension == "app" else { return nil }
        return bundle
    }
}

if CommandLine.arguments.contains("--version") {
    print("eyeline-mcp \(EyelineInfo.version)")
    exit(0)
}
if CommandLine.arguments.contains("--help") || CommandLine.arguments.contains("-h") {
    print("""
    eyeline-mcp \(EyelineInfo.version) — MCP server for the Eyeline teleprompter.

    Started by an MCP client; speaks JSON-RPC 2.0 over stdin/stdout (one message per line)
    and forwards tool calls to the running Eyeline app.

      claude mcp add eyeline -- "/path/to/Eyeline.app/Contents/MacOS/eyeline-mcp"

    Environment:
      EYELINE_SOCKET     control socket path (default: ~/Library/Application Support/Eyeline/control.sock)
      EYELINE_NO_LAUNCH  set to keep eyeline-mcp from starting the app
    """)
    exit(0)
}

signal(SIGPIPE, SIG_IGN)
let bridge = AppBridge()
let server = MCPServer(
    name: ToolCatalog.serverName, version: EyelineInfo.version,
    instructions: ToolCatalog.instructions, tools: ToolCatalog.tools
) { tool, arguments in
    bridge.call(tool, arguments)
}

log("ready (\(ToolCatalog.tools.count) tools)")
while let line = readLine(strippingNewline: true) {
    if let reply = server.handle(line: line) {
        FileHandle.standardOutput.write(Data((reply + "\n").utf8))
    }
}
// stdin closed: the client is done with us.
exit(0)
