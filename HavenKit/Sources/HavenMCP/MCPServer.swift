import Foundation

package struct MCPError: Error, Equatable {
    static let parseError = -32700
    static let invalidRequest = -32600
    static let methodNotFound = -32601
    static let invalidParams = -32602
    static let unsupportedProtocolVersion = -32022

    let code: Int
    let message: String
    var data: JSONValue?
}

enum MCPRequestID: Hashable, Sendable {
    case int(Int)
    case string(String)

    init?(_ value: JSONValue?) {
        switch value {
        case .int(let number): self = .int(number)
        case .string(let text): self = .string(text)
        case .double(let number):
            guard let whole = Int(exactly: number) else {
                return nil
            }
            self = .int(whole)
        default: return nil
        }
    }

    var json: JSONValue {
        switch self {
        case .int(let number): .int(number)
        case .string(let text): .string(text)
        }
    }
}

// The MCP server over one line for each message (stdio). It speaks two forms of the protocol. An
// older client opens with `initialize` (2025-11-25 and before). A newer client (2026-07-28) puts the
// version in `_meta` of each request and can ask `server/discover`.
//
// Each request runs in its own task, so a long wait does not hold back the other requests.
package actor MCPServer {
    package static let newVersions = ["2026-07-28"]
    package static let oldVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    static let versionKey = "io.modelcontextprotocol/protocolVersion"
    static let serverInfoKey = "io.modelcontextprotocol/serverInfo"

    private let handler: any MCPHandler
    private let info: JSONValue
    private let write: @Sendable (Data) async -> Void
    private var running: [MCPRequestID: Task<Void, Never>] = [:]
    private var cancelled: Set<MCPRequestID> = []

    package init(handler: any MCPHandler, name: String, title: String, version: String, write: @escaping @Sendable (Data) async -> Void) {
        self.handler = handler
        info = ["name": .string(name), "title": .string(title), "version": .string(version)]
        self.write = write
    }

    // Reads messages until the input ends. A client can close the input after its last request, so
    // the open requests still get their answer.
    //
    // A new build starts only while no request runs. A request that runs keeps the old process. A line
    // that did not come from the agent for sure gets its answer here: the new build would trust it,
    // because it comes from its own process.
    package func serve(_ input: MCPInput, restart: MCPRestart? = nil) async {
        while let line = await input.nextLine() {
            let isDoubtful = input.openLineIsDoubtful
            if !isDoubtful, running.isEmpty, let restart, restart.isNeeded {
                input.withUnread { restart.run(unread: $0) }
            }
            input.release()
            await receive(line, callsTools: !isDoubtful)
        }
        while let task = running.values.first {
            await task.value
        }
    }

    // Without `callsTools`, the agent gets the answer to call the tool again.
    package func receive(_ line: String, callsTools: Bool = true) async {
        guard !line.allSatisfy(\.isWhitespace) else {
            return
        }
        guard case .object(let fields) = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)) else {
            await send(MCPError(code: MCPError.parseError, message: "The message is not valid JSON."), id: nil)
            return
        }
        guard case .string(let method) = fields["method"] else {
            // An answer of the client. This server sends no requests, so it waits for none.
            if fields["result"] == nil, fields["error"] == nil {
                await send(MCPError(code: MCPError.invalidRequest, message: "The message has no method."), id: MCPRequestID(fields["id"]))
            }
            return
        }
        let params = fields["params"]?.object ?? [:]
        guard let rawID = fields["id"] else {
            if method == "notifications/cancelled", let id = MCPRequestID(params["requestId"]), let task = running[id] {
                cancelled.insert(id)
                task.cancel()
            }
            return
        }
        guard let id = MCPRequestID(rawID) else {
            await send(MCPError(code: MCPError.invalidRequest, message: "The id must be a whole number or a string."), id: nil)
            return
        }
        guard running[id] == nil else {
            await send(MCPError(code: MCPError.invalidRequest, message: "A request with this id still runs."), id: id)
            return
        }

        running[id] = Task {
            let outcome: Result<JSONValue, MCPError>
            do {
                outcome = .success(try await self.answer(method, params, callsTools: callsTools))
            } catch let error as MCPError {
                outcome = .failure(error)
            } catch {
                outcome = .failure(MCPError(code: -32603, message: "\(error)"))
            }
            await self.finish(id, with: outcome)
        }
    }

    private func finish(_ id: MCPRequestID, with outcome: Result<JSONValue, MCPError>) async {
        // A client that cancelled a request expects no answer.
        if cancelled.remove(id) == nil {
            switch outcome {
            case .success(let result): await send(["jsonrpc": "2.0", "id": id.json, "result": result])
            case .failure(let error): await send(error, id: id)
            }
        }
        running[id] = nil
    }

    static let callAgain = "Haven was updated just now. Call this tool again."

    private func answer(_ method: String, _ params: [String: JSONValue], callsTools: Bool) async throws -> JSONValue {
        if method == "initialize" {
            return await initialize(params)
        }
        let newVersion = params["_meta"]?[Self.versionKey]?.text
        if let newVersion, !Self.newVersions.contains(newVersion) {
            throw MCPError(
                code: MCPError.unsupportedProtocolVersion,
                message: "Unsupported protocol version",
                data: ["supported": .array((Self.newVersions + Self.oldVersions.prefix(1)).map(JSONValue.string)), "requested": .string(newVersion)]
            )
        }

        var result: [String: JSONValue]
        switch method {
        case "ping":
            result = [:]
        case "server/discover":
            result = [
                "supportedVersions": .array(Self.newVersions.map(JSONValue.string)),
                "capabilities": ["tools": [:]],
                "instructions": .string(await handler.instructions()),
            ]
        case "tools/list":
            result = ["tools": .array(await handler.tools().map(\.definition))]
        case "tools/call":
            guard case .string(let name) = params["name"] else {
                throw MCPError(code: MCPError.invalidParams, message: "tools/call needs the name of a tool.")
            }
            guard handler.knows(name) else {
                throw MCPError(code: MCPError.invalidParams, message: "Unknown tool: \(name)")
            }
            let given = callsTools ? await handler.call(name, arguments: params["arguments"]?.object ?? [:]) : .error(Self.callAgain)
            result = given.json.object ?? [:]
        default:
            throw MCPError(code: MCPError.methodNotFound, message: "Method not found: \(method)")
        }

        guard newVersion != nil else {
            return .object(result)
        }
        result["resultType"] = "complete"
        result["_meta"] = [Self.serverInfoKey: info]
        // The user can change the access at any moment, so a client must not keep these results.
        if method == "server/discover" || method == "tools/list" {
            result["ttlMs"] = 0
            result["cacheScope"] = "private"
        }
        return .object(result)
    }

    // The client gets the version that it asks for when this server knows it, or else the newest
    // one. The client then decides if it goes on.
    private func initialize(_ params: [String: JSONValue]) async -> JSONValue {
        let asked = params["protocolVersion"]?.text ?? ""
        return [
            "protocolVersion": .string(Self.oldVersions.contains(asked) ? asked : Self.oldVersions[0]),
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": info,
            "instructions": .string(await handler.instructions()),
        ]
    }

    private func send(_ error: MCPError, id: MCPRequestID?) async {
        var body: [String: JSONValue] = ["code": .int(error.code), "message": .string(error.message)]
        body["data"] = error.data
        await send(["jsonrpc": "2.0", "id": id?.json ?? .null, "error": .object(body)])
    }

    private func send(_ message: JSONValue) async {
        guard let data = try? JSONEncoder.mcp.encode(message) else {
            return
        }
        await write(data + [0x0A])
    }
}
