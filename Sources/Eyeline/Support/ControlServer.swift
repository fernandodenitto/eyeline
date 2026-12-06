import EyelineCore
import Foundation
import os

/// The app's end of the agent control channel: a Unix domain socket that `eyeline-mcp`
/// connects to. Local only — there is no TCP listener — and limited to the current user
/// twice over: the socket file is mode 0600 and each peer's uid is checked.
///
/// Socket I/O runs on a private queue; every command is executed on the main actor.
nonisolated final class ControlServer: @unchecked Sendable {
    typealias Handler = @MainActor @Sendable (_ tool: String, _ arguments: JSONValue) -> MCPToolResult

    private struct Client {
        var source: DispatchSourceRead
        var buffer = UnixSocket.LineBuffer()
    }

    let path: String
    private let queue = DispatchQueue(label: "app.eyeline.control-channel")
    private let handler: Handler
    private let onClientCountChanged: @MainActor @Sendable (Int) -> Void
    private var listener: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var clients: [Int32: Client] = [:]
    private static let log = Logger(subsystem: "app.eyeline.Eyeline", category: "agents")

    init(path: String = ControlChannel.socketPath, handler: @escaping Handler,
         onClientCountChanged: @escaping @MainActor @Sendable (Int) -> Void) {
        self.path = path
        self.handler = handler
        self.onClientCountChanged = onClientCountChanged
    }

    func start() throws {
        try queue.sync {
            guard listener < 0 else { return }
            let descriptor = try UnixSocket.listen(path: path)
            _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
            listener = descriptor
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptPending() }
            source.setCancelHandler { close(descriptor) }
            acceptSource = source
            source.resume()
            Self.log.info("Control channel listening at \(self.path, privacy: .public)")
        }
    }

    func stop() {
        queue.sync {
            guard listener >= 0 else { return }
            acceptSource?.cancel()
            acceptSource = nil
            listener = -1
            for client in clients.values { client.source.cancel() }
            clients.removeAll()
            unlink(path)
            Self.log.info("Control channel closed")
        }
        notifyCount(0)
    }

    private func acceptPending() {
        while true {
            let descriptor = accept(listener, nil, nil)
            guard descriptor >= 0 else { return }
            guard UnixSocket.peerIsCurrentUser(descriptor) else {
                Self.log.error("Refused a control connection from another user")
                close(descriptor)
                continue
            }
            var one: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.readAvailable(from: descriptor) }
            source.setCancelHandler { close(descriptor) }
            clients[descriptor] = Client(source: source)
            source.resume()
            notifyCount(clients.count)
        }
    }

    private func readAvailable(from descriptor: Int32) {
        guard var client = clients[descriptor] else { return }
        var chunk = [UInt8](repeating: 0, count: 65536)
        let count = chunk.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
        guard count > 0 else {
            drop(descriptor)
            return
        }
        let lines = chunk.withUnsafeBytes { client.buffer.append(UnsafeRawBufferPointer(rebasing: $0[..<count])) }
        guard !client.buffer.overflowed else {
            drop(descriptor)
            return
        }
        clients[descriptor] = client
        for line in lines where !line.isEmpty {
            dispatch(line, replyTo: descriptor)
        }
    }

    private func dispatch(_ line: String, replyTo descriptor: Int32) {
        guard let request = ControlChannel.parseRequest(line) else {
            reply(.failure("Malformed control request."), to: descriptor)
            return
        }
        let handler = self.handler
        // Commands run one at a time on the main actor; replies keep their order.
        DispatchQueue.main.async {
            let result = MainActor.assumeIsolated { handler(request.tool, request.arguments) }
            self.queue.async { self.reply(result, to: descriptor) }
        }
    }

    private func reply(_ result: MCPToolResult, to descriptor: Int32) {
        guard clients[descriptor] != nil else { return }
        if !UnixSocket.writeAll(descriptor, ControlChannel.response(result) + "\n") {
            drop(descriptor)
        }
    }

    private func drop(_ descriptor: Int32) {
        guard let client = clients.removeValue(forKey: descriptor) else { return }
        client.source.cancel()
        notifyCount(clients.count)
    }

    private func notifyCount(_ count: Int) {
        let callback = onClientCountChanged
        DispatchQueue.main.async {
            MainActor.assumeIsolated { callback(count) }
        }
    }
}
