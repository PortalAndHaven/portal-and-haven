import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// Claude Code can move the conversation of a session to a process outside that session. These tests
// give the reports as Claude Code 2.1.358 makes them.
struct BackgroundConversationTests {
    private static let firstEvent = Date(timeIntervalSince1970: 1_700_000_000)
    private static let toolInTheSession: pid_t = 50_001
    private static let background: pid_t = 60_001
    private static let laterBackground: pid_t = 60_002
    private static let job = "1ebb2a39"

    // One session with a Claude Code that has the conversation "before".
    private final class Session {
        let haven: TestHaven
        let store: HavenStore
        let engine: HavenEngine
        let id: SessionID
        private let program: pid_t
        private var second: TimeInterval = 0
        // The processes in the background that run now.
        var running: Set<pid_t> = [BackgroundConversationTests.background]
        var toolRuns = true

        init() throws {
            haven = try TestHaven()
            store = try haven.store()
            engine = try haven.engine(store)
            id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
            program = try #require(engine.session(id)?.live?.programProcess)
            try tell(.started, conversation: "before")
        }

        var table: ProcessTable {
            var parents = [program: pid_t(1)]
            for process in running {
                parents[process] = 1
            }
            parents[BackgroundConversationTests.toolInTheSession] = toolRuns ? program : nil
            return ProcessTable(parents: parents)
        }

        var activity: ToolActivity? { engine.session(id)?.activity }
        var stored: StoredSession? { engine.session(id)?.stored }

        // The Claude Code in the session.
        func tell(_ state: ReportedState, conversation: String? = nil) throws {
            second += 1
            try engine.report(
                SessionReport(
                    request: 1,
                    session: id,
                    state: state,
                    tool: "claude-code",
                    process: BackgroundConversationTests.toolInTheSession,
                    conversation: conversation,
                    at: BackgroundConversationTests.firstEvent.addingTimeInterval(second)
                ),
                table: { table }
            )
        }

        // The Claude Code in the background.
        func tellFromTheBackground(
            _ state: ReportedState,
            job: String = BackgroundConversationTests.job,
            movedFrom: String? = nil,
            process: pid_t = BackgroundConversationTests.background,
            text: String? = nil,
            conversation: String? = nil,
            at time: Date? = nil
        ) throws {
            second += 1
            try engine.report(
                SessionReport(
                    request: 1,
                    session: nil,
                    background: job,
                    movedFrom: movedFrom,
                    state: state,
                    tool: "claude-code",
                    process: process,
                    text: text,
                    conversation: conversation,
                    at: time ?? BackgroundConversationTests.firstEvent.addingTimeInterval(second)
                ),
                table: { table }
            )
        }

        func move() throws {
            try tellFromTheBackground(.started, movedFrom: "before")
        }
    }

    @Test func aConversationThatMovesDuringItsWorkKeepsWorkingUntilTheBackgroundIsDone() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.tell(.working)

        try session.move()
        let afterTheMove = session.activity
        try session.tellFromTheBackground(.done, conversation: "after")

        #expect(afterTheMove == ToolActivity(activity: .working))
        #expect(session.activity == ToolActivity(activity: .done))
        #expect(session.stored?.tool == "claude-code")
        #expect(session.stored?.toolProcess == Self.toolInTheSession)
    }

    @Test func aConversationThatMovesAfterItsWorkShowsWhatTheBackgroundDoes() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.tell(.done)

        try session.move()
        let afterTheMove = session.activity
        try session.tellFromTheBackground(.working, movedFrom: "before", conversation: "after")
        let withAPrompt = session.activity
        try session.tellFromTheBackground(.needsInput, text: "Red or blue?")

        #expect(afterTheMove == ToolActivity(activity: .done))
        #expect(withAPrompt == ToolActivity(activity: .working))
        #expect(session.activity == ToolActivity(activity: .needsInput, text: "Red or blue?"))
    }

    // The start in the background can get lost, for example while Haven starts again.
    @Test func theFirstPromptInTheBackgroundAlsoGivesTheSession() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }

        try session.tellFromTheBackground(.working, movedFrom: "before", conversation: "after")
        try session.tellFromTheBackground(.done)

        #expect(session.activity == ToolActivity(activity: .done))
        #expect(session.stored?.background == StoredBackground(id: Self.job, process: Self.background))
    }

    @Test func theSessionKeepsTheConversationOfBeforeTheMoveUntilTheNewOneHasAFile() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }

        try session.move()
        let afterTheMove = session.stored?.conversation?.id
        try session.tellFromTheBackground(.working, conversation: "after")

        #expect(afterTheMove == "before")
        #expect(session.stored?.conversation?.id == "after")
    }

    // `/fork` makes a copy in the background and the conversation stays in the session. A new task from
    // the overview of Claude Code was never in a session.
    @Test func aConversationThatDidNotMoveOutOfASessionChangesNothing() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.tell(.working)

        #expect(throws: StateError.sessionNotFound) {
            try session.tellFromTheBackground(.started)
        }
        #expect(throws: StateError.sessionNotFound) {
            try session.tellFromTheBackground(.done, movedFrom: "a conversation of a different terminal")
        }

        #expect(session.activity == ToolActivity(activity: .working))
        #expect(session.stored?.background == nil)
    }

    @Test func aSecondToolOfTheSameJobChangesNothingWhileTheConversationRuns() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        session.running = [Self.background, Self.laterBackground]
        try session.move()
        try session.tellFromTheBackground(.working)

        try session.tellFromTheBackground(.started, process: Self.laterBackground, conversation: "task")
        try session.tellFromTheBackground(.done, process: Self.laterBackground, conversation: "task")
        try session.tellFromTheBackground(.ended, process: Self.laterBackground)

        #expect(session.activity == ToolActivity(activity: .working))
        #expect(session.stored?.conversation?.id == "before")
        #expect(session.stored?.background?.process == Self.background)
    }

    // Claude Code stops the process of a conversation that is done for an hour.
    @Test func aConversationThatIsDoneStaysDoneWhenItsProcessStopsAndGoesOnInANewOne() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.move()
        try session.tellFromTheBackground(.done, conversation: "after")

        try session.tellFromTheBackground(.ended)
        let afterTheStop = session.activity
        session.running = [Self.laterBackground]
        try session.tellFromTheBackground(.started, process: Self.laterBackground, conversation: "after")
        let afterTheNewStart = session.activity
        try session.tellFromTheBackground(.working, process: Self.laterBackground)

        #expect(afterTheStop == ToolActivity(activity: .done))
        #expect(afterTheNewStart == ToolActivity(activity: .done))
        #expect(session.activity == ToolActivity(activity: .working))
        #expect(session.stored?.background == StoredBackground(id: Self.job, process: Self.laterBackground))
    }

    @Test func aConversationThatTheUserStopsDuringItsWorkDoesNotWorkAnymore() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.move()
        try session.tellFromTheBackground(.needsInput, text: "Red or blue?")

        try session.tellFromTheBackground(.ended)

        #expect(session.activity == nil)
        #expect(session.stored?.tool == "claude-code")
    }

    @Test(arguments: [(ReportedState.working, nil), (.done, SessionActivity.done)])
    func aProcessInTheBackgroundThatCrashesDoesNotWorkAnymore(state: ReportedState, activity: SessionActivity?) throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.move()
        try session.tellFromTheBackground(state)

        try session.engine.removeToolsThatAreGone(table: { session.table })
        let whileItRuns = session.activity
        session.running = []
        try session.engine.removeToolsThatAreGone(table: { ProcessTable(parents: [:]) })
        let withoutAnAnswerOfMacOS = session.activity
        try session.engine.removeToolsThatAreGone(table: { session.table })

        #expect(whileItRuns != nil)
        #expect(withoutAnAnswerOfMacOS == whileItRuns)
        #expect(session.activity?.activity == activity)
        #expect(session.stored?.background == StoredBackground(id: Self.job, process: nil))
        #expect(session.stored?.tool == "claude-code")
    }

    @Test func aNewConversationInTheBackgroundWaitsForItsFirstPrompt() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.move()
        try session.tellFromTheBackground(.done, conversation: "after")

        try session.tellFromTheBackground(.started, conversation: "after /clear")

        #expect(session.activity == nil)
        #expect(session.stored?.conversation?.id == "after /clear")
    }

    @Test func afterTheToolLeftTheSessionTheBackgroundSaysNothingAboutIt() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.move()
        try session.tell(.ended)

        #expect(throws: StateError.sessionNotFound) {
            try session.tellFromTheBackground(.working, movedFrom: "before")
        }

        #expect(session.stored?.tool == nil)
        #expect(session.activity == nil)
    }

    @Test func aNewConversationInTheSessionTakesThePlaceOfTheOneInTheBackground() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.move()
        try session.tellFromTheBackground(.done, conversation: "after")

        try session.tell(.started, conversation: "new")
        try session.tell(.working)

        #expect(throws: StateError.sessionNotFound) {
            try session.tellFromTheBackground(.done)
        }
        #expect(session.activity == ToolActivity(activity: .working))
        #expect(session.stored?.conversation?.id == "new")
    }

    @Test func anOldReportStillTellsWhereTheConversationRuns() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.tell(.working)

        try session.tellFromTheBackground(.started, movedFrom: "before", at: Self.firstEvent)
        try session.tellFromTheBackground(.done)

        #expect(session.activity == ToolActivity(activity: .done))
    }

    // Claude Code tells only until its first answer where the conversation came from.
    @Test func aNewStartOfHavenStillKnowsTheSessionOfTheConversation() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.move()

        let later = try session.haven.engine(try session.haven.store())
        try later.report(
            SessionReport(request: 1, session: nil, background: Self.job, state: .done, tool: "claude-code", process: Self.background, at: .now),
            table: { session.table }
        )

        #expect(later.session(session.id)?.activity == ToolActivity(activity: .done))
        #expect(later.session(session.id)?.stored.id == session.id)
    }

    @Test func aSessionThatContinuesFindsItsConversationInTheBackground() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        try session.move()
        let stored = try #require(session.stored)

        let continued = stored.continued(as: .random(), tool: "claude-code", program: .claudeCode, command: [], at: .now)

        #expect(continued.background == StoredBackground(id: Self.job, process: nil))
    }

    @Test func aClientGetsTheJobOfTheConversation() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        var changes: [HavenChange] = []
        session.engine.onChange = { changes.append($0) }

        try session.move()

        #expect(SessionSummary(try #require(session.engine.session(session.id))).background == Self.job)
        #expect(changes == [.sessionChanged(session.id)])
    }

    @Test func anIdThatIsTooLongIsRefused() throws {
        let session = try Session()
        defer { session.haven.cleanUp() }
        let long = String(repeating: "a", count: 257)

        #expect(throws: EngineError.reportTooLong) {
            try session.tellFromTheBackground(.started, job: long, movedFrom: "before")
        }
        #expect(throws: EngineError.reportTooLong) {
            try session.tellFromTheBackground(.started, movedFrom: long)
        }
        #expect(session.stored?.background == nil)
    }
}
