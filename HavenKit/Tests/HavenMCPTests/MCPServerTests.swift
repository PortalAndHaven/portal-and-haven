import Foundation
import Synchronization
import Testing
@testable import HavenMCP

private struct TestHandler: MCPHandler {
    func instructions() async -> String {
        "Use the tools."
    }

    func tools() async -> [MCPTool] {
        [
            MCPTool(name: "look", title: "Look", description: "Looks.", inputSchema: ["type": "object"], readOnly: true, destructive: false, openWorld: false),
            MCPTool(name: "remove", title: "Remove", description: "Removes.", inputSchema: ["type": "object"], readOnly: false, destructive: true, openWorld: true),
        ]
    }

    func call(_ name: String, arguments: [String: JSONValue]) async -> MCPToolResult {
        guard name != "wait" else {
            try? await Task.sleep(for: .seconds(60))
            return .error("The call was stopped.")
        }
        guard let value = arguments["value"]?.text else {
            return .error("Give value.")
        }
        return (try? .value(["value": value])) ?? .error("No value.")
    }

    func knows(_ name: String) -> Bool {
        ["look", "remove", "wait"].contains(name)
    }
}

private final class Sent: Sendable {
    private let messages = Mutex<[JSONValue]>([])

    func add(_ data: Data) {
        guard data.last == 0x0A, let message = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            Issue.record("A message must be JSON with one line end.")
            return
        }
        messages.withLock { $0.append(message) }
    }

    var all: [JSONValue] {
        messages.withLock { $0 }
    }

    func answer(_ id: Int) -> JSONValue? {
        all.first { $0["id"]?.int == id }
    }
}

struct MCPServerTests {
    private func server(_ sent: Sent) -> MCPServer {
        MCPServer(handler: TestHandler(), name: "haven", title: "Haven", version: "1.2.3", write: { sent.add($0) })
    }

    // Gives the lines to a server and waits until it answered them all.
    private func answers(to lines: [String]) async -> Sent {
        let sent = Sent()
        let input = MCPInput()
        input.add(Array(lines.map { "\($0)\n" }.joined().utf8))
        input.add([])
        await server(sent).serve(input)
        return sent
    }

    @Test(arguments: [("2025-06-18", "2025-06-18"), ("2099-01-01", "2025-11-25")])
    func anOlderClientGetsItsVersionOrTheNewestOne(asked: String, given: String) async {
        let sent = await answers(to: [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"\#(asked)"}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
        ])

        let result = sent.answer(1)?["result"]
        #expect(sent.all.count == 1)
        #expect(result?["protocolVersion"]?.text == given)
        #expect(result?["serverInfo"] == ["name": "haven", "title": "Haven", "version": "1.2.3"])
        #expect(result?["instructions"]?.text == "Use the tools.")
        #expect(result?["capabilities"]?["tools"] != nil)
    }

    @Test func theListOfToolsTellsWhatAToolCanDo() async {
        let sent = await answers(to: [#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#])

        let tools = sent.answer(1)?["result"]?["tools"]?.array ?? []
        #expect(tools.map { $0["name"]?.text } == ["look", "remove"])
        #expect(tools.first?["annotations"] == ["title": "Look", "readOnlyHint": true, "openWorldHint": false])
        #expect(tools.last?["annotations"] == ["title": "Remove", "readOnlyHint": false, "destructiveHint": true, "openWorldHint": true])
        #expect(sent.answer(1)?["result"]?["resultType"] == nil)
    }

    @Test func aCallGivesItsResultAsTextAndAsAValue() async {
        let sent = await answers(to: [
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"look","arguments":{"value":"a/b"}}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"look"}}"#,
        ])

        #expect(sent.answer(1)?["result"] == ["content": [["type": "text", "text": #"{"value":"a/b"}"#]], "isError": false, "structuredContent": ["value": "a/b"]])
        #expect(sent.answer(2)?["result"] == ["content": [["type": "text", "text": "Give value."]], "isError": true])
    }

    @Test func aNewerClientGetsTheNewForm() async {
        let meta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}"#
        let sent = await answers(to: [
            #"{"jsonrpc":"2.0","id":1,"method":"server/discover","params":{\#(meta)}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{\#(meta)}}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"ping","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2030-01-01"}}}"#,
        ])

        #expect(sent.answer(1)?["result"]?["supportedVersions"] == ["2026-07-28"])
        #expect(sent.answer(1)?["result"]?["_meta"]?["io.modelcontextprotocol/serverInfo"]?["name"] == "haven")
        #expect(sent.answer(2)?["result"]?["resultType"] == "complete")
        #expect(sent.answer(2)?["result"]?["ttlMs"] == 0)
        #expect(sent.answer(3)?["error"]?["code"] == -32022)
    }

    @Test(arguments: [
        (#"{"jsonrpc":"2.0","id":1,"method":"nothing"}"#, -32601),
        (#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"other"}}"#, -32602),
        (#"{"jsonrpc":"2.0","id":1,"method":"tools/call"}"#, -32602),
        (#"{"jsonrpc":"2.0","id":1}"#, -32600),
        (#"{"jsonrpc":"2.0","id":[1],"method":"ping"}"#, -32600),
        ("no json", -32700),
    ])
    func aMessageThatDoesNotFitGivesAnError(line: String, code: Int) async {
        let sent = await answers(to: [line])

        #expect(sent.all.count == 1)
        #expect(sent.all.first?["error"]?["code"]?.int == code)
    }

    @Test func anEmptyLineAndAnAnswerOfTheClientGetNothing() async {
        let sent = await answers(to: ["", "  ", #"{"jsonrpc":"2.0","id":1,"result":{}}"#])

        #expect(sent.all.isEmpty)
    }

    @Test func aLongCallDoesNotHoldBackTheNextOneAndACancelStopsIt() async {
        let sent = await answers(to: [
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"wait"}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"ping"}"#,
            #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#,
        ])

        #expect(sent.all.map { $0["id"]?.int } == [2])
    }

    // MARK: - A new build

    private func file() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "haven-mcp-\(UUID().uuidString)")
        try Data("old".utf8).write(to: file)
        return file
    }

    @Test func aNewBuildGetsEachMessageThatTheOldOneDidNotHandle() async throws {
        let file = try file()
        defer { try? FileManager.default.removeItem(at: file) }
        let given = Mutex<[Data]>([])
        let path = file.path(percentEncoded: false)
        let restart = try #require(MCPRestart(path: path) { _, unread in given.withLock { $0.append(unread) } })
        #expect(!restart.isNeeded)
        try FileManager.default.removeItem(at: file)
        #expect(!restart.isNeeded)
        try Data("new".utf8).write(to: file)
        #expect(restart.isNeeded)

        let sent = Sent()
        let input = MCPInput()
        let lines = [#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#, #"{"jsonrpc":"2.0","id":2,"method":"ping"}"#].map { "\($0)\n" }.joined()
        input.add(Array(lines.utf8))
        input.add([])
        await server(sent).serve(input, restart: restart)

        // The start of the test does nothing, as a new build that does not start. The old process
        // then answers itself, and it does not try the same file again.
        #expect(given.withLock { $0 } == [Data(lines.utf8)])
        #expect(Set(sent.all.map { $0["id"]?.int }) == [1, 2])
        #expect(!restart.isNeeded)
    }

    @Test func theUnreadInputComesFromTheEnvironmentOfTheSameProcess() {
        let bytes = Data("abc".utf8)
        let value = MCPRestart.value(for: bytes, process: 12)

        #expect(MCPRestart.unreadInput(environment: [:]) == .init())
        #expect(MCPRestart.unreadInput(environment: [MCPRestart.variable: value], process: 12) == .init(bytes: bytes, isOfThisProcess: true))
        #expect(MCPRestart.unreadInput(environment: [MCPRestart.variable: value], process: 13) == .init(bytes: bytes, isOfThisProcess: false))
        // A build of before 0.6.1 gives no id.
        #expect(MCPRestart.unreadInput(environment: [MCPRestart.variable: bytes.base64EncodedString()], process: 12) == .init(bytes: bytes, isOfThisProcess: false))
    }

    // The variable can also come from a program that sets the environment of the agent.
    @Test func aCallThatDoesNotComeFromTheAgentForSureDoesNotRun() async {
        let call = { (id: Int) in #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"look","arguments":{"value":"x"}}}"# + "\n" }
        let sent = Sent()
        let input = MCPInput(unread: .init(bytes: Data((call(1) + #"{"jsonrpc":"2.0","id":2,"method":"ping"}"# + "\n").utf8), isOfThisProcess: false))
        input.add(Array(call(3).utf8))
        input.add([])

        await server(sent).serve(input)

        #expect(sent.answer(1)?["result"]?["isError"] == true)
        #expect(sent.answer(1)?["result"]?["content"]?.array?.first?["text"]?.text == MCPServer.callAgain)
        #expect(sent.answer(2)?["result"] != nil)
        #expect(sent.answer(3)?["result"]?["isError"] == false)
    }

    // The new build trusts what this process gives it.
    @Test func aNewBuildDoesNotGetACallThatDoesNotComeFromTheAgentForSure() async throws {
        let file = try file()
        defer { try? FileManager.default.removeItem(at: file) }
        let given = Mutex<[Data]>([])
        let restart = try #require(MCPRestart(path: file.path(percentEncoded: false)) { _, unread in given.withLock { $0.append(unread) } })
        try FileManager.default.removeItem(at: file)
        try Data("new".utf8).write(to: file)
        let call = Data((#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"look"}}"# + "\n").utf8)
        let ping = Data((#"{"jsonrpc":"2.0","id":2,"method":"ping"}"# + "\n").utf8)
        let sent = Sent()
        let input = MCPInput(unread: .init(bytes: call, isOfThisProcess: false))
        input.add(Array(ping))
        input.add([])

        await server(sent).serve(input, restart: restart)

        #expect(!given.withLock { $0 }.contains { $0.range(of: call) != nil })
        #expect(sent.answer(1)?["result"]?["isError"] == true)
        #expect(sent.answer(2)?["result"] != nil)
    }

    @Test func aLineThatArrivesInPiecesIsOneMessage() async {
        let input = MCPInput(unread: .init(bytes: Data("on".utf8)))
        let line = Task { await input.nextLine() }
        input.add(Array("e\ntw".utf8))
        #expect(await line.value == "one")

        let last = Task { await input.nextLine() }
        input.add(Array("o".utf8))
        input.add([])
        #expect(await last.value == "two")
        #expect(await input.nextLine() == nil)
    }
}
