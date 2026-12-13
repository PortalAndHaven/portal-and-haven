import Darwin
import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

struct HavenEngineTests {
    private static let day: TimeInterval = 24 * 3600

    private func session(in store: HavenStore, folder: String, program: SessionProgram = .claudeCode) -> StoredSession {
        StoredSession(id: .random(), project: store.state.homeFolderProject.id, program: program, command: [], folder: folder, startedAt: .now)
    }

    @Test func aNewSessionRunsInTheFolderOfItsProjectAndTheStoreHasIt() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))

        let id = try engine.startSession(project: project.id, program: .terminal, size: haven.size)
        try haven.type("echo here > proof.txt\r", in: id)

        let stored = try #require(haven.storedState()?.sessions.first)
        #expect(try haven.wait { FileManager.default.fileExists(atPath: "\(project.folder)/proof.txt") })
        #expect(stored.id == id)
        #expect(stored.project == project.id)
        #expect(stored.program == .terminal)
        #expect(stored.command.isEmpty)
        #expect(stored.folder == project.folder)
        #expect(engine.session(id)?.live?.workingDirectory == project.folder)
        #expect(engine.session(id)?.live?.size == haven.size)
    }

    @Test func aClaudeCodeSessionRunsClaudeWithTheEnvironmentOfTheLoginShell() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        let tools = try haven.folder("tools")
        let proof = haven.file("claude-ran")
        try haven.makeProgram("\(tools)/claude", script: "#!/bin/sh\npwd -P > '\(proof)'\nexec sleep 60\n")
        try Data("PATH=\(tools):$PATH\n".utf8).write(to: URL(filePath: "\(haven.userHome)/.profile"))

        try engine.startSession(project: project.id, program: .claudeCode, size: haven.size)

        #expect(try haven.wait { haven.text(in: proof) == haven.physicalPath(of: project.folder) })
        #expect(store.state.sessions.first?.program == .claudeCode)
        #expect(store.state.sessions.first?.command == ["/bin/sh", "-l", "-i", "-c", "claude"])
    }

    @Test func theNameOfASessionFollowsTheTitleThatTheProgramSets() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)

        try haven.type("printf '\\033]2;FCT-12 fix the login\\007'\r", in: id)

        #expect(try haven.wait(engine) { store.state.sessions.first?.name == "FCT-12 fix the login" })
        #expect(engine.session(id)?.live?.title == "FCT-12 fix the login")
    }

    @Test func aNewTitleIsInTheFileAfterTheNextSave() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        try haven.type("printf '\\033]2;FCT-12 fix the login\\007'\r", in: id)
        try #require(try haven.wait(engine) { store.state.sessions.first?.name == "FCT-12 fix the login" })

        try engine.save()

        #expect(haven.storedState()?.sessions.first?.name == "FCT-12 fix the login")
    }

    @Test func aNameFromTheUserWinsUntilTheSwitchGivesTheTitleBack() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)

        try engine.renameSession(id, to: "  Review of the shop  ")
        try haven.type("printf '\\033]2;FCT-12\\007'\r", in: id)
        let hasTheTitle = try haven.wait(engine) { engine.session(id)?.live?.title == "FCT-12" }
        let nameOfTheUser = haven.storedState()?.sessions.first?.name
        try engine.letTheProgramChangeTheName(of: id, true)

        #expect(hasTheTitle)
        #expect(nameOfTheUser == "Review of the shop")
        #expect(haven.storedState()?.sessions.first?.name == "FCT-12")
        #expect(throws: EngineError.emptySessionName) {
            try engine.renameSession(id, to: "   ")
        }
        #expect(throws: StateError.sessionNotFound) {
            try engine.renameSession(.random(), to: "Other")
        }
    }

    @Test func aTerminalThatTheUserEndsIsGoneWithItsErrorCode() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        var changes: [HavenChange] = []
        engine.onChange = { changes.append($0) }
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)

        try haven.type("exit 3\r", in: id)

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
        #expect(store.endedSessions().isEmpty)
        #expect(changes.last == .sessionsRemoved([id]))
        #expect(engine.descriptors.isEmpty)
    }

    @Test func aTerminalThatCrashesGoesToTheHistoryWithItsSignal() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)

        try haven.type("kill -SEGV $$\r", in: id)

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
        let ended = try #require(store.endedSessions().first)
        #expect(ended.id == id)
        #expect(ended.exit == ProgramExit(code: nil, signal: SIGSEGV, requested: false))
        #expect(ended.endedAt != nil)
    }

    @Test func closeSessionTakesACrashedTerminalAwayAndRefusesASessionThatRuns() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let crashed = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        let running = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        try haven.type("kill -SEGV $$\r", in: crashed)
        #expect(try haven.wait(engine) { store.endedSessions().map(\.id) == [crashed] })

        try engine.closeSession(crashed)

        #expect(store.endedSessions().isEmpty)
        #expect(throws: EngineError.sessionRuns) {
            try engine.closeSession(running)
        }
    }

    @Test func endSessionEndsTheProgram() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)

        try engine.endSession(id)

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
        #expect(try haven.wait { !haven.hasSocket(id) })
        #expect(store.endedSessions().isEmpty)
        #expect(throws: StateError.sessionNotFound) {
            try engine.endSession(id)
        }
    }

    @Test func aTerminalWhoseKeeperStopsWithoutAnExitIsGone() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        let keeper = try #require(engine.session(id)?.live?.keeperProcess)

        kill(keeper, SIGKILL)

        #expect(try haven.wait(engine) { store.state.sessions.isEmpty })
        #expect(store.endedSessions().isEmpty)
    }

    @Test func programRunsSeesAProgramInTheForegroundAndAProgramAfterCtrlZ() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        let started = haven.file("sleep-started")
        let promptIsBack = haven.file("prompt-is-back")
        let becameIdle = try haven.waitUntilTheShellIsIdle { try engine.programRuns(in: id) }

        try haven.typeSleep(markedBy: started, in: id)
        let sleepStarted = try haven.wait { FileManager.default.fileExists(atPath: started) }
        let whileSleeping = try engine.programRuns(in: id)
        try haven.type("\u{1A}", in: id)
        try haven.type("touch \(promptIsBack)\r", in: id)
        let promptCameBack = try haven.wait { FileManager.default.fileExists(atPath: promptIsBack) }

        #expect(becameIdle)
        #expect(sleepStarted)
        #expect(whileSleeping)
        #expect(promptCameBack)
        #expect(try engine.programRuns(in: id))
    }

    @Test func programRunsSeesAProgramInTheBackground() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        let promptIsBack = haven.file("prompt-is-back")

        try haven.type("sleep 30 &\r", in: id)
        try haven.type("touch \(promptIsBack)\r", in: id)

        #expect(try haven.wait { FileManager.default.fileExists(atPath: promptIsBack) })
        #expect(try engine.programRuns(in: id))
    }

    @Test func aHavenWithoutSessionsLetsTheMacSleep() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let engine = try haven.engine(try haven.store())

        #expect(!engine.keepsTheMacAwake())
    }

    @Test func aTerminalKeepsTheMacAwakeOnlyWhileItsShellHoldsAProgram() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        let started = haven.file("sleep-started")
        let becameIdle = try haven.waitUntilTheShellIsIdle { engine.keepsTheMacAwake() }

        try haven.typeSleep(markedBy: started, in: id)
        let sleepStarted = try haven.wait { FileManager.default.fileExists(atPath: started) }

        #expect(becameIdle)
        #expect(sleepStarted)
        #expect(engine.keepsTheMacAwake())
    }

    @Test(arguments: [SessionProgram.claudeCode, SessionProgram.other])
    func aSessionThatIsNoTerminalKeepsTheMacAwake(program: SessionProgram) throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let session = session(in: store, folder: haven.userHome, program: program)

        try store.update { $0.addSession(session) }

        #expect(engine.keepsTheMacAwake(table: { ProcessTable(parents: [:]) }))
    }

    @Test func noSessionKeepsTheMacAwakeWhenTheSettingIsOff() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        try store.update { $0.addSession(session(in: store, folder: haven.userHome)) }
        let withTheSettingOn = engine.keepsTheMacAwake()

        try engine.changeSettings(to: HavenSettings(keepsMacAwake: false))

        #expect(withTheSettingOn)
        #expect(!engine.keepsTheMacAwake())
        #expect(haven.storedState()?.settings == HavenSettings(keepsMacAwake: false))
    }

    @Test func aNewNameOfTheHavenIsInTheStateFileAndTheCallbackGetsIt() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        var changes: [HavenChange] = []
        engine.onChange = { changes.append($0) }

        try engine.renameHaven(to: "Mac in the office")

        #expect(haven.storedState()?.haven.name == "Mac in the office")
        #expect(changes == [.havenChanged])
    }

    @Test func aProcessTableWithoutTheShellAnswersThatAProgramRuns() {
        #expect(ProcessTable(parents: [:]).holdsAProgram(4242))
    }

    @Test func aSecondEngineOnTheSameFoldersFindsTheKeeperAgainAndTheSessionStillRuns() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let firstStore = try haven.store()
        var first: HavenEngine? = try haven.engine(firstStore)
        let project = try #require(first).addProject(name: "Shop", folder: haven.folder("user/shop"))
        let id = try #require(first).startSession(project: project.id, program: .terminal, size: haven.size)
        try haven.type("printf '\\033]2;FCT-12\\007'\r", in: id)
        #expect(try haven.wait(first) { firstStore.state.sessions.first?.name == "FCT-12" })
        let keeper = try #require(first?.session(id)?.live?.keeperProcess)
        first = nil

        let secondStore = try haven.store()
        let second = try haven.engine(secondStore)

        let live = try #require(second.session(id)?.live)
        #expect(secondStore.state == firstStore.state)
        #expect(secondStore.endedSessions().isEmpty)
        #expect(live.keeperProcess == keeper)
        #expect(live.title == "FCT-12")
        #expect(kill(live.programProcess, 0) == 0)
    }

    @Test func aLostTerminalInTheStateIsGoneAtTheStart() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let lost = session(in: store, folder: haven.userHome, program: .terminal)
        try store.update { $0.addSession(lost) }

        _ = try haven.engine(store)

        #expect(store.state.sessions.isEmpty)
        #expect(store.endedSessions().isEmpty)
    }

    @Test func aSessionOfClaudeCodeInTheStateWithNoKeeperIsEndedAtTheStart() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let lost = session(in: store, folder: haven.userHome)
        try store.update { $0.addSession(lost) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        _ = try haven.engine(store, now: now)

        let ended = try #require(store.endedSessions().first)
        #expect(store.state.sessions.isEmpty)
        #expect(ended.id == lost.id)
        #expect(ended.endedAt == now)
        #expect(ended.exit == nil)
    }

    @Test func aSessionThatADifferentLauncherStartedGoesToTheDeepestProjectThatHasItsFolder() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let shop = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        let api = try engine.addProject(name: "Shop API", folder: haven.folder("user/shop/api"))
        let inApi = try haven.launchKeeper(in: haven.folder("user/shop/api/src"))
        let inShop = try haven.launchKeeper(in: haven.folder("user/shop/web"))

        try engine.refresh()

        #expect(store.state.sessions.map(\.id) == [inApi, inShop])
        #expect(engine.session(inApi)?.stored.project == api.id)
        #expect(engine.session(inShop)?.stored.project == shop.id)
        #expect(engine.session(inApi)?.stored.program == .other)
        #expect(engine.session(inApi)?.stored.command == ["/bin/sh"])
        #expect(engine.session(inApi)?.live?.id == inApi)
    }

    @Test func aSessionThatADifferentLauncherStartedGoesToTheHomeFolderWhenNoProjectFits() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        let outside = try haven.folder("outside")
        let id = try haven.launchKeeper(command: [], in: outside)

        try engine.refresh()

        let stored = try #require(engine.session(id)?.stored)
        #expect(stored.project == store.state.homeFolderProject.id)
        #expect(stored.program == .terminal)
        #expect(stored.folder == outside)
    }

    @Test func aSessionKeepsTheNameThatTheUserGaveToTheHavenTool() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let engine = try haven.engine(try haven.store())
        let id = try haven.launchKeeper(name: "ticket-12", in: try haven.folder("outside"))

        try engine.refresh()

        #expect(engine.session(id)?.stored.name == "ticket-12")
    }

    @Test func removeProjectEndsTheSessionsOfTheProjectAndRemovesThemFromTheStateAndFromTheHistory() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        let ended = try engine.startSession(project: project.id, program: .terminal, size: haven.size)
        try haven.type("kill -SEGV $$\r", in: ended)
        #expect(try haven.wait(engine) { store.endedSessions().map(\.id) == [ended] })
        let running = try engine.startSession(project: project.id, program: .terminal, size: haven.size)
        let other = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        let endsSlowly = haven.file("ends-slowly")
        try haven.type("trap '' HUP; echo 1 > \(endsSlowly)\r", in: running)
        #expect(try haven.wait(engine) { haven.number(in: endsSlowly) == 1 })

        try engine.removeProject(project.id)
        try engine.refresh()
        let keeperStillRuns = haven.hasSocket(running)

        #expect(keeperStillRuns)
        #expect(store.state.projects.map(\.name) == ["Home folder"])
        #expect(store.state.sessions.map(\.id) == [other])
        #expect(store.endedSessions().isEmpty)
        #expect(try haven.wait(engine) {
            try engine.refresh()
            return !haven.hasSocket(running) && engine.descriptors.count == 1
        })
        #expect(store.state.sessions.map(\.id) == [other])
        #expect(store.endedSessions().isEmpty)
    }

    @Test func startSessionThrowsWhenTheFolderOfTheProjectIsGone() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        try FileManager.default.removeItem(atPath: project.folder)

        #expect(throws: StateError.folderNotFound(project.folder)) {
            try engine.startSession(project: project.id, program: .terminal, size: haven.size)
        }
        #expect(throws: StateError.projectNotFound) {
            try engine.startSession(project: UUID(), program: .terminal, size: haven.size)
        }
        #expect(throws: EngineError.cannotStartProgram) {
            try engine.startSession(project: store.state.homeFolderProject.id, program: .other, size: haven.size)
        }
        #expect(store.state.sessions.isEmpty)
    }

    @Test func theMemoryOfASessionCountsEachProcessThatDescendsFromTheProgram() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        let child = haven.file("child")
        let grandchild = haven.file("grandchild")
        try haven.type("sleep 60 & echo $! > \(child)\rsh -c 'sleep 60 & echo $! > \(grandchild); wait' &\r", in: id)
        #expect(try haven.wait { haven.number(in: child) != nil && haven.number(in: grandchild) != nil })

        let processes = engine.processes(of: id)
        let memory = engine.memory(of: id)

        let live = try #require(engine.session(id)?.live)
        #expect(processes.contains(live.keeperProcess))
        #expect(processes.contains(live.programProcess))
        #expect(processes.contains(try #require(haven.number(in: child))))
        #expect(processes.contains(try #require(haven.number(in: grandchild))))
        #expect(try #require(memory) > 0)
        #expect(engine.memory(of: .random()) == nil)
    }

    @Test func endedSessionsOlderThan30DaysLeaveTheHistory() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let old = session(in: store, folder: haven.userHome)
        let recent = session(in: store, folder: haven.userHome)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try store.update { $0.addSession(old) }
        try store.update { $0.addSession(recent) }
        try store.endSession(old.id, at: now.addingTimeInterval(-31 * Self.day), exit: nil)
        try store.endSession(recent.id, at: now.addingTimeInterval(-29 * Self.day), exit: nil)
        let engine = try haven.engine(store)

        try engine.removeOldEndedSessions(now: now)

        #expect(store.endedSessions().map(\.id) == [recent.id])
    }

    @Test func aSessionThatTheStateFileCannotTakeDoesNotStart() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let support = haven.paths.support.path(percentEncoded: false)
        let permissions = try #require(try FileManager.default.attributesOfItem(atPath: support)[.posixPermissions])
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: support)
        defer { try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: support) }

        #expect(throws: (any Error).self) {
            try engine.startSession(project: store.state.homeFolderProject.id, program: .terminal, size: haven.size)
        }
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: support)

        #expect(try haven.wait { SessionDirectory(paths: haven.paths).sessions().isEmpty })
        try engine.refresh()
        #expect(store.state.sessions.isEmpty)
    }

    @Test func theCallbackGetsEachChange() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        var changes: [HavenChange] = []
        engine.onChange = { changes.append($0) }

        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        try engine.renameProject(project.id, to: "Web shop")
        let id = try engine.startSession(project: project.id, program: .terminal, size: haven.size)
        try haven.type("kill -SEGV $$\r", in: id)
        let hasEnded = try haven.wait(engine) { store.state.sessions.isEmpty }
        let ended = try #require(store.endedSessions().first)
        try engine.removeProject(project.id)

        #expect(hasEnded)
        #expect(changes.contains(.sessionChanged(id)))
        #expect(changes.filter { $0 != .sessionChanged(id) } == [
            .projectChanged(project.id),
            .projectChanged(project.id),
            .sessionEnded(ended),
            .sessionsRemoved([id]),
            .projectRemoved(project.id),
        ])
    }

    @Test func aChangeToAProjectIsInTheStateFile() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)

        let project = try engine.addProject(name: "Shop", folder: haven.folder("user/shop"))
        try engine.renameProject(project.id, to: "Web shop")

        #expect(haven.storedState()?.projects.map(\.name) == ["Home folder", "Web shop"])
        #expect(engine.state == haven.storedState())
    }

    @Test func aSocketWithoutAKeeperGoesWhenItIsNotNew() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let store = try haven.store()
        let engine = try haven.engine(store)
        let id = SessionID.random()
        Descriptor.close(try UnixSocket.listen(at: haven.paths.socket(for: id)))

        try engine.refresh(now: .now)
        let staysWhenNew = haven.hasSocket(id)
        try engine.refresh(now: Date.now.addingTimeInterval(60))

        #expect(staysWhenNew)
        #expect(!haven.hasSocket(id))
        #expect(store.state.sessions.isEmpty)
    }
}
