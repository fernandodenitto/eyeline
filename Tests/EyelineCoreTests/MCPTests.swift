import Foundation
import Testing
@testable import EyelineCore

@Suite struct JSONValueTests {
    @Test func roundTrip() {
        let text = #"{"a":[1,2.5,true,null,"x\ny"],"b":{"c":false},"n":-3}"#
        let value = JSONValue(parsing: text)
        #expect(value?["a"]?.arrayValue?.count == 5)
        #expect(value?["a"]?.arrayValue?[2] == .bool(true))
        #expect(value?["a"]?.arrayValue?[0] == .number(1))
        #expect(value?["n"]?.intValue == -3)
        #expect(value?.serialized == text)
    }

    @Test func serialisedOutputIsOneLine() {
        let value: JSONValue = ["text": "line one\nline two\r\ttab \u{2028} \"quoted\" \\ \u{01}"]
        #expect(!value.serialized.contains("\n"))
        #expect(JSONValue(parsing: value.serialized) == value)
    }

    @Test func numbersAndInvalidInput() {
        #expect(JSONValue.number(140).serialized == "140")
        #expect(JSONValue.number(0.25).serialized == "0.25")
        #expect(JSONValue.number(.infinity).serialized == "null")
        #expect(JSONValue.number(2.5).intValue == nil)
        #expect(JSONValue(parsing: "{not json") == nil)
        #expect(JSONValue.rounded(1.23456, places: 2) == .number(1.23))
    }
}

@Suite struct MCPServerTests {
    private func makeServer(_ record: @escaping (String, JSONValue) -> Void = { _, _ in }) -> MCPServer {
        MCPServer(name: "eyeline", version: "9.9", instructions: "Test.", tools: ToolCatalog.tools) { name, arguments in
            record(name, arguments)
            if name == "pause" { return .failure("No script is open.") }
            return MCPToolResult(["tool": .string(name), "echo": arguments])
        }
    }

    private func send(_ server: MCPServer, _ json: String) -> JSONValue? {
        server.handle(line: json).flatMap(JSONValue.init(parsing:))
    }

    @Test func legacyHandshakeEchoesAKnownVersion() {
        let reply = send(makeServer(), #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#)
        #expect(reply?["id"] == .number(1))
        #expect(reply?["result"]?["protocolVersion"] == "2025-06-18")
        #expect(reply?["result"]?["serverInfo"]?["name"] == "eyeline")
        #expect(reply?["result"]?["capabilities"]?["tools"] != nil)
        #expect(reply?["result"]?["resultType"] == nil)
    }

    @Test func legacyHandshakeOffersNewestForUnknownVersion() {
        let reply = send(makeServer(), #"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#)
        #expect(reply?["id"] == "a")
        #expect(reply?["result"]?["protocolVersion"] == .string(MCPServer.legacyVersions[0]))
    }

    @Test func notificationsGetNoReply() {
        let server = makeServer()
        #expect(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":3}}"#) == nil)
        #expect(server.handle(line: "   ") == nil)
        #expect(server.handle(line: #"{"jsonrpc":"2.0","id":4,"result":{}}"#) == nil)
    }

    @Test func modernDiscoverAndPerRequestVersion() {
        let server = makeServer()
        let discover = send(server, #"{"jsonrpc":"2.0","id":"d","method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}"#)
        #expect(discover?["result"]?["resultType"] == "complete")
        #expect(discover?["result"]?["supportedVersions"] == ["2026-07-28"])
        #expect(discover?["result"]?["_meta"]?["io.modelcontextprotocol/serverInfo"]?["version"] == "9.9")

        let list = send(server, #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}"#)
        #expect(list?["result"]?["resultType"] == "complete")

        let legacyList = send(server, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        #expect(legacyList?["result"]?["resultType"] == nil)
    }

    @Test func unsupportedVersionListsWhatWeSpeak() {
        let reply = send(makeServer(), #"{"jsonrpc":"2.0","id":7,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2031-01-01"}}}"#)
        #expect(reply?["error"]?["code"] == .number(-32022))
        #expect(reply?["error"]?["data"]?["requested"] == "2031-01-01")
        #expect(reply?["error"]?["data"]?["supported"]?.arrayValue?.contains("2026-07-28") == true)
    }

    @Test func toolListIsCompleteAndWellFormed() {
        let reply = send(makeServer(), #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        let tools = reply?["result"]?["tools"]?.arrayValue ?? []
        #expect(tools.count == ToolCatalog.tools.count)
        let names = tools.compactMap { $0["name"]?.stringValue }
        #expect(Set(names).count == names.count)
        for expected in ["get_state", "get_script", "list_library", "search_script", "play", "pause", "toggle_play",
                         "set_speed", "seek", "next_cue", "previous_cue", "back_paragraph", "restart", "show_prompter",
                         "hide_prompter", "set_appearance", "set_options", "open_folder", "open_script", "next_lesson",
                         "previous_lesson", "set_recorded", "load_text", "get_script_source", "write_script"] {
            #expect(names.contains(expected), "missing tool \(expected)")
        }
        for tool in tools {
            #expect(tool["inputSchema"]?["type"] == "object")
            #expect(tool["inputSchema"]?["additionalProperties"] == false)
            #expect((tool["description"]?.stringValue ?? "").count > 20)
            #expect(tool["annotations"]?["readOnlyHint"]?.boolValue != nil)
            let name = tool["name"]?.stringValue ?? ""
            #expect(name.range(of: "^[a-z_]+$", options: .regularExpression) != nil)
        }
        let write = tools.first { $0["name"] == "write_script" }
        #expect(write?["annotations"]?["destructiveHint"] == true)
        let state = tools.first { $0["name"] == "get_state" }
        #expect(state?["annotations"]?["readOnlyHint"] == true)
    }

    @Test func toolCallReturnsTextAndStructuredContent() {
        var seen: [(String, JSONValue)] = []
        let server = makeServer { seen.append(($0, $1)) }
        let reply = send(server, #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"set_speed","arguments":{"wpm":150}}}"#)
        #expect(seen.count == 1)
        #expect(seen.first?.0 == "set_speed")
        #expect(seen.first?.1["wpm"] == .number(150))
        let result = reply?["result"]
        #expect(result?["isError"] == false)
        #expect(result?["structuredContent"]?["echo"]?["wpm"] == .number(150))
        let text = result?["content"]?.arrayValue?.first?["text"]?.stringValue ?? ""
        #expect(JSONValue(parsing: text) == result?["structuredContent"])
        #expect(result?["content"]?.arrayValue?.first?["type"] == "text")
    }

    @Test func toolFailureIsAResultNotAProtocolError() {
        let reply = send(makeServer(), #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"pause"}}"#)
        #expect(reply?["error"] == nil)
        #expect(reply?["result"]?["isError"] == true)
        #expect(reply?["result"]?["structuredContent"] == nil)
        #expect(reply?["result"]?["content"]?.arrayValue?.first?["text"] == "No script is open.")
    }

    @Test func invalidArgumentsNeverReachTheApp() {
        var calls = 0
        let server = makeServer { _, _ in calls += 1 }
        let cases = [
            #"{"name":"set_speed","arguments":{"wpm":9000}}"#: "at most 400",
            #"{"name":"set_speed","arguments":{"wpm":"fast"}}"#: "must be a number",
            #"{"name":"show_prompter","arguments":{"mode":"sideways"}}"#: "must be one of",
            #"{"name":"search_script","arguments":{}}"#: "missing required argument `query`",
            #"{"name":"play","arguments":{"now":true}}"#: "unknown argument `now`",
            #"{"name":"seek","arguments":{"cue_index":1.5}}"#: "must be an integer",
            #"{"name":"set_recorded","arguments":{"recorded":true,"lessons":["1.1",2]}}"#: "`lessons[1]` must be a string",
            #"{"name":"load_text","arguments":{"markdown":""}}"#: "must not be empty",
        ]
        for (params, expected) in cases {
            let reply = send(server, #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":"# + params + "}")
            let text = reply?["result"]?["content"]?.arrayValue?.first?["text"]?.stringValue ?? ""
            #expect(reply?["result"]?["isError"] == true, "\(params)")
            #expect(text.contains(expected), "\(params) → \(text)")
        }
        #expect(calls == 0)
    }

    @Test func protocolErrors() {
        let server = makeServer()
        #expect(send(server, "{oops")?["error"]?["code"] == .number(-32700))
        #expect(send(server, "[1,2]")?["error"]?["code"] == .number(-32600))
        #expect(send(server, #"{"jsonrpc":"2.0","id":1}"#)?["error"]?["code"] == .number(-32600))
        #expect(send(server, #"{"jsonrpc":"2.0","id":1,"method":"resources/list"}"#)?["error"]?["code"] == .number(-32601))
        #expect(send(server, #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"launch_rocket"}}"#)?["error"]?["code"] == .number(-32602))
        #expect(send(server, #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{}}"#)?["error"]?["code"] == .number(-32602))
        #expect(send(server, #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"play","arguments":[]}}"#)?["error"]?["code"] == .number(-32602))
        #expect(send(server, #"{"jsonrpc":"2.0","id":5,"method":"ping"}"#)?["result"] == .object([:]))
    }

    @Test func everyReplyIsASingleLine() {
        let server = makeServer()
        let reply = server.handle(line: #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"load_text","arguments":{"markdown":"a\n\nb"}}}"#)
        #expect(reply?.contains("\n") == false)
    }
}

@Suite struct ControlChannelTests {
    @Test func requestAndResponseRoundTrip() {
        let line = ControlChannel.request(tool: "seek", arguments: ["slide": 3])
        let parsed = ControlChannel.parseRequest(line)
        #expect(parsed?.tool == "seek")
        #expect(parsed?.arguments["slide"] == .number(3))
        #expect(ControlChannel.parseRequest("nonsense") == nil)

        let ok = ControlChannel.parseResponse(ControlChannel.response(MCPToolResult(["playing": true])))
        #expect(ok.isError == false)
        #expect(ok.structured["playing"] == true)
        let failed = ControlChannel.parseResponse(ControlChannel.response(.failure("Nope.")))
        #expect(failed.isError)
        #expect(failed.text == "Nope.")
        #expect(ControlChannel.parseResponse("garbage").isError)
    }

    @Test func lineBufferSplitsAcrossChunks() {
        var buffer = UnixSocket.LineBuffer()
        func feed(_ text: String) -> [String] {
            Array(text.utf8).withUnsafeBytes { buffer.append($0) }
        }
        #expect(feed("{\"a\":") == [])
        #expect(feed("1}\n{\"b\":2}\n{\"c\"") == ["{\"a\":1}", "{\"b\":2}"])
        #expect(feed(":3}\n") == ["{\"c\":3}"])
    }

    @Test func socketCarriesARequestBothWays() throws {
        let path = NSTemporaryDirectory() + "eyeline-test-\(UUID().uuidString.prefix(8)).sock"
        defer { unlink(path) }
        let listener = try UnixSocket.listen(path: path)
        defer { close(listener) }
        let mode = (try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue
        #expect(mode == 0o600)

        let client = try UnixSocket.connect(path: path)
        defer { close(client) }
        let accepted = accept(listener, nil, nil)
        defer { close(accepted) }
        #expect(accepted >= 0)
        #expect(UnixSocket.peerIsCurrentUser(accepted))

        #expect(UnixSocket.writeAll(client, ControlChannel.request(tool: "get_state", arguments: [:]) + "\n"))
        var buffer = UnixSocket.LineBuffer()
        var queued: [String] = []
        let received = UnixSocket.readLine(accepted, buffer: &buffer, queued: &queued)
        #expect(received.flatMap(ControlChannel.parseRequest)?.tool == "get_state")

        #expect(throws: UnixSocket.Failure.self) {
            _ = try UnixSocket.connect(path: path + ".missing")
        }
    }
}
