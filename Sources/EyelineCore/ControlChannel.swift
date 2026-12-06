import Foundation

/// The local channel between the running app and `eyeline-mcp`: a Unix domain socket,
/// readable and writable only by the user, carrying one JSON message per line.
///
/// Request: `{"tool": "set_speed", "arguments": {"wpm": 150}}`
/// Response: `{"ok": true, "result": {…}}` or `{"ok": false, "error": "…"}`
public enum ControlChannel {
    /// `~/Library/Application Support/Eyeline/control.sock`, or `$EYELINE_SOCKET`.
    public static var socketPath: String {
        if let override = ProcessInfo.processInfo.environment["EYELINE_SOCKET"], !override.isEmpty {
            return override
        }
        return supportDirectory.appendingPathComponent("control.sock").path
    }

    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Eyeline", isDirectory: true)
    }

    public static func request(tool: String, arguments: JSONValue) -> String {
        JSONValue.object(["tool": .string(tool), "arguments": arguments]).serialized
    }

    public static func response(_ result: MCPToolResult) -> String {
        if result.isError {
            return JSONValue.object(["ok": false, "error": .string(result.text ?? "Unknown error")]).serialized
        }
        var body: [String: JSONValue] = ["ok": true, "result": result.structured]
        if let text = result.text { body["text"] = .string(text) }
        return JSONValue.object(body).serialized
    }

    public static func parseRequest(_ line: String) -> (tool: String, arguments: JSONValue)? {
        guard let value = JSONValue(parsing: line), let tool = value["tool"]?.stringValue else { return nil }
        return (tool, value["arguments"] ?? .object([:]))
    }

    public static func parseResponse(_ line: String) -> MCPToolResult {
        guard let value = JSONValue(parsing: line), let ok = value["ok"]?.boolValue else {
            return .failure("Eyeline sent a reply that could not be understood.")
        }
        if ok {
            return MCPToolResult(value["result"] ?? .null, text: value["text"]?.stringValue)
        }
        return .failure(value["error"]?.stringValue ?? "Eyeline reported an error.")
    }
}

/// Thin wrappers over the POSIX socket calls both ends need.
public enum UnixSocket {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    private static func address(for path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else {
            throw Failure(description: "socket path is too long (\(bytes.count) bytes, limit \(capacity - 1)): \(path)")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        return address
    }

    /// Connects to a listening socket. Returns the file descriptor.
    public static func connect(path: String) throws -> Int32 {
        var address = try address(for: path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure(description: "socket(): \(String(cString: strerror(errno)))") }
        var one: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let status = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard status == 0 else {
            let reason = String(cString: strerror(errno))
            close(descriptor)
            throw Failure(description: "connect(): \(reason)")
        }
        return descriptor
    }

    /// Creates the socket at `path` (replacing a stale one), private to the user.
    public static func listen(path: String) throws -> Int32 {
        var address = try address(for: path)
        let directory = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        unlink(path)

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure(description: "socket(): \(String(cString: strerror(errno)))") }
        // Create the socket file without group/other access from the first instant.
        let previousMask = umask(0o177)
        let status = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        umask(previousMask)
        guard status == 0 else {
            let reason = String(cString: strerror(errno))
            close(descriptor)
            throw Failure(description: "bind(): \(reason)")
        }
        chmod(path, 0o600)
        guard Darwin.listen(descriptor, 8) == 0 else {
            let reason = String(cString: strerror(errno))
            close(descriptor)
            throw Failure(description: "listen(): \(reason)")
        }
        return descriptor
    }

    /// True when the process at the other end runs as the same user.
    public static func peerIsCurrentUser(_ descriptor: Int32) -> Bool {
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(descriptor, &uid, &gid) == 0 && uid == getuid()
    }

    public static func writeAll(_ descriptor: Int32, _ text: String) -> Bool {
        var bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeMutableBytes { buffer in
                Darwin.write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
            }
            if written < 0 {
                if errno == EINTR { continue }
                return false
            }
            offset += written
        }
        return true
    }

    /// Splits a byte stream into lines. Feed it what `read` returns.
    public struct LineBuffer: Sendable {
        private var pending: [UInt8] = []
        /// A single message larger than this is a protocol violation, not a script.
        public static let limit = 32 * 1024 * 1024

        public init() {}

        public var overflowed: Bool { pending.count > Self.limit }

        public mutating func append(_ bytes: UnsafeRawBufferPointer) -> [String] {
            pending.append(contentsOf: bytes)
            var lines: [String] = []
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = String(decoding: pending[..<newline], as: UTF8.self)
                pending.removeSubrange(...newline)
                lines.append(line)
            }
            return lines
        }
    }

    /// Blocks until one full line arrives. Returns nil at end of stream or on error.
    public static func readLine(_ descriptor: Int32, buffer: inout LineBuffer, queued: inout [String]) -> String? {
        while queued.isEmpty {
            var chunk = [UInt8](repeating: 0, count: 65536)
            let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            chunk.withUnsafeBytes { bytes in
                queued.append(contentsOf: buffer.append(UnsafeRawBufferPointer(rebasing: bytes[..<count])))
            }
            if buffer.overflowed { return nil }
        }
        return queued.removeFirst()
    }
}
