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

struct ContinueSessionTests {
    private static let day: TimeInterval = 24 * 3600

    // A Haven whose adapter has a test tool as its continue command. The tool writes the id of
    // the conversation and its folder to two files and then runs on.
    private struct Continuing {
        let haven: TestHaven
        let store: HavenStore
        let engine: HavenEngine
        private let adapters: [AdapterDefinition]

        init(continueCommand: String? = nil, program: String = "claude") throws {
            haven = try TestHaven()
            store = try haven.store()
            let command = continueCommand ?? "printf %s {conversation} > '\(haven.file("conversation"))'; pwd > '\(haven.file("folder"))'; exec sleep 30"
            adapters = [Self.adapter(program: program, continueCommand: command)]
            engine = try HavenEngine(
                store: store,
                paths: haven.paths,
                environment: haven.environment,
                terminfoFolder: nil,
                adapters: adapters
            )
        }

        // A second Haven on the same files, as after a new start of the background program.
        func startedAgain() throws -> (store: HavenStore, engine: HavenEngine) {
            let store = try haven.store()
            let engine = try HavenEngine(store: store, paths: haven.paths, environment: haven.environment, terminfoFolder: nil, adapters: adapters)
            return (store, engine)
        }

        static func adapter(program: String = "claude", continueCommand: String?) -> AdapterDefinition {
            AdapterDefinition(id: "claude-code", name: "Test tool", program: program, check: "true", install: "true", remove: "true", continueCommand: continueCommand)
        }

        // A terminal in which a tool reports a conversation. The shell then crashes, so the session
        // stays in the history as a session of that tool.
        func crashedSession(
            conversation: String? = "conversation-1",
            file: String? = nil,
            tool: String = "claude-code",
            in project: UUID? = nil,
            name: String? = nil,
            title: String? = nil
        ) throws -> StoredSession {
            let id = try engine.startSession(project: project ?? store.state.homeFolderProject.id, program: .terminal, size: haven.size)
            try engine.report(ContinueSessionTests.report(.started, for: id, tool: tool, conversation: conversation, file: file))
            if let name {
                try engine.renameSession(id, to: name)
            }
            if let title {
                try haven.type("printf '\\033]2;\(title)\\007'\r", in: id)
                try #require(try haven.wait(engine) { engine.session(id)?.stored.name == title })
            }
            return try crash(id)
        }

        // Does the work of the loop of the daemon for a moment, so each message of a keeper counts.
        func readTheKeepers(seconds: Double = 0.5) throws {
            _ = try haven.wait(engine, seconds: seconds) { false }
        }

        // A program that stops at once can be gone before the engine has a connection to its
        // keeper. The engine then sees the end at its next look at the run folder, as the loop
        // of the daemon does each second.
        func waitForTheEnd(of id: SessionID) throws -> StoredSession {
            try #require(try haven.wait(engine) {
                try engine.refresh()
                return store.endedSessions().contains { $0.id == id }
            })
            return try #require(store.endedSessions().first { $0.id == id })
        }

        func crash(_ id: SessionID) throws -> StoredSession {
            try haven.type("kill -SEGV $$\r", in: id)
            try #require(try haven.wait(engine) { store.endedSessions().contains { $0.id == id } })
            return try #require(store.endedSessions().first { $0.id == id })
        }

        func conversationFile() throws -> String {
            let file = haven.file("conversation-1.jsonl")
            try Data("{}\n".utf8).write(to: URL(filePath: file))
            return file
        }
    }

    private static func report(
        _ state: ReportedState,
        for id: SessionID,
        tool: String = "claude-code",
        conversation: String? = nil,
        file: String? = nil,
        at time: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> SessionReport {
        SessionReport(request: 1, session: id, state: state, tool: tool, process: nil, text: nil, conversation: conversation, conversationFile: file, at: time)
    }

    // MARK: - The mark

    @Test func aCrashedSessionOfAToolWithAConversationCanContinue() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }

        let ended = try test.crashedSession(file: test.conversationFile())

        #expect(test.engine.canContinue(ended))
        #expect(SessionSummary(ended, live: nil, canContinue: test.engine.canContinue(ended)).canContinue == true)
    }

    @Test func aSessionWhoseToolGaveNoFileOfTheConversationCanContinue() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }

        let ended = try test.crashedSession()

        #expect(test.engine.canContinue(ended))
    }

    @Test func aSessionThatRunsCannotContinue() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let id = try test.engine.startSession(project: test.store.state.homeFolderProject.id, program: .terminal, size: test.haven.size)
        try test.engine.report(Self.report(.started, for: id, conversation: "conversation-1"))

        let running = try #require(test.engine.session(id))

        #expect(!test.engine.canContinue(running.stored))
        #expect(SessionSummary(running).canContinue == nil)
    }

    @Test func aSessionWithoutAConversationCannotContinue() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }

        let ended = try test.crashedSession(conversation: nil)

        #expect(!test.engine.canContinue(ended))
        #expect(SessionSummary(ended, live: nil, canContinue: test.engine.canContinue(ended)).canContinue == nil)
    }

    @Test func aCrashedTerminalWhoseToolLeftEarlierCannotContinue() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let id = try test.engine.startSession(project: test.store.state.homeFolderProject.id, program: .terminal, size: test.haven.size)
        try test.engine.report(Self.report(.started, for: id, conversation: "conversation-1"))
        try test.engine.report(Self.report(.ended, for: id, at: Date.now.addingTimeInterval(-10)))

        let ended = try test.crash(id)

        #expect(ended.conversation?.id == "conversation-1")
        #expect(ended.tool == nil)
        #expect(!test.engine.canContinue(ended))
    }

    @Test func aSessionWhoseConversationFileIsGoneCannotContinue() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let file = try test.conversationFile()
        let ended = try test.crashedSession(file: file)

        try FileManager.default.removeItem(atPath: file)

        #expect(!test.engine.canContinue(ended))
    }

    @Test(arguments: ["--dangerously-skip-permissions", "-c", "one two", "a;b", "$(id)", "a'b", ".hidden"])
    func aSessionWhoseConversationIdCanBeReadAsSomethingElseCannotContinue(conversation: String) throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }

        let ended = try test.crashedSession(conversation: conversation)

        #expect(ended.conversation?.id == conversation)
        #expect(!test.engine.canContinue(ended))
    }

    @Test func aSessionOfAToolWithoutAnAdapterCannotContinue() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }

        let ended = try test.crashedSession(tool: "other-tool")

        #expect(!test.engine.canContinue(ended))
    }

    @Test func aSessionOfAToolWithoutAContinueCommandCannotContinue() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try HavenEngine(store: store, paths: haven.paths, environment: haven.environment, terminfoFolder: nil, adapters: [Continuing.adapter(continueCommand: nil)])
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        try engine.report(Self.report(.started, for: id, conversation: "conversation-1"))
        try haven.type("kill -SEGV $$\r", in: id)
        try #require(try haven.wait(engine) { !store.endedSessions().isEmpty })

        #expect(!engine.canContinue(try #require(store.endedSessions().first)))
    }

    // MARK: - The request

    // Claude Code then only shows the conversation in the session, and reports nothing from there.
    @Test func aSessionThatContinuesAConversationInTheBackgroundShowsWhatItDoes() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let id = try test.engine.startSession(project: test.store.state.homeFolderProject.id, program: .terminal, size: test.haven.size)
        try test.engine.report(Self.report(.started, for: id, conversation: "before"))
        try test.engine.report(SessionReport(request: 1, session: nil, background: "1ebb2a39", movedFrom: "before", state: .working, tool: "claude-code", conversation: "after", at: .now))
        let ended = try test.crash(id)

        let new = try test.engine.continueSession(ended.id, size: test.haven.size)
        try test.engine.report(SessionReport(request: 1, session: nil, background: "1ebb2a39", state: .needsInput, tool: "claude-code", text: "Red or blue?", at: .now))

        #expect(ended.conversation?.id == "after")
        #expect(test.engine.session(new)?.activity == ToolActivity(activity: .needsInput, text: "Red or blue?"))
    }

    @Test func theToolStartsWithTheConversationInTheFolderOfTheSession() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let folder = try test.haven.folder("user/shop")
        let project = try test.engine.addProject(name: "Shop", folder: folder)
        let ended = try test.crashedSession(in: project.id)

        let new = try test.engine.continueSession(ended.id, size: test.haven.size)

        #expect(try test.haven.wait { test.haven.text(in: test.haven.file("folder")) == test.haven.physicalPath(of: folder) })
        #expect(test.haven.text(in: test.haven.file("conversation")) == "conversation-1")
        #expect(test.engine.session(new)?.live != nil)
    }

    // A restart of the Mac stops Haven and each keeper at the same moment, so Haven sees no end
    // of the session. At its next start it finds the session in its state, and the socket of the
    // keeper in the run folder with no keeper behind it.
    @Test func aSessionOfAToolThatARestartOfTheMacEndedContinuesWithItsConversation() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let file = try test.conversationFile()
        let id = try test.engine.startSession(project: test.store.state.homeFolderProject.id, program: .terminal, size: test.haven.size)
        try test.engine.report(Self.report(.started, for: id, conversation: "conversation-1", file: file))
        try test.engine.save()
        let live = try #require(test.engine.session(id)?.live)
        let socket = test.haven.paths.socket(for: id)

        kill(live.keeperProcess, SIGKILL)
        kill(live.programProcess, SIGKILL)
        try #require(try test.haven.wait { (try? KeeperConnection.open(socket: socket, hello: Hello(kind: .control))) == nil })
        try #require(test.haven.hasSocket(id))
        let restarted = try test.startedAgain()

        let ended = try #require(restarted.store.endedSessions().first { $0.id == id })
        #expect(restarted.store.state.sessions.isEmpty)
        #expect(restarted.engine.canContinue(ended))

        let new = try restarted.engine.continueSession(id, size: test.haven.size)

        #expect(try test.haven.wait { test.haven.text(in: test.haven.file("folder")) != nil })
        #expect(test.haven.text(in: test.haven.file("conversation")) == "conversation-1")
        #expect(restarted.engine.session(new)?.live != nil)
    }

    @Test func theNewSessionTakesThePlaceOfTheEndedOne() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let project = try test.engine.addProject(name: "Shop", folder: test.haven.folder("user/shop"))
        let file = try test.conversationFile()
        let ended = try test.crashedSession(file: file, in: project.id, name: "TT-412 payment retry")
        let now = Date(timeIntervalSince1970: 1_750_000_000)

        let new = try test.engine.continueSession(ended.id, size: test.haven.size, now: now)

        let stored = try #require(test.haven.storedState()?.sessions.first)
        #expect(stored.id == new)
        #expect(new != ended.id)
        #expect(stored.project == project.id)
        #expect(stored.folder == ended.folder)
        #expect(stored.name == "TT-412 payment retry")
        #expect(!stored.programCanChangeTheName)
        #expect(stored.conversation == StoredConversation(tool: "claude-code", id: "conversation-1", file: file))
        #expect(stored.program == .claudeCode)
        #expect(stored.command.prefix(4) == ["/bin/sh", "-l", "-i", "-c"])
        #expect(stored.startedAt == now)
        #expect(stored.endedAt == nil)
        #expect(stored.exit == nil)
        #expect(stored.tool == nil)
        #expect(stored.toolOfTheProgram == "claude-code")
        #expect(stored.continues == ended.id)
        #expect(test.store.endedSessions().isEmpty)
    }

    @Test func theNewSessionKeepsTheTitleOfTheEndedOneWhileItsProgramSetsNoTitle() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let ended = try test.crashedSession(title: "Fix payment retry")

        let new = try test.engine.continueSession(ended.id, size: test.haven.size)
        try test.haven.type("", in: new)
        try test.readTheKeepers()

        let stored = try #require(test.engine.session(new)?.stored)
        #expect(stored.name == "Fix payment retry")
        #expect(stored.earlierNames.isEmpty)
        #expect(SessionSummary(try #require(test.engine.session(new))).name == "Fix payment retry")
    }

    @Test func theNewSessionKeepsTheTitleOfTheEndedOneAfterARestartOfHaven() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let ended = try test.crashedSession(title: "Fix payment retry")
        let new = try test.engine.continueSession(ended.id, size: test.haven.size)

        let restarted = try test.haven.engine(try test.haven.store())

        #expect(restarted.session(new)?.stored.name == "Fix payment retry")
        #expect(restarted.session(new)?.live != nil)
    }

    @Test func aRunningContinuedSessionIsASessionOfItsToolBeforeTheFirstReport() throws {
        let test = try Continuing(program: "testtool")
        defer { test.haven.cleanUp() }
        let ended = try test.crashedSession()

        let new = try test.engine.continueSession(ended.id, size: test.haven.size)

        let summary = SessionSummary(try #require(test.engine.session(new)))
        #expect(summary.program == .other)
        #expect(summary.tool == "claude-code")
        #expect(summary.isOfAnAITool)
        #expect(summary.activity == nil)
        #expect(test.engine.session(new)?.stored.tool == nil)
    }

    @Test func theNewSessionTakesTheTitleThatItsProgramSets() throws {
        let test = try Continuing(continueCommand: "printf '\\033]2;Retry with a queue\\007'; exec sleep 30")
        defer { test.haven.cleanUp() }
        let ended = try test.crashedSession(title: "Fix payment retry")

        let new = try test.engine.continueSession(ended.id, size: test.haven.size)

        #expect(try test.haven.wait(test.engine) { test.engine.session(new)?.stored.name == "Retry with a queue" })
        #expect(test.engine.session(new)?.stored.earlierNames == ["Fix payment retry"])
    }

    @Test func aContinuedSessionOfAToolWithADifferentProgramStaysASessionOfThatTool() throws {
        // A tool that ends with no error leaves a terminal. So this tool ends with an error.
        let test = try Continuing(continueCommand: "exit 3", program: "testtool")
        defer { test.haven.cleanUp() }
        let ended = try test.crashedSession()

        let new = try test.engine.continueSession(ended.id, size: test.haven.size)

        let stopped = try test.waitForTheEnd(of: new)
        #expect(stopped.program == .other)
        #expect(stopped.tool == "claude-code")
        #expect(test.engine.canContinue(stopped))
    }

    @Test func aSessionThatTheStateFileCannotTakeIsNotContinued() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let ended = try test.crashedSession()
        let support = test.haven.paths.support.path(percentEncoded: false)
        let permissions = try #require(try FileManager.default.attributesOfItem(atPath: support)[.posixPermissions])
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: support)
        defer { try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: support) }

        #expect(throws: (any Error).self) {
            try test.engine.continueSession(ended.id, size: test.haven.size)
        }
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: support)

        #expect(try test.haven.wait { SessionDirectory(paths: test.haven.paths).sessions().isEmpty })
        try test.engine.refresh()
        #expect(test.store.state.sessions.isEmpty)
        #expect(test.store.endedSessions() == [ended])
        #expect(test.haven.storedState()?.sessions.isEmpty == true)
    }

    @Test func theClientsGetTheNewSessionBeforeTheEndedOneLeaves() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let ended = try test.crashedSession()
        var changes: [HavenChange] = []
        test.engine.onChange = { changes.append($0) }

        let new = try test.engine.continueSession(ended.id, size: test.haven.size)

        #expect(changes.first == .sessionChanged(new))
        #expect(changes.last == .sessionsRemoved([ended.id]))
    }

    @Test func aReportOfTheSameConversationKeepsTheNewSessionAsItIs() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let file = try test.conversationFile()
        let ended = try test.crashedSession(file: file)
        let new = try test.engine.continueSession(ended.id, size: test.haven.size)

        try test.engine.report(Self.report(.started, for: new, conversation: "conversation-1", at: .now))

        let session = try #require(test.engine.session(new))
        #expect(session.stored.tool == "claude-code")
        #expect(session.stored.conversation == StoredConversation(tool: "claude-code", id: "conversation-1", file: file))
    }

    @Test func aContinuedSessionThatCrashesCanContinueAgain() throws {
        // An interactive shell does not stop on this signal. So a second shell gets it.
        let test = try Continuing(continueCommand: "/bin/sh -c 'kill -SEGV $$'")
        defer { test.haven.cleanUp() }
        let ended = try test.crashedSession()

        let new = try test.engine.continueSession(ended.id, size: test.haven.size)

        let crashed = try test.waitForTheEnd(of: new)
        #expect(test.store.endedSessions().count == 1)
        #expect(SessionSummary(crashed, live: nil).needsClose)
        #expect(test.engine.canContinue(crashed))
    }

    // The conversation has the paths of the files. So each next session of it uses the folder of
    // the first one, also after a new start of Haven.
    @Test func eachSessionOfTheConversationUsesTheFolderOfTheFirstSession() throws {
        let test = try Continuing(continueCommand: "/bin/sh -c 'kill -SEGV $$'")
        defer { test.haven.cleanUp() }
        let first = try test.crashedSession()
        let second = try test.engine.continueSession(first.id, size: test.haven.size)
        let crashed = try test.waitForTheEnd(of: second)

        let third = try test.engine.continueSession(second, size: test.haven.size)

        #expect(first.sessionOfTheFiles == first.id)
        #expect(crashed.sessionOfTheFiles == first.id)
        #expect(test.haven.storedState()?.sessions.first { $0.id == third }?.sessionOfTheFiles == first.id)
    }

    // A session that "Continue session" started keeps a terminal after its tool, as a new
    // session of the tool does.
    @Test func aContinuedSessionKeepsATerminalAfterItsToolLeftWithNoError() throws {
        // The tool starts in the folder of the session, which is the home folder of the user.
        let test = try Continuing(continueCommand: "echo ready > tool-reads; read line")
        defer { test.haven.cleanUp() }
        let ready = "\(test.haven.userHome)/tool-reads"
        let ended = try test.crashedSession()
        let new = try test.engine.continueSession(ended.id, size: test.haven.size)
        #expect(test.engine.session(new)?.stored.toolOfTheProgram == "claude-code")
        #expect(try test.haven.wait { test.haven.text(in: ready) == "ready" })

        try test.haven.type("\r", in: new)

        #expect(try test.haven.wait(test.engine) { test.engine.session(new)?.stored.program == .terminal })
        let session = try #require(test.engine.session(new))
        #expect(session.stored.command == [])
        #expect(session.stored.toolOfTheProgram == nil)
        #expect(session.live != nil)
        #expect(!SessionSummary(session).isOfAnAITool)
        #expect(test.store.endedSessions().isEmpty)
    }

    @Test func aSessionOfAProjectThatIsGoneContinuesInTheProjectOfItsFolder() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        var session = StoredSession(id: .random(), project: UUID(), program: .claudeCode, command: [], folder: test.haven.userHome, startedAt: .now)
        session.conversation = StoredConversation(tool: "claude-code", id: "conversation-1", file: nil)
        try test.store.update { $0.addSession(session) }
        try test.store.endSession(session.id, at: .now, exit: nil)

        let new = try test.engine.continueSession(session.id, size: test.haven.size)

        #expect(test.engine.session(new)?.stored.project == test.store.state.homeFolderProject.id)
    }

    @Test func aSessionThatRunsIsNotContinued() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let id = try test.engine.startSession(project: test.store.state.homeFolderProject.id, program: .terminal, size: test.haven.size)

        #expect(throws: EngineError.sessionRuns) {
            try test.engine.continueSession(id, size: test.haven.size)
        }
        #expect(test.store.state.sessions.map(\.id) == [id])
    }

    @Test func aSessionThatHavenDoesNotKnowIsNotContinued() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }

        #expect(throws: StateError.sessionNotFound) {
            try test.engine.continueSession(.random(), size: test.haven.size)
        }
    }

    @Test func aSessionThatCannotContinueStaysAsItIs() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let ended = try test.crashedSession(conversation: nil)

        #expect(throws: EngineError.cannotContinue) {
            try test.engine.continueSession(ended.id, size: test.haven.size)
        }
        #expect(test.store.state.sessions.isEmpty)
        #expect(test.store.endedSessions() == [ended])
    }

    @Test func aSessionWhoseFolderIsGoneIsNotContinued() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let folder = try test.haven.folder("user/shop")
        let project = try test.engine.addProject(name: "Shop", folder: folder)
        let ended = try test.crashedSession(in: project.id)
        try FileManager.default.removeItem(atPath: folder)

        #expect(throws: StateError.folderNotFound(ended.folder)) {
            try test.engine.continueSession(ended.id, size: test.haven.size)
        }
        #expect(test.store.state.sessions.isEmpty)
        #expect(test.store.endedSessions() == [ended])
    }

    // MARK: - The history

    private func endedSession(in store: HavenStore, folder: String, file: String?, daysAgo: Double, now: Date) throws -> SessionID {
        var session = StoredSession(id: .random(), project: store.state.homeFolderProject.id, program: .claudeCode, command: [], folder: folder, startedAt: now)
        session.conversation = StoredConversation(tool: "claude-code", id: "conversation-1", file: file)
        try store.update { $0.addSession(session) }
        try store.endSession(session.id, at: now.addingTimeInterval(-daysAgo * Self.day), exit: nil)
        return session.id
    }

    @Test func anOldEndedSessionStaysWhileTheFileOfItsConversationExists() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let file = try test.conversationFile()
        let withTheFile = try endedSession(in: test.store, folder: test.haven.userHome, file: file, daysAgo: 31, now: now)
        _ = try endedSession(in: test.store, folder: test.haven.userHome, file: test.haven.file("gone.jsonl"), daysAgo: 31, now: now)
        _ = try endedSession(in: test.store, folder: test.haven.userHome, file: nil, daysAgo: 31, now: now)

        try test.engine.removeOldEndedSessions(now: now)

        #expect(test.store.endedSessions().map(\.id) == [withTheFile])
    }

    @Test func anOldEndedSessionGoesWhenTheFileOfItsConversationIsGone() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let file = try test.conversationFile()
        _ = try endedSession(in: test.store, folder: test.haven.userHome, file: file, daysAgo: 31, now: now)
        try test.engine.removeOldEndedSessions(now: now)
        try #require(test.store.endedSessions().count == 1)

        try FileManager.default.removeItem(atPath: file)
        try test.engine.removeOldEndedSessions(now: now)

        #expect(test.store.endedSessions().isEmpty)
    }

    @Test func aFolderIsNoFileOfAConversation() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let folder = try test.haven.folder("conversations")
        let old = try endedSession(in: test.store, folder: test.haven.userHome, file: folder, daysAgo: 31, now: now)
        let ended = try #require(test.store.endedSessions().first { $0.id == old })

        #expect(!test.engine.canContinue(ended))
        try test.engine.removeOldEndedSessions(now: now)
        #expect(test.store.endedSessions().isEmpty)
    }

    @Test func aRecentEndedSessionStaysWithoutTheFileOfItsConversation() throws {
        let test = try Continuing()
        defer { test.haven.cleanUp() }
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let recent = try endedSession(in: test.store, folder: test.haven.userHome, file: test.haven.file("gone.jsonl"), daysAgo: 29, now: now)

        try test.engine.removeOldEndedSessions(now: now)

        #expect(test.store.endedSessions().map(\.id) == [recent])
    }

    // MARK: - The daemon

    @Test func aClientContinuesAnEndedSessionOfTheDaemon() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let adapters = try haven.folder("adapters")
        try FileManager.default.createDirectory(atPath: "\(adapters)/test-tool", withIntermediateDirectories: true)
        let definition = """
        {"id": "test-tool", "name": "Test Tool", "program": "testtool", "check": "true", "install": "true", "remove": "true",
         "continue": "printf %s {conversation} > '\(haven.file("conversation"))'; exec sleep 30"}
        """
        try Data(definition.utf8).write(to: URL(filePath: "\(adapters)/test-tool/adapter.json"))
        let daemon = try haven.startDaemon(adapters: adapters)
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let home = try #require(try client.state()?.projects.first)
        let id = try #require(try client.startSession(in: home.id, size: haven.size))
        try client.send(.report(Self.report(.started, for: id, tool: "test-tool", conversation: "conversation-1", at: .now)))
        _ = try #require(try client.session(id) { $0.tool == "test-tool" })
        try haven.type("kill -SEGV $$\r", in: id)

        let ended = try #require(try client.session(id) { $0.isEnded })
        let request = client.nextRequest()
        try client.send(.continueSession(ContinueSession(request: request, session: id, size: haven.size)))
        let new = try #require(try client.done(request)?.session)

        #expect(ended.canContinue == true)
        #expect(try client.session(new)?.continues == id)
        #expect(try client.removal(of: id) != nil)
        #expect(try haven.wait { haven.text(in: haven.file("conversation")) == "conversation-1" })
    }

    @Test func theDaemonOfAnAppReadsTheAdaptersOfThatApp() {
        let executable = URL(filePath: "/Applications/Haven.app/Contents/Helpers/havend")

        let folder = DaemonTool.adaptersFolder(environment: [:], executable: executable)

        #expect(folder?.path(percentEncoded: false) == "/Applications/Haven.app/Contents/Resources/Adapters/")
    }

    @Test func aDaemonOutsideAnAppReadsTheAdaptersOfItsEnvironment() {
        let folder = DaemonTool.adaptersFolder(
            environment: [HavenVariable.adapters: "/tmp/adapters"],
            executable: URL(filePath: "/Applications/Haven.app/Contents/Helpers/havend")
        )

        #expect(folder?.path(percentEncoded: false) == "/tmp/adapters/")
    }
}
