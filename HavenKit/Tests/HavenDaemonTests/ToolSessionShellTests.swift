import Darwin
import Foundation
import HavenAdapters
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// A Claude Code session keeps a terminal after Claude Code left it with no error. From that
// moment it is a terminal session, as a terminal session in which the user started `claude` and
// left it.
struct ToolSessionShellTests {
    // A Haven whose user has a test program with the name `claude`. The program writes a line,
    // reads one line and then ends with the given code.
    private struct WithClaude {
        let haven: TestHaven
        let store: HavenStore
        let engine: HavenEngine
        let project: UUID

        init(exitCode: Int = 0, script: String? = nil) throws {
            haven = try TestHaven()
            let tools = try haven.folder("tools")
            let script = script ?? "echo claude-$((1+1))-runs\nread line\nexit \(exitCode)\n"
            try haven.makeProgram("\(tools)/claude", script: "#!/bin/sh\n\(script)")
            try Data("PATH=\(tools):$PATH\n".utf8).write(to: URL(filePath: "\(haven.userHome)/.profile"))
            store = try haven.store()
            engine = try haven.engine(store)
            project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop")).id
        }

        func start() throws -> SessionID {
            let id = try engine.startSession(project: project, program: .claudeCode, size: haven.size)
            try waitUntilClaudeReads(id)
            return id
        }

        // The login shell reads its start files first. The key for the test program must come
        // after that.
        func waitUntilClaudeReads(_ id: SessionID) throws {
            let socket = haven.paths.socket(for: id)
            let window = try KeeperConnection.open(socket: socket, hello: Hello(kind: .terminal, size: haven.size))
            var text = ""
            let deadline = Date.now.addingTimeInterval(10)
            while !text.contains("claude-2-runs"), Date.now < deadline {
                if case .output(let bytes) = try? window.nextMessage(timeout: 200) {
                    text += String(decoding: bytes, as: UTF8.self)
                }
            }
            try #require(text.contains("claude-2-runs"))
        }

        func leaveClaude(_ id: SessionID) throws {
            try haven.type("\r", in: id)
        }

        func summary(_ id: SessionID) throws -> SessionSummary {
            SessionSummary(try #require(engine.session(id)))
        }
    }

    private static func report(_ state: ReportedState, for id: SessionID, conversation: String? = nil, file: String? = nil) -> SessionReport {
        SessionReport(request: 1, session: id, state: state, tool: "claude-code", process: nil, text: nil, conversation: conversation, conversationFile: file, at: .now)
    }

    @Test func aClaudeCodeSessionKeepsATerminalAfterClaudeCodeLeft() throws {
        let test = try WithClaude()
        defer { test.haven.cleanUp() }
        let id = try test.start()
        let claude = try #require(test.engine.session(id)?.live?.programProcess)
        #expect(try test.summary(id).isOfAnAITool)

        try test.leaveClaude(id)

        #expect(try test.haven.wait(test.engine) { test.store.state.sessions.first?.program == .terminal })
        let session = try #require(test.engine.session(id))
        #expect(session.stored.command == [])
        #expect(session.stored.toolOfTheProgram == nil)
        #expect(session.live?.command == [])
        #expect(session.live?.programProcess != claude)
        #expect(test.store.endedSessions().isEmpty)
        let summary = try test.summary(id)
        #expect(summary.program == .terminal)
        #expect(summary.tool == nil)
        #expect(!summary.isOfAnAITool)
        #expect(summary.state == .terminal)
        #expect(test.haven.storedState()?.sessions.first?.program == .terminal)
    }

    @Test func theClientsHearThatTheSessionIsATerminalNow() throws {
        let test = try WithClaude()
        defer { test.haven.cleanUp() }
        let id = try test.start()
        var changes: [HavenChange] = []
        test.engine.onChange = { changes.append($0) }

        try test.leaveClaude(id)

        #expect(try test.haven.wait(test.engine) { test.store.state.sessions.first?.program == .terminal })
        #expect(changes.contains(.sessionChanged(id)))
        #expect(!changes.contains { if case .sessionEnded = $0 { true } else { false } })
    }

    @Test func theTerminalAfterClaudeCodeEndsAsATerminalSession() throws {
        let test = try WithClaude()
        defer { test.haven.cleanUp() }
        let id = try test.start()
        try test.leaveClaude(id)
        #expect(try test.haven.wait(test.engine) { test.store.state.sessions.first?.program == .terminal })

        try test.haven.type("exit 0\r", in: id)

        #expect(try test.haven.wait(test.engine) { test.store.state.sessions.isEmpty })
        #expect(test.store.endedSessions().isEmpty)
    }

    // A tool that told Haven its conversation and its end leaves a terminal with no tool. The
    // conversation stays known, as in a terminal session in which a tool ran.
    @Test func aToolThatReportedItsEndLeavesATerminalWithNoTool() throws {
        let test = try WithClaude()
        defer { test.haven.cleanUp() }
        let id = try test.start()
        try test.engine.report(Self.report(.started, for: id, conversation: "conversation-1"))
        try test.engine.report(Self.report(.working, for: id))
        #expect(try test.summary(id).state == .working)

        try test.engine.report(Self.report(.ended, for: id))
        try test.leaveClaude(id)

        #expect(try test.haven.wait(test.engine) { test.store.state.sessions.first?.program == .terminal })
        let summary = try test.summary(id)
        #expect(summary.tool == nil)
        #expect(!summary.isOfAnAITool)
        #expect(summary.state == .terminal)
        #expect(test.engine.session(id)?.stored.conversation?.id == "conversation-1")
    }

    // Without the extension of the tool, nothing reports the end of the tool. The keeper sees
    // the end of the program that it started, so the session is a terminal then too.
    @Test func aToolThatReportedNothingLeavesATerminalToo() throws {
        let test = try WithClaude()
        defer { test.haven.cleanUp() }
        let id = try test.start()
        #expect(test.engine.session(id)?.stored.tool == nil)

        try test.leaveClaude(id)

        #expect(try test.haven.wait(test.engine) { test.store.state.sessions.first?.program == .terminal })
        #expect(try !test.summary(id).isOfAnAITool)
    }

    @Test func aToolThatStartsAgainInTheTerminalMakesItASessionOfThatToolAgain() throws {
        let test = try WithClaude()
        defer { test.haven.cleanUp() }
        let id = try test.start()
        try test.leaveClaude(id)
        #expect(try test.haven.wait(test.engine) { test.store.state.sessions.first?.program == .terminal })

        try test.engine.report(Self.report(.started, for: id, conversation: "conversation-2"))

        let summary = try test.summary(id)
        #expect(summary.program == .terminal)
        #expect(summary.tool == "claude-code")
        #expect(summary.isOfAnAITool)
    }

    @Test func aClaudeCodeSessionThatEndsWithAnErrorStillEnds() throws {
        let test = try WithClaude(exitCode: 2)
        defer { test.haven.cleanUp() }
        let id = try test.start()

        try test.leaveClaude(id)

        #expect(try test.haven.wait(test.engine) { !test.store.endedSessions().isEmpty })
        let ended = try #require(test.store.endedSessions().first)
        #expect(ended.id == id)
        #expect(ended.program == .claudeCode)
        #expect(ended.exit?.code == 2)
        #expect(test.store.state.sessions.isEmpty)
        #expect(SessionSummary(ended, live: nil).needsClose)
    }

    @Test func aSessionThatTheUserEndsWhileClaudeCodeRunsStaysInTheHistory() throws {
        let test = try WithClaude(script: "trap 'exit 0' HUP\necho claude-$((1+1))-runs\nwhile :; do sleep 0.1; done\n")
        defer { test.haven.cleanUp() }
        let id = try test.start()

        try test.engine.endSession(id)

        #expect(try test.haven.wait(test.engine) { !test.store.endedSessions().isEmpty })
        let ended = try #require(test.store.endedSessions().first)
        #expect(ended.id == id)
        #expect(ended.program == .claudeCode)
        #expect(ended.exit?.requested == true)
        #expect(SessionSummary(ended, live: nil).isOfAnAITool)
        #expect(test.store.state.sessions.isEmpty)
    }

    // Haven did not run while the tool left. The keeper started the shell by itself, and the
    // next Haven takes the session as the terminal that it is now.
    @Test func aHavenThatStartsAfterClaudeCodeLeftTakesTheSessionAsATerminal() throws {
        let test = try WithClaude()
        defer { test.haven.cleanUp() }
        let id = try test.start()
        try test.engine.save()

        try test.leaveClaude(id)
        #expect(try test.haven.wait { SessionDirectory(paths: test.haven.paths).sessions().first?.command == [] })
        let store = try test.haven.store()
        let later = try test.haven.engine(store)

        let session = try #require(later.session(id))
        #expect(session.stored.program == .terminal)
        #expect(session.stored.command == [])
        #expect(session.live != nil)
        #expect(!SessionSummary(session).isOfAnAITool)
    }

    // The real daemon program, with a client as Portal and a window through the daemon.
    @Test func aClientOfTheDaemonSeesATerminalAfterClaudeCodeLeft() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let tools = try haven.folder("tools")
        try haven.makeProgram("\(tools)/claude", script: "#!/bin/sh\necho claude-$((1+1))-runs\nread line\nexit 0\n")
        try Data("PATH=\(tools):$PATH\n".utf8).write(to: URL(filePath: "\(haven.userHome)/.profile"))
        let daemon = try haven.startDaemon(withTheHomeOfTheTestUser: true)
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let project = try #require(try client.addProject("Shop", folder: haven.folder("user/shop")))
        let id = try #require(try client.startSession(in: project, program: .claudeCode, size: haven.size))
        let started = try #require(try client.session(id))
        #expect(started.program == .claudeCode)
        #expect(started.isOfAnAITool)
        let window = try KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .terminal, size: haven.size))
        #expect(try window.waitForOutput(containing: "claude-2-runs") != nil)

        try window.send(.input(Array("\r".utf8)))

        let terminal = try #require(try client.session(id) { $0.program == .terminal })
        #expect(terminal.command == [])
        #expect(terminal.tool == nil)
        #expect(!terminal.isOfAnAITool)
        #expect(!terminal.isEnded)
        try window.send(.input(Array("echo after-$((1+1))-shell\r".utf8)))
        #expect(try window.waitForOutput(containing: "after-2-shell") != nil)
    }

    @Test func aTerminalSessionAndASessionOfTheHavenToolAskForNoShellAfterTheirProgram() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try haven.launchKeeper(command: ["/bin/sh", "-c", "read line"], in: haven.userHome)
        try engine.refresh()
        #expect(engine.session(id) != nil)

        try haven.type("\r", in: id)

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
    }
}
