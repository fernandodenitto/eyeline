import Foundation

/// One tool an agent can call.
public struct MCPTool: Sendable {
    public var name: String
    public var title: String
    public var description: String
    /// JSON Schema (an object schema) for the arguments.
    public var inputSchema: JSONValue
    /// The tool only reads state.
    public var readOnly: Bool
    /// The tool can overwrite or discard something that cannot be recovered from the app.
    public var destructive: Bool
    /// Calling it twice with the same arguments has the same effect as calling it once.
    public var idempotent: Bool

    public init(name: String, title: String, description: String, inputSchema: JSONValue,
                readOnly: Bool = false, destructive: Bool = false, idempotent: Bool = true) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.readOnly = readOnly
        self.destructive = destructive
        self.idempotent = idempotent
    }

    var json: JSONValue {
        [
            "name": .string(name),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": [
                "title": .string(title),
                "readOnlyHint": .bool(readOnly),
                "destructiveHint": .bool(destructive),
                "idempotentHint": .bool(idempotent),
                // Every tool acts on this Mac only.
                "openWorldHint": false,
            ],
        ]
    }
}

/// What a tool call produced.
public struct MCPToolResult: Sendable, Equatable {
    public var structured: JSONValue
    /// Text for the model. Defaults to the structured value serialised as JSON.
    public var text: String?
    public var isError: Bool

    public init(_ structured: JSONValue, text: String? = nil) {
        self.structured = structured
        self.text = text
        self.isError = false
    }

    /// A failure the model can act on ("no script is open", "wpm must be 40–400").
    public static func failure(_ message: String) -> MCPToolResult {
        var result = MCPToolResult(.null, text: message)
        result.isError = true
        return result
    }
}

/// A hand-written Model Context Protocol server core: JSON-RPC 2.0 in, JSON-RPC 2.0 out,
/// one message per line. It has no I/O of its own, which keeps it testable.
///
/// It serves both protocol eras:
/// - **2026-07-28** ("modern"): no handshake; each request names its version in
///   `_meta`, `server/discover` describes the server, results carry `resultType`.
/// - **2025-11-25 and earlier** ("legacy"): the `initialize` handshake, with the version
///   negotiated there.
public struct MCPServer {
    public static let modernVersions = ["2026-07-28"]
    public static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let versionKey = "io.modelcontextprotocol/protocolVersion"

    public enum ErrorCode {
        public static let parseError = -32700
        public static let invalidRequest = -32600
        public static let methodNotFound = -32601
        public static let invalidParams = -32602
        public static let unsupportedProtocolVersion = -32022
    }

    public let name: String
    public let version: String
    public let instructions: String
    public let tools: [MCPTool]
    private let call: (String, JSONValue) -> MCPToolResult

    public init(name: String, version: String, instructions: String, tools: [MCPTool],
                call: @escaping (String, JSONValue) -> MCPToolResult) {
        self.name = name
        self.version = version
        self.instructions = instructions
        self.tools = tools
        self.call = call
    }

    /// Handles one line from the client. Returns the line to write back, or nil when the
    /// message was a notification (or a blank line) and needs no answer.
    public func handle(line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let message = JSONValue(parsing: trimmed) else {
            return Self.error(id: .null, code: ErrorCode.parseError, message: "Parse error: not valid JSON")
        }
        return handle(message)?.serialized
    }

    public func handle(_ message: JSONValue) -> JSONValue? {
        guard case .object(let object) = message else {
            let detail = message.arrayValue != nil ? "batches are not supported" : "expected a JSON object"
            return Self.errorValue(id: .null, code: ErrorCode.invalidRequest, message: "Invalid request: \(detail)")
        }
        let id = object["id"]
        guard let method = object["method"]?.stringValue else {
            // A response to something we never asked for, or a malformed request.
            if object["result"] != nil || object["error"] != nil { return nil }
            return Self.errorValue(id: id ?? .null, code: ErrorCode.invalidRequest, message: "Invalid request: missing method")
        }
        guard let id, !id.isNull else {
            // Notifications (`notifications/initialized`, `notifications/cancelled`, …).
            return nil
        }
        let params = object["params"] ?? .object([:])

        // Requests that declare a version are modern; without one they are legacy.
        let declared = params["_meta"]?[Self.versionKey]?.stringValue
        var modern = false
        if let declared, method != "initialize" {
            if Self.modernVersions.contains(declared) {
                modern = true
            } else if !Self.legacyVersions.contains(declared) {
                return Self.errorValue(
                    id: id, code: ErrorCode.unsupportedProtocolVersion, message: "Unsupported protocol version",
                    data: [
                        "supported": .array((Self.modernVersions + Self.legacyVersions).map(JSONValue.string)),
                        "requested": .string(declared),
                    ])
            }
        }
        if method == "server/discover" { modern = true }

        switch method {
        case "initialize":
            let requested = params["protocolVersion"]?.stringValue ?? ""
            // Echo the client's version when we speak it, otherwise offer our newest
            // handshake-based one and let the client decide.
            let agreed = Self.legacyVersions.contains(requested) ? requested : Self.legacyVersions[0]
            return Self.result(id: id, [
                "protocolVersion": .string(agreed),
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": serverInfo,
                "instructions": .string(instructions),
            ], modern: false)

        case "server/discover":
            return Self.result(id: id, [
                "supportedVersions": .array(Self.modernVersions.map(JSONValue.string)),
                "capabilities": ["tools": [:]],
                "instructions": .string(instructions),
                "_meta": ["io.modelcontextprotocol/serverInfo": serverInfo],
            ], modern: true)

        case "ping":
            return Self.result(id: id, [:], modern: modern)

        case "tools/list":
            return Self.result(id: id, ["tools": .array(tools.map(\.json))], modern: modern)

        case "tools/call":
            guard let toolName = params["name"]?.stringValue else {
                return Self.errorValue(id: id, code: ErrorCode.invalidParams, message: "Invalid params: tools/call needs a tool name")
            }
            guard let tool = tools.first(where: { $0.name == toolName }) else {
                return Self.errorValue(id: id, code: ErrorCode.invalidParams, message: "Unknown tool: \(toolName)")
            }
            let arguments = params["arguments"] ?? .object([:])
            guard arguments.objectValue != nil else {
                return Self.errorValue(id: id, code: ErrorCode.invalidParams, message: "Invalid params: arguments must be an object")
            }
            // Bad arguments are reported as a tool result, so the model can correct them.
            let outcome: MCPToolResult
            if let problem = SchemaValidator.firstProblem(in: arguments, schema: tool.inputSchema) {
                outcome = .failure("Invalid arguments for \(toolName): \(problem)")
            } else {
                outcome = call(toolName, arguments)
            }
            return Self.result(id: id, Self.toolResult(outcome), modern: modern)

        default:
            return Self.errorValue(id: id, code: ErrorCode.methodNotFound, message: "Method not found: \(method)")
        }
    }

    private var serverInfo: JSONValue {
        ["name": .string(name), "title": "Eyeline", "version": .string(version)]
    }

    static func toolResult(_ outcome: MCPToolResult) -> [String: JSONValue] {
        var result: [String: JSONValue] = [
            "content": [["type": "text", "text": .string(outcome.text ?? outcome.structured.serialized)]],
            "isError": .bool(outcome.isError),
        ]
        if !outcome.isError, !outcome.structured.isNull {
            result["structuredContent"] = outcome.structured
        }
        return result
    }

    private static func result(id: JSONValue, _ body: [String: JSONValue], modern: Bool) -> JSONValue {
        var body = body
        if modern { body["resultType"] = "complete" }
        return ["jsonrpc": "2.0", "id": id, "result": .object(body)]
    }

    static func errorValue(id: JSONValue, code: Int, message: String, data: JSONValue? = nil) -> JSONValue {
        var error: [String: JSONValue] = ["code": .number(Double(code)), "message": .string(message)]
        if let data { error["data"] = data }
        return ["jsonrpc": "2.0", "id": id, "error": .object(error)]
    }

    static func error(id: JSONValue, code: Int, message: String) -> String {
        errorValue(id: id, code: code, message: message).serialized
    }
}

/// Checks arguments against the small subset of JSON Schema the tool catalogue uses:
/// `type`, `properties`, `required`, `additionalProperties: false`, `enum`, `minimum`,
/// `maximum`, `minLength` and array `items`.
public enum SchemaValidator {
    public static func firstProblem(in value: JSONValue, schema: JSONValue, path: String = "") -> String? {
        let label = path.isEmpty ? "arguments" : "`\(path)`"

        if let type = schema["type"]?.stringValue {
            let matches: Bool
            switch type {
            case "object": matches = value.objectValue != nil
            case "array": matches = value.arrayValue != nil
            case "string": matches = value.stringValue != nil
            case "boolean": matches = value.boolValue != nil
            case "number": matches = value.doubleValue != nil
            case "integer": matches = value.intValue != nil
            default: matches = true
            }
            if !matches { return "\(label) must be \(type == "integer" || type == "object" || type == "array" ? "an" : "a") \(type)" }
        }
        if let allowed = schema["enum"]?.arrayValue, !allowed.contains(value) {
            return "\(label) must be one of \(allowed.map(\.serialized).joined(separator: ", "))"
        }
        if let number = value.doubleValue {
            if let minimum = schema["minimum"]?.doubleValue, number < minimum {
                return "\(label) must be at least \(JSONValue.number(minimum).serialized)"
            }
            if let maximum = schema["maximum"]?.doubleValue, number > maximum {
                return "\(label) must be at most \(JSONValue.number(maximum).serialized)"
            }
        }
        if let string = value.stringValue, let minLength = schema["minLength"]?.intValue, string.count < minLength {
            return "\(label) must not be empty"
        }
        if let items = schema["items"], let array = value.arrayValue {
            for (index, element) in array.enumerated() {
                if let problem = firstProblem(in: element, schema: items, path: "\(path)[\(index)]") { return problem }
            }
        }
        if let object = value.objectValue {
            let properties = schema["properties"]?.objectValue ?? [:]
            for key in schema["required"]?.arrayValue?.compactMap(\.stringValue) ?? [] where object[key] == nil {
                return "missing required argument `\(path.isEmpty ? key : path + "." + key)`"
            }
            for key in object.keys.sorted() {
                let childPath = path.isEmpty ? key : path + "." + key
                if let child = properties[key] {
                    if let problem = firstProblem(in: object[key]!, schema: child, path: childPath) { return problem }
                } else if schema["additionalProperties"] == .bool(false) {
                    let known = properties.keys.sorted().joined(separator: ", ")
                    return "unknown argument `\(childPath)`" + (known.isEmpty ? " (this tool takes no arguments)" : " (known: \(known))")
                }
            }
        }
        return nil
    }
}
