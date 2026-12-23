import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCommands
@testable import HavenCore
@testable import HavenScreen
@testable import HavenWire

// A session that started before the update to the messages of the tool. The tool then acts as a window.
struct OlderKeeperTests {
    private func talk(_ id: String, _ haven: ToolHaven) throws -> SessionTalk {
        SessionTalk(try #require(SessionID(id)), through: .local(haven.paths.daemonSocket), actsAsAWindow: true)
    }

    private func info(_ id: String, _ haven: ToolHaven) -> SessionInfo? {
        SessionDirectory(paths: haven.paths).sessions().first { $0.id.rawValue == id }
    }

    @Test func theToolReadsAndTypesAndLeavesTheSizeAsItIs() async throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = try haven.startTerminal("work", command: "echo first-$((1+1))")
        #expect(try haven.waitForText("first-2", in: id))

        try await talk(id, haven).type(Typing(text: "echo typed-$((1+2)); stty size", keys: [KeyPress(.enter)]))
        #expect(try haven.waitForText("40 120", in: id))
        let text = try await talk(id, haven).text(lines: 100)

        #expect(text.text.contains("first-2"))
        #expect(text.text.contains("typed-3"))
        #expect(try await talk(id, haven).commandRuns() == nil)
        #expect(haven.wait { info(id, haven)?.terminalClients == 0 })
        #expect(info(id, haven)?.size == TerminalSize(columns: 120, rows: 40))
    }

    @Test func aWindowOfTheUserKeepsItsSizeWhileTheToolTypes() async throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }
        let id = try haven.startTerminal("work")
        #expect(try haven.waitForText("$", in: id))
        let size = TerminalSize(columns: 90, rows: 30)
        let window = try KeeperConnection.open(session: #require(SessionID(id)), throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .terminal, size: size))
        #expect(haven.wait { info(id, haven)?.size == size })

        try await talk(id, haven).type(Typing(text: "stty size", keys: [KeyPress(.enter)]))

        #expect(try haven.waitForText("30 90", in: id))
        #expect(info(id, haven)?.size == size)
        #expect(window.session.id.rawValue == id)
    }

    @Test func aSessionThatIsGoneGivesAnError() async throws {
        let haven = try ToolHaven()
        defer { haven.cleanUp() }

        await #expect(throws: (any Error).self) { try await talk("abcd2345", haven).text(lines: 10) }
    }
}
