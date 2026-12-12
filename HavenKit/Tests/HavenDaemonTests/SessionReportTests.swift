import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

struct SessionReportTests {
    private static let firstEvent = Date(timeIntervalSince1970: 1_700_000_000)

    private static let firstTool: pid_t = 50_001
    private static let toolInsideTheFirstTool: pid_t = 50_002
    private static let laterTool: pid_t = 50_003

    private func report(
        _ state: ReportedState,
        for id: SessionID,
        tool: String? = "claude-code",
        process: pid_t? = nil,
        text: String? = nil,
        conversation: String? = nil,
        file: String? = nil,
        second: TimeInterval = 0,
        at time: Date? = nil
    ) -> SessionReport {
        SessionReport(
            request: 1,
            session: id,
            state: state,
            tool: tool,
            process: process,
            text: text,
            conversation: conversation,
            conversationFile: file,
            at: time ?? Self.firstEvent.addingTimeInterval(second)
        )
    }

    private func startTerminal(_ engine: HavenEngine, _ store: HavenStore, _ haven: TestHaven) throws -> SessionID {
        try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
    }

    private func processTable(of id: SessionID, _ engine: HavenEngine, tools: [pid_t]) throws -> ProcessTable {
        let program = try #require(engine.session(id)?.live?.programProcess)
        var parents = [program: pid_t(1)]
        for tool in tools {
            parents[tool] = tool == Self.toolInsideTheFirstTool ? Self.firstTool : program
        }
        return ProcessTable(parents: parents)
    }

    private func textOfTheFiles(_ haven: TestHaven) -> String {
        ["state.json", "ended-sessions.jsonl"]
            .compactMap { try? String(contentsOf: haven.paths.support.appending(path: $0), encoding: .utf8) }
            .joined()
    }

    @Test(arguments: [
        (ReportedState.working, SessionActivity.working),
        (ReportedState.needsInput, SessionActivity.needsInput),
        (ReportedState.done, SessionActivity.done),
    ])
    func aReportGivesTheSessionItsActivityAndItsTool(state: ReportedState, activity: SessionActivity) throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)

        try engine.report(report(state, for: id))

        let session = try #require(engine.session(id))
        #expect(session.activity == ToolActivity(activity: activity))
        #expect(session.stored.tool == "claude-code")
        #expect(SessionSummary(session).activity == activity)
        #expect(SessionSummary(session).tool == "claude-code")
    }

    @Test func aSessionWithoutAReportHasNoToolAndNoActivity() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)

        let id = try startTerminal(engine, store, haven)

        let summary = SessionSummary(try #require(engine.session(id)))
        #expect(summary.tool == nil)
        #expect(summary.activity == nil)
        #expect(summary.activityText == nil)
    }

    @Test func startedGivesTheToolAndTheStateFileHasTheConversation() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)

        try engine.report(report(.started, for: id, conversation: "conversation-1", file: "/Users/someone/conversation-1.jsonl"))

        let stored = try #require(haven.storedState()?.sessions.first)
        #expect(stored.tool == "claude-code")
        #expect(stored.conversation == StoredConversation(tool: "claude-code", id: "conversation-1", file: "/Users/someone/conversation-1.jsonl"))
        #expect(engine.session(id)?.activity == nil)
    }

    @Test func theTextOfAQuestionIsInTheMessageForAClientAndInNoFile() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)

        try engine.report(report(.needsInput, for: id, text: "Delete the folder build-output?"))
        try engine.save()

        #expect(SessionSummary(try #require(engine.session(id))).activityText == "Delete the folder build-output?")
        #expect(textOfTheFiles(haven).contains("claude-code"))
        #expect(!textOfTheFiles(haven).contains("build-output"))
    }

    @Test func theTextOfAQuestionGoesWhenTheToolWorksAgain() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.needsInput, for: id, text: "Run the tests?"))

        try engine.report(report(.working, for: id, second: 1))

        #expect(engine.session(id)?.activity == ToolActivity(activity: .working))
    }

    @Test func aLongTextWithMoreLinesIsOneLineOfTheLongestLength() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let text = "First line\n\tsecond line \u{1B}[31m" + String(repeating: "x", count: 300)

        try engine.report(report(.needsInput, for: id, text: text))

        let shown = try #require(engine.session(id)?.activity?.text)
        #expect(shown.hasPrefix("First line second line [31mxxx"))
        #expect(shown.count == SessionReport.longestText)
    }

    @Test func aReportThatIsOlderThanTheLastOneChangesNothing() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.done, for: id, second: 5))

        try engine.report(report(.working, for: id, second: 4))
        try engine.report(report(.ended, for: id, second: 4.999))

        #expect(engine.session(id)?.activity == ToolActivity(activity: .done))
        #expect(engine.session(id)?.stored.tool == "claude-code")
    }

    @Test func twoReportsOfTheSameMomentCountInTheOrderOfTheirArrival() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.working, for: id, second: 5))

        try engine.report(report(.done, for: id, second: 5))

        #expect(engine.session(id)?.activity == ToolActivity(activity: .done))
    }

    @Test func aReportWithATimeInTheFutureDoesNotBlockTheNextReport() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let now = Date.now
        let future = SessionReport(request: 1, session: id, state: .working, at: now.addingTimeInterval(3600))
        let next = SessionReport(request: 2, session: id, state: .done, at: now.addingTimeInterval(1))

        try engine.report(future, now: now)
        try engine.report(next, now: now.addingTimeInterval(1))

        #expect(engine.session(id)?.activity == ToolActivity(activity: .done))
    }

    @Test func aReportForASessionThatHavenDoesNotKnowIsRefused() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)

        #expect(throws: StateError.sessionNotFound) {
            try engine.report(report(.working, for: .random()))
        }
    }

    @Test func aReportForASessionOfTheHavenToolCountsBeforeTheNextLookAtTheRunFolder() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try haven.launchKeeper(in: haven.userHome)
        #expect(engine.session(id) == nil)

        try engine.report(report(.started, for: id, conversation: "conversation-1"))

        let session = try #require(engine.session(id))
        #expect(session.stored.tool == "claude-code")
        #expect(session.stored.conversation?.id == "conversation-1")
    }

    @Test func aToolIdThatIsTooLongIsRefusedAndChangesNothing() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)

        #expect(throws: EngineError.reportTooLong) {
            try engine.report(report(.working, for: id, tool: String(repeating: "t", count: 65)))
        }
        #expect(throws: EngineError.reportTooLong) {
            try engine.report(report(.working, for: id, tool: String(repeating: "é", count: 33)))
        }
        #expect(throws: EngineError.reportTooLong) {
            try engine.report(report(.started, for: id, conversation: String(repeating: "c", count: 257)))
        }
        #expect(throws: EngineError.reportTooLong) {
            try engine.report(report(.started, for: id, conversation: "conversation-1", file: String(repeating: "f", count: 1025)))
        }
        #expect(engine.session(id)?.activity == nil)
        #expect(engine.session(id)?.stored.tool == nil)
    }

    @Test func aReportWithoutAToolKeepsTheToolOfTheSession() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id))

        try engine.report(report(.working, for: id, tool: nil, second: 1))
        try engine.report(report(.done, for: id, tool: "", second: 2))

        #expect(engine.session(id)?.stored.tool == "claude-code")
        #expect(engine.session(id)?.activity == ToolActivity(activity: .done))
    }

    @Test func startedForTheSameConversationKeepsTheActivity() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id, conversation: "conversation-1"))
        try engine.report(report(.working, for: id, second: 1))

        try engine.report(report(.started, for: id, conversation: "conversation-1", second: 2))

        #expect(engine.session(id)?.activity == ToolActivity(activity: .working))
    }

    @Test func startedForANewConversationWaitsForItsFirstPrompt() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id, conversation: "conversation-1"))
        try engine.report(report(.done, for: id, second: 1))

        try engine.report(report(.started, for: id, conversation: "conversation-2", second: 2))

        #expect(engine.session(id)?.activity == nil)
        #expect(engine.session(id)?.stored.tool == "claude-code")
        #expect(haven.storedState()?.sessions.first?.conversation?.id == "conversation-2")
    }

    @Test func aStartThatArrivesAfterTheFirstPromptStillGivesTheConversation() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.working, for: id, second: 1))

        try engine.report(report(.started, for: id, conversation: "conversation-1", file: "/Users/someone/conversation-1.jsonl"))

        #expect(engine.session(id)?.activity == ToolActivity(activity: .working))
        #expect(haven.storedState()?.sessions.first?.conversation == StoredConversation(tool: "claude-code", id: "conversation-1", file: "/Users/someone/conversation-1.jsonl"))
    }

    @Test func anOldStartDoesNotReplaceTheConversationOfTheSession() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id, conversation: "conversation-2", second: 2))

        try engine.report(report(.started, for: id, conversation: "conversation-1"))

        #expect(haven.storedState()?.sessions.first?.conversation?.id == "conversation-2")
    }

    @Test func aStartWithALaterTimeThanTheFirstPromptKeepsTheWork() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let table = try processTable(of: id, engine, tools: [Self.firstTool, Self.laterTool])
        try engine.report(report(.working, for: id, process: Self.firstTool), table: { table })

        try engine.report(report(.started, for: id, process: Self.firstTool, conversation: "conversation-1", second: 1), table: { table })

        #expect(engine.session(id)?.activity == ToolActivity(activity: .working))
        #expect(haven.storedState()?.sessions.first?.conversation?.id == "conversation-1")
    }

    @Test func startedWithoutAConversationForgetsTheConversationBeforeIt() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id, conversation: "conversation-1"))
        try engine.report(report(.done, for: id, second: 1))

        try engine.report(report(.started, for: id, second: 2))

        #expect(engine.session(id)?.activity == nil)
        #expect(haven.storedState()?.sessions.first?.conversation == nil)
    }

    @Test func endedMakesTheSessionATerminalAgainAndKeepsTheConversation() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id, conversation: "conversation-1"))
        try engine.report(report(.needsInput, for: id, text: "Run the tests?", second: 1))

        try engine.report(report(.ended, for: id, second: 2))

        let summary = SessionSummary(try #require(engine.session(id)))
        #expect(summary.tool == nil)
        #expect(summary.activity == nil)
        #expect(summary.activityText == nil)
        #expect(haven.storedState()?.sessions.first?.tool == nil)
        #expect(haven.storedState()?.sessions.first?.conversation?.id == "conversation-1")
    }

    @Test func theCallbackGetsAChangeOnlyWhenAClientSeesADifference() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        var changes: [HavenChange] = []
        engine.onChange = { changes.append($0) }

        try engine.report(report(.started, for: id, conversation: "conversation-1"))
        try engine.report(report(.working, for: id, second: 1))
        try engine.report(report(.working, for: id, second: 2))
        try engine.report(report(.started, for: id, conversation: "conversation-1", second: 3))
        try engine.report(report(.working, for: id, second: 1))
        try engine.report(report(.done, for: id, second: 4))

        #expect(changes == [.sessionChanged(id), .sessionChanged(id), .sessionChanged(id)])
    }

    @Test func aSecondEngineKnowsTheToolAndNotTheActivity() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let first = try haven.engine(store)
        let id = try startTerminal(first, store, haven)
        try first.report(report(.started, for: id, conversation: "conversation-1"))
        try first.report(report(.working, for: id, second: 1))

        let second = try haven.engine(try haven.store())

        let session = try #require(second.session(id))
        #expect(session.stored.tool == "claude-code")
        #expect(session.stored.conversation?.id == "conversation-1")
        #expect(session.activity == nil)
    }

    @Test func aTerminalWithAToolAtItsEndStaysInTheHistory() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id, conversation: "conversation-1"))
        try engine.report(report(.working, for: id, second: 1))

        try haven.type("exit\r", in: id)

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
        let ended = try #require(store.endedSessions().first)
        #expect(ended.id == id)
        #expect(ended.program == .terminal)
        #expect(ended.tool == "claude-code")
        #expect(ended.conversation?.id == "conversation-1")
        #expect(SessionSummary(ended, live: nil).activity == nil)
    }

    @Test func aTerminalWhoseToolLeftBeforeTheUserEndedTheShellIsGone() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id, conversation: "conversation-1"))
        try engine.report(report(.ended, for: id, second: 1))

        try haven.type("exit\r", in: id)

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
        #expect(store.endedSessions().isEmpty)
    }

    @Test func aToolThatLeavesBecauseHavenEndsTheSessionCountsAtTheEnd() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id, conversation: "conversation-1"))

        try engine.endSession(id)
        try engine.report(report(.ended, for: id, at: .now))

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
        let ended = try #require(store.endedSessions().first)
        #expect(ended.tool == "claude-code")
        #expect(ended.conversation?.id == "conversation-1")
    }

    @Test func aToolThatLeftSomeSecondsBeforeHavenEndsTheSessionDoesNotCountAtTheEnd() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id))
        try engine.report(report(.ended, for: id, at: Date.now.addingTimeInterval(-10)))

        try engine.endSession(id)

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
        #expect(store.endedSessions().isEmpty)
    }

    @Test func aSessionThatEndsBecauseItsToolLeftStaysInTheHistory() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try haven.launchKeeper(command: ["/bin/sh", "-c", "read line"], in: haven.userHome)
        try engine.refresh()
        try engine.report(report(.started, for: id, tool: "other-tool", conversation: "conversation-1"))

        try engine.report(report(.ended, for: id, tool: nil, at: .now))
        try haven.type("\r", in: id)

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
        let ended = try #require(store.endedSessions().first)
        #expect(ended.program == .other)
        #expect(ended.exit?.requested == false)
        #expect(ended.tool == "other-tool")
        #expect(ended.conversation?.id == "conversation-1")
    }

    @Test func aLaterReportDoesNotForgetTheToolThatLeftWithTheSession() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let withTheTool = try processTable(of: id, engine, tools: [Self.firstTool])
        let withoutTheTool = try processTable(of: id, engine, tools: [])
        try engine.report(report(.started, for: id, process: Self.firstTool), table: { withTheTool })

        try engine.endSession(id)
        try engine.removeToolsThatAreGone(table: { withoutTheTool })
        try engine.report(report(.ended, for: id, tool: nil, at: .now))

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
        #expect(store.endedSessions().first?.tool == "claude-code")
    }

    @Test func withoutTheProcessesOfTheSessionASecondToolChangesNothing() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let table = try processTable(of: id, engine, tools: [Self.firstTool])
        try engine.report(report(.working, for: id, process: Self.firstTool), table: { table })

        try engine.report(report(.ended, for: id, process: Self.laterTool, second: 1), table: { ProcessTable(parents: [:]) })

        #expect(engine.session(id)?.stored.tool == "claude-code")
        #expect(engine.session(id)?.stored.toolProcess == Self.firstTool)
        #expect(engine.session(id)?.activity == ToolActivity(activity: .working))
    }

    @Test func aLaterReportOfTheSameConversationKeepsItsFile() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id, conversation: "conversation-1", file: "/Users/someone/conversation-1.jsonl"))

        try engine.report(report(.working, for: id, conversation: "conversation-1", second: 1))
        let sameConversation = haven.storedState()?.sessions.first?.conversation
        try engine.report(report(.working, for: id, conversation: "conversation-2", second: 2))

        #expect(sameConversation == StoredConversation(tool: "claude-code", id: "conversation-1", file: "/Users/someone/conversation-1.jsonl"))
        #expect(haven.storedState()?.sessions.first?.conversation == StoredConversation(tool: "claude-code", id: "conversation-2", file: nil))
    }

    @Test func theStateFileHasTheProcessOfAToolOfTheSession() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let table = try processTable(of: id, engine, tools: [Self.firstTool])

        try engine.report(report(.started, for: id, process: Self.firstTool), table: { table })

        #expect(haven.storedState()?.sessions.first?.toolProcess == Self.firstTool)
        #expect(haven.storedState()?.sessions.first?.tool == "claude-code")
    }

    @Test func aProcessThatRunsOutsideTheSessionIsNotKept() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        var table = try processTable(of: id, engine, tools: [])
        table = ProcessTable(parents: table.parents.merging([Self.firstTool: 1]) { $1 })

        try engine.report(report(.working, for: id, process: Self.firstTool), table: { table })

        #expect(engine.session(id)?.stored.tool == "claude-code")
        #expect(engine.session(id)?.stored.toolProcess == nil)
        #expect(engine.session(id)?.activity == ToolActivity(activity: .working))
    }

    @Test func aReportThatArrivesAfterItsToolCrashedChangesNothing() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let withTheTool = try processTable(of: id, engine, tools: [Self.firstTool])
        let withoutTheTool = try processTable(of: id, engine, tools: [])
        try engine.report(report(.working, for: id, process: Self.firstTool), table: { withTheTool })
        try engine.removeToolsThatAreGone(table: { withoutTheTool })

        try engine.report(report(.needsInput, for: id, process: Self.firstTool, second: 1), table: { withoutTheTool })

        #expect(engine.session(id)?.stored.tool == nil)
        #expect(engine.session(id)?.activity == nil)
    }

    @Test func endedOfAToolWhoseProcessIsGoneStillTakesTheToolAway() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let withoutTheTool = try processTable(of: id, engine, tools: [])
        try engine.report(report(.working, for: id))

        try engine.report(report(.ended, for: id, process: Self.firstTool, second: 1), table: { withoutTheTool })

        #expect(engine.session(id)?.stored.tool == nil)
        #expect(engine.session(id)?.activity == nil)
    }

    @Test func aSecondToolChangesNothingWhileTheFirstToolRuns() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let table = try processTable(of: id, engine, tools: [Self.firstTool, Self.toolInsideTheFirstTool, Self.laterTool])
        try engine.report(report(.started, for: id, process: Self.firstTool, conversation: "conversation-1"), table: { table })
        try engine.report(report(.working, for: id, process: Self.firstTool, second: 1), table: { table })

        try engine.report(report(.started, for: id, tool: "other-tool", process: Self.toolInsideTheFirstTool, conversation: "conversation-2", second: 2), table: { table })
        try engine.report(report(.done, for: id, process: Self.toolInsideTheFirstTool, second: 3), table: { table })
        try engine.report(report(.ended, for: id, process: Self.toolInsideTheFirstTool, second: 4), table: { table })
        try engine.report(report(.needsInput, for: id, process: Self.laterTool, second: 5), table: { table })

        let session = try #require(engine.session(id))
        #expect(session.stored.tool == "claude-code")
        #expect(session.stored.toolProcess == Self.firstTool)
        #expect(session.stored.conversation?.id == "conversation-1")
        #expect(session.activity == ToolActivity(activity: .working))
    }

    @Test func aSecondToolDoesNotMakeALaterReportOfTheFirstToolAnOldReport() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let table = try processTable(of: id, engine, tools: [Self.firstTool, Self.toolInsideTheFirstTool])
        try engine.report(report(.working, for: id, process: Self.firstTool), table: { table })
        try engine.report(report(.done, for: id, process: Self.toolInsideTheFirstTool, second: 9), table: { table })

        try engine.report(report(.needsInput, for: id, process: Self.firstTool, second: 1), table: { table })

        #expect(engine.session(id)?.activity == ToolActivity(activity: .needsInput))
    }

    @Test func aDifferentToolTakesTheSessionWhenTheFirstToolIsGone() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let withTheFirstTool = try processTable(of: id, engine, tools: [Self.firstTool])
        let withTheLaterTool = try processTable(of: id, engine, tools: [Self.laterTool])
        try engine.report(report(.working, for: id, process: Self.firstTool), table: { withTheFirstTool })

        try engine.report(report(.started, for: id, tool: "other-tool", process: Self.laterTool, second: 1), table: { withTheLaterTool })

        #expect(engine.session(id)?.stored.tool == "other-tool")
        #expect(engine.session(id)?.stored.toolProcess == Self.laterTool)
        #expect(engine.session(id)?.activity == nil)
    }

    @Test func aSessionLosesAToolWhoseProcessIsGone() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let withTheTool = try processTable(of: id, engine, tools: [Self.firstTool])
        let withoutTheTool = try processTable(of: id, engine, tools: [])
        try engine.report(report(.started, for: id, process: Self.firstTool, conversation: "conversation-1"), table: { withTheTool })
        try engine.report(report(.needsInput, for: id, process: Self.firstTool, text: "Run the tests?", second: 1), table: { withTheTool })
        var changes: [HavenChange] = []
        engine.onChange = { changes.append($0) }

        try engine.removeToolsThatAreGone(table: { withTheTool })
        let whileTheToolRuns = engine.session(id)
        try engine.removeToolsThatAreGone(table: { withoutTheTool })

        #expect(whileTheToolRuns?.stored.tool == "claude-code")
        #expect(whileTheToolRuns?.activity?.activity == .needsInput)
        #expect(engine.session(id)?.activity == nil)
        #expect(haven.storedState()?.sessions.first?.tool == nil)
        #expect(haven.storedState()?.sessions.first?.toolProcess == nil)
        #expect(haven.storedState()?.sessions.first?.conversation?.id == "conversation-1")
        #expect(changes == [.sessionChanged(id)])
    }

    @Test func aListOfProcessesWithoutTheProgramOfTheSessionTakesNoToolAway() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let table = try processTable(of: id, engine, tools: [Self.firstTool])
        try engine.report(report(.working, for: id, process: Self.firstTool), table: { table })

        try engine.removeToolsThatAreGone(table: { ProcessTable(parents: [:]) })

        #expect(engine.session(id)?.stored.tool == "claude-code")
        #expect(engine.session(id)?.activity == ToolActivity(activity: .working))
    }

    @Test func aToolWhoseProcessStopsBecauseHavenEndsTheSessionCountsAtTheEnd() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        let withTheTool = try processTable(of: id, engine, tools: [Self.firstTool])
        let withoutTheTool = try processTable(of: id, engine, tools: [])
        try engine.report(report(.started, for: id, process: Self.firstTool, conversation: "conversation-1"), table: { withTheTool })

        try engine.endSession(id)
        try engine.removeToolsThatAreGone(table: { withoutTheTool })

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
        #expect(store.endedSessions().first?.tool == "claude-code")
    }

    @Test func aCrashedTerminalWithAToolStaysInTheHistoryAfterTheUserClosesIt() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.started, for: id, conversation: "conversation-1"))
        try haven.type("kill -SEGV $$\r", in: id)
        try #require(try haven.wait(engine) { store.endedSessions().map(\.id) == [id] })

        try engine.closeSession(id)

        let closed = try #require(store.endedSessions().first)
        #expect(closed.closedAt != nil)
        #expect(closed.tool == "claude-code")
    }

    private func liveSession(_ stored: StoredSession, activity: SessionActivity?, text: String? = nil) -> SessionInfo {
        SessionInfo(
            id: stored.id,
            name: nil,
            command: [],
            workingDirectory: stored.folder,
            keeperProcess: 100,
            programProcess: 101,
            startedAt: stored.startedAt,
            size: TerminalSize(columns: 80, rows: 24),
            terminalClients: 0,
            title: nil,
            activity: activity,
            activityText: text
        )
    }

    @Test func aSessionWithoutAToolShowsWhatItsTerminalSignalsSay() {
        let stored = StoredSession(id: .random(), project: UUID(), program: .terminal, command: [], folder: "/Users/someone", startedAt: .now)

        let summary = SessionSummary(stored, live: liveSession(stored, activity: .needsInput, text: "The build is ready"))

        #expect(summary.tool == nil)
        #expect(summary.activity == .needsInput)
        #expect(summary.activityText == "The build is ready")
    }

    @Test func theReportsOfAToolWinOverTheTerminalSignals() {
        var stored = StoredSession(id: .random(), project: UUID(), program: .terminal, command: [], folder: "/Users/someone", startedAt: .now)
        stored.tool = "claude-code"
        let live = liveSession(stored, activity: .needsInput, text: "Claude needs your permission")

        let beforeTheFirstPrompt = SessionSummary(stored, live: live)
        let atWork = SessionSummary(stored, live: live, activity: ToolActivity(activity: .working))

        #expect(beforeTheFirstPrompt.activity == nil)
        #expect(beforeTheFirstPrompt.activityText == nil)
        #expect(atWork.activity == .working)
        #expect(atWork.activityText == nil)
    }

    @Test func aReportWithoutAToolAlsoWinsOverTheTerminalSignals() {
        let stored = StoredSession(id: .random(), project: UUID(), program: .terminal, command: [], folder: "/Users/someone", startedAt: .now)
        let live = liveSession(stored, activity: .working)

        let summary = SessionSummary(stored, live: live, activity: ToolActivity(activity: .needsInput, text: "Run the tests?"))

        #expect(summary.activity == .needsInput)
        #expect(summary.activityText == "Run the tests?")
    }

    @Test func aWatcherGetsWhatTheTerminalSignalsOfASessionSay() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let id = try #require(try watcher.startSession(in: home.id, size: haven.size))

        try haven.type("sh -c 'printf \"\\033]9;4;3\\007\"; sleep 2; printf \"\\033]9;4;0\\007\\033]777;notify;Tool;Run the tests?\\007\"; sleep 2'\r", in: id)

        let works = try #require(try watcher.session(id) { $0.activity == .working })
        let calls = try #require(try watcher.session(id) { $0.activity == .needsInput })
        #expect(works.tool == nil)
        #expect(calls.activityText == "Run the tests?")
        #expect(calls.tool == nil)
    }

    private static let progressOn = "printf \"\\033]9;4;3\\007\""
    private static let progressOff = "printf \"\\033]9;4;0\\007\""

    @Test func aToolThatWaitedForTheUserWorksAgainWhenItsTerminalShowsWork() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.needsInput, for: id, text: "Run the tests?"))

        try haven.type("sh -c '\(Self.progressOn); sleep 30'\r", in: id)

        #expect(try haven.wait(engine) { engine.session(id)?.activity == ToolActivity(activity: .working) })
        #expect(engine.session(id)?.stored.tool == "claude-code")
    }

    @Test func onlyTheReportOfTheAnsweredQuestionIsTooLateAfterItsAnswer() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.needsInput, for: id, text: "Run the tests?"))
        try haven.type("sh -c '\(Self.progressOn); sleep 30'\r", in: id)
        #expect(try haven.wait(engine) { engine.session(id)?.activity?.activity == .working })

        try engine.report(report(.needsInput, for: id, text: "Run the tests?", second: 1))
        #expect(engine.session(id)?.activity == ToolActivity(activity: .working))

        try engine.report(report(.needsInput, for: id, text: "Deploy?", second: 2))
        #expect(engine.session(id)?.activity == ToolActivity(activity: .needsInput, text: "Deploy?"))

        try engine.report(report(.needsInput, for: id, text: "Run the tests?", at: .now))
        #expect(engine.session(id)?.activity == ToolActivity(activity: .needsInput, text: "Run the tests?"))
    }

    @Test func aTerminalThatShowsWorkChangesNoOtherStateOfATool() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try engine.report(report(.done, for: id))

        try haven.type("sh -c '\(Self.progressOn); sleep 30'\r", in: id)

        #expect(try haven.wait(engine) { engine.session(id)?.live?.activity == .working })
        #expect(engine.session(id)?.activity == ToolActivity(activity: .done))
    }

    @Test func aTerminalThatStillShowsWorkDoesNotAnswerAQuestion() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try startTerminal(engine, store, haven)
        try haven.type("sh -c '\(Self.progressOn); sleep 2; \(Self.progressOff); sleep 30'\r", in: id)
        #expect(try haven.wait(engine) { engine.session(id)?.live?.activity == .working })

        try engine.report(report(.needsInput, for: id, text: "Run the tests?"))

        #expect(try haven.wait(engine) { engine.session(id)?.live?.activity == .done })
        #expect(engine.session(id)?.activity == ToolActivity(activity: .needsInput, text: "Run the tests?"))
    }

    @Test func aLostSessionOfAToolNeedsACloseAndALostTerminalDoesNot() {
        let lost = StoredSession(id: .random(), project: UUID(), program: .terminal, command: [], folder: "/Users/someone", startedAt: .now)
        var withATool = lost
        withATool.tool = "claude-code"
        var ended = [lost, withATool]
        for index in ended.indices {
            ended[index].endedAt = .now
        }

        let summaries = ended.map { SessionSummary($0, live: nil) }

        #expect(summaries.map(\.wasLost) == [true, true])
        #expect(summaries.map(\.needsClose) == [false, true])
    }

    @Test func aWatcherGetsWhatAToolReports() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let id = try #require(try watcher.startSession(in: home.id, size: haven.size))
        let tool = try haven.client("haven report", app: .tool)

        try tool.send(.report(SessionReport(request: 7, session: id, state: .needsInput, tool: "claude-code", text: "Run the tests?", at: .now)))

        #expect(try tool.done(7) != nil)
        let reported = try #require(try watcher.session(id) { $0.activity == .needsInput })
        #expect(reported.tool == "claude-code")
        #expect(reported.activityText == "Run the tests?")
        let later = try haven.client("later")
        try later.send(.watch)
        #expect(try later.state()?.sessions.first?.activityText == "Run the tests?")
    }

    @Test func aReportForASessionThatIsGoneGetsTheReason() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let tool = try haven.client("haven report", app: .tool)

        try tool.send(.report(SessionReport(request: 7, session: .random(), state: .working, at: .now)))

        #expect(try tool.failure(7)?.reason == "This session no longer exists.")
    }

    @Test func aDeviceCannotReportForASession() throws {
        let test = try DeviceTestHaven()
        defer { test.cleanUp() }
        let paired = try test.pair()
        try paired.client.send(.watch)
        let home = try #require(try paired.client.state()?.projects.first)
        let id = try #require(try paired.client.startSession(in: home.id, size: test.haven.size))

        try paired.client.send(.report(SessionReport(request: 70, session: id, state: .needsInput, tool: "claude-code", text: "Run the tests?", at: .now)))

        #expect(try paired.client.failure(70)?.reason == "Only a program on the Mac with Haven can report for a session.")
        #expect(try paired.client.session(id, seconds: 0.5) { $0.activity != nil } == nil)
    }
}

struct ReportCommandTests {
    private struct Run {
        let output: String
        let errors: String
        let code: Int32
        let seconds: Double
    }

    private func runTool(_ arguments: [String], session: SessionID?, home: HavenPaths) throws -> Run {
        let process = Process()
        process.executableURL = URL(filePath: TestProducts.haven)
        process.arguments = ["report"] + arguments
        process.environment = [
            "PATH": "/usr/bin:/bin",
            HavenVariable.home: home.home.path(percentEncoded: false),
        ].merging(session.map { [HavenVariable.session: $0.rawValue] } ?? [:]) { $1 }
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        let start = Date.now
        try process.run()
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(
            output: String(decoding: outputData, as: UTF8.self),
            errors: String(decoding: errorData, as: UTF8.self),
            code: process.terminationStatus,
            seconds: Date.now.timeIntervalSince(start)
        )
    }

    @Test func theCommandReportsForTheSessionOfItsVariable() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let id = try #require(try watcher.startSession(in: home.id, size: haven.size))

        let started = try runTool(["started", "--tool", "claude-code", "--conversation", "conversation-1", "--conversation-file", "/Users/someone/conversation-1.jsonl"], session: id, home: haven.paths)
        let asked = try runTool(["needs-input", "--text", "Run the tests?"], session: id, home: haven.paths)

        #expect([started.code, asked.code] == [0, 0])
        #expect(started.output + started.errors + asked.output + asked.errors == "")
        let reported = try #require(try watcher.session(id) { $0.activity == .needsInput })
        #expect(reported.tool == "claude-code")
        #expect(reported.activityText == "Run the tests?")
        #expect(haven.storedState()?.sessions.first?.conversation == StoredConversation(tool: "claude-code", id: "conversation-1", file: "/Users/someone/conversation-1.jsonl"))
    }

    @Test func aReportOfTheExtensionOfADifferentHavenChangesNothing() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let id = try #require(try watcher.startSession(in: home.id, size: haven.size))

        let ofTheOtherHaven = try runTool(["needs-input", "--tool", "claude-code", "--haven", HavenVariant.release.extensionName], session: id, home: haven.paths)
        let ofThisHaven = try runTool(["working", "--tool", "claude-code", "--haven", HavenVariant.dev.extensionName], session: id, home: haven.paths)

        #expect([ofTheOtherHaven.code, ofThisHaven.code] == [0, 0])
        #expect(ofTheOtherHaven.output + ofTheOtherHaven.errors + ofThisHaven.output + ofThisHaven.errors == "")
        #expect(try watcher.session(id) { $0.activity == .working } != nil)
        #expect(try watcher.session(id, seconds: 0.5) { $0.activity == .needsInput } == nil)
    }

    @Test func aReportWithAnEarlierTimeThanTheLastOneChangesNothing() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let id = try #require(try watcher.startSession(in: home.id, size: haven.size))

        _ = try runTool(["done", "--at", "1700000005.5"], session: id, home: haven.paths)
        let late = try runTool(["working", "--at", "1700000005.25"], session: id, home: haven.paths)

        #expect(late.code == 0)
        #expect(try watcher.session(id) { $0.activity == .done } != nil)
        #expect(try watcher.session(id, seconds: 0.5) { $0.activity == .working } == nil)
    }

    @Test func aValueThatStartsWithAHyphenIsAValue() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let id = try #require(try watcher.startSession(in: home.id, size: haven.size))

        let run = try runTool(["needs-input", "--tool", "-tool", "--text", "--force push to main?", "--conversation", "-1"], session: id, home: haven.paths)

        #expect(run.code == 0)
        #expect(run.output + run.errors == "")
        let reported = try #require(try watcher.session(id) { $0.activity == .needsInput })
        #expect(reported.tool == "-tool")
        #expect(reported.activityText == "--force push to main?")
        #expect(haven.storedState()?.sessions.first?.conversation?.id == "-1")
    }

    @Test func aTimeThatIsNoNumberCountsAsNow() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let id = try #require(try watcher.startSession(in: home.id, size: haven.size))

        let notANumber = try runTool(["working", "--at", "nan"], session: id, home: haven.paths)
        let endless = try runTool(["done", "--at", "-inf"], session: id, home: haven.paths)
        let veryLarge = try runTool(["needs-input", "--at", "1e306"], session: id, home: haven.paths)

        #expect([notANumber.code, endless.code, veryLarge.code] == [0, 0, 0])
        #expect(notANumber.errors + endless.errors + veryLarge.errors == "")
        #expect(try watcher.session(id) { $0.activity == .working } != nil)
        #expect(try watcher.session(id) { $0.activity == .done } != nil)
        #expect(try watcher.session(id) { $0.activity == .needsInput } != nil)
    }

    @Test func aHavenThatClosesTheConnectionGivesNoLineAndNoError() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let listener = try UnixSocket.listen(at: haven.paths.daemonSocket)
        defer { Descriptor.close(listener) }
        let closing = Background<Bool> {
            guard Descriptor.waitUntilReadable(listener, milliseconds: 5000), let client = try UnixSocket.accept(listener) else {
                return false
            }
            Descriptor.close(client)
            return true
        }

        let run = try runTool(["working", "--tool", "claude-code"], session: .random(), home: haven.paths)

        #expect(try closing.value() == true)
        #expect(run.code == 0)
        #expect(run.output + run.errors == "")
        #expect(run.seconds < 0.9)
    }

    @Test func theCommandGivesTheProcessOfTheTool() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        let home = try #require(try watcher.state()?.projects.first)
        let id = try #require(try watcher.startSession(in: home.id, size: haven.size))
        let shell = try #require(SessionDirectory(paths: haven.paths).sessions().first { $0.id == id }?.programProcess)

        let run = try runTool(["working", "--tool", "claude-code", "--process", String(shell)], session: id, home: haven.paths)

        #expect(run.code == 0)
        #expect(run.errors == "")
        #expect(try watcher.session(id) { $0.activity == .working } != nil)
        #expect(haven.storedState()?.sessions.first?.toolProcess == shell)
    }

    @Test func withoutTheVariableOfASessionTheCommandDoesNothing() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }

        let run = try runTool(["working", "--tool", "claude-code"], session: nil, home: haven.paths)

        #expect(run.code == 0)
        #expect(run.output + run.errors == "")
    }

    @Test func withoutAHavenTheCommandEndsWithNoError() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }

        let run = try runTool(["working", "--tool", "claude-code"], session: .random(), home: haven.paths)

        #expect(run.code == 0)
        #expect(run.output + run.errors == "")
    }

    @Test func aHavenThatDoesNotAnswerHoldsTheCommandForOneSecond() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let silent = try UnixSocket.listen(at: haven.paths.daemonSocket)
        defer { Descriptor.close(silent) }

        let run = try runTool(["working", "--tool", "claude-code"], session: .random(), home: haven.paths)

        #expect(run.code == 0)
        #expect(run.output + run.errors == "")
        #expect(run.seconds >= 0.9)
        #expect(run.seconds < 3)
    }

    @Test func aReportThatHavenRefusesGivesOneLineAndNoError() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }

        let run = try runTool(["working", "--tool", "claude-code"], session: .random(), home: haven.paths)

        #expect(run.code == 0)
        #expect(run.output == "")
        #expect(run.errors == "haven: Haven didn't accept this report. This session no longer exists.\n")
    }

    @Test func aStateThatDoesNotExistIsAnErrorOfTheCommand() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }

        let run = try runTool(["needs_input"], session: .random(), home: haven.paths)

        #expect(run.code != 0)
        #expect(run.errors.contains("needs-input"))
    }
}
