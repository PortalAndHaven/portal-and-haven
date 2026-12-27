import Foundation

package struct MCPTool: Sendable, Equatable {
    package let name: String
    package let title: String
    package let description: String
    package let inputSchema: JSONValue
    package let readOnly: Bool
    package let destructive: Bool
    package let openWorld: Bool

    package init(name: String, title: String, description: String, inputSchema: JSONValue, readOnly: Bool, destructive: Bool, openWorld: Bool) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = inputSchema
        self.readOnly = readOnly
        self.destructive = destructive
        self.openWorld = openWorld
    }

    var definition: JSONValue {
        var annotations: [String: JSONValue] = ["title": .string(title), "readOnlyHint": .bool(readOnly), "openWorldHint": .bool(openWorld)]
        if !readOnly {
            annotations["destructiveHint"] = .bool(destructive)
        }
        return [
            "name": .string(name),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": .object(annotations),
        ]
    }
}

// The answer of a tool. A result has its JSON as structured content and as text, because some
// clients read only the text. An error is a sentence that says what to do.
package struct MCPToolResult: Sendable, Equatable {
    package let text: String
    package let structured: JSONValue?
    package let isError: Bool

    package static func value(_ value: some Encodable) throws -> MCPToolResult {
        let data = try JSONEncoder.mcp.encode(value)
        return MCPToolResult(text: String(decoding: data, as: UTF8.self), structured: try JSONDecoder().decode(JSONValue.self, from: data), isError: false)
    }

    package static func error(_ message: String) -> MCPToolResult {
        MCPToolResult(text: message, structured: nil, isError: true)
    }

    var json: JSONValue {
        var result: [String: JSONValue] = [
            "content": [["type": "text", "text": .string(text)]],
            "isError": .bool(isError),
        ]
        result["structuredContent"] = structured
        return .object(result)
    }
}

package protocol MCPHandler: Sendable {
    func instructions() async -> String
    func tools() async -> [MCPTool]
    func call(_ name: String, arguments: [String: JSONValue]) async -> MCPToolResult
    // True for each tool, also for one that `tools` does not give now. A call of such a tool gives
    // a result that says why it does not work.
    func knows(_ name: String) -> Bool
}
