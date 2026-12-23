import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

struct LinkServerTests {
    @Test func aClientGetsTheHavenAndTheStateWithTheHomeFolder() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }

        let client = try haven.client()
        try client.send(.watch)
        let state = try #require(try client.state())

        let stored = try #require(haven.storedState())
        #expect(client.haven == stored.haven)
        #expect(state.projects == stored.projects)
        #expect(state.projects.map(\.isHomeFolder) == [true])
        #expect(state.sessions.isEmpty)
    }

    @Test func aClientOfADifferentVersionIsRefused() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }

        #expect(throws: ConnectionError.refused("Haven on the Mac and this app use different versions (\(LinkProtocol.version) and 99). Update both to the latest version.")) {
            try DaemonConnection.open(socket: haven.paths.daemonSocket, hello: LinkHello(client: .portal, name: "old", version: 99))
        }
    }

    @Test func clientsThatCloseBeforeTheirRefusalDoNotStopTheDaemon() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }

        for _ in 0..<20 {
            let descriptor = try UnixSocket.connect(to: haven.paths.daemonSocket)
            try Descriptor.writeAll(descriptor, LinkFrame.encode(.hello(LinkHello(client: .portal, name: "old", version: 99))))
            Descriptor.close(descriptor)
        }
        let client = try haven.client()

        #expect(daemon.isRunning)
        #expect(client.haven == haven.storedState()?.haven)
    }

    @Test func aKeeperClientOnTheSocketOfTheDaemonGetsNoAnswer() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }

        #expect(throws: ConnectionError.closed) {
            try KeeperConnection.open(socket: haven.paths.daemonSocket, hello: Hello(kind: .control))
        }
        #expect(daemon.isRunning)
    }

    @Test func aWatcherGetsEachChangeOfAProject() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        _ = try watcher.state()
        let other = try haven.client("other")
        let folder = try haven.folder("user/shop")

        let id = try #require(try other.addProject("Shop", folder: folder))
        try other.send(.renameProject(RenameProject(request: 10, project: id, name: "Webshop")))
        _ = try other.done(10)
        try other.send(.removeProject(RemoveProject(request: 11, project: id)))
        _ = try other.done(11)

        let added = try watcher.wait { message -> Project? in
            guard case .projectChanged(let project) = message, project.name == "Shop" else {
                return nil
            }
            return project
        }
        let renamed = try watcher.wait { message -> Project? in
            guard case .projectChanged(let project) = message, project.name == "Webshop" else {
                return nil
            }
            return project
        }
        let removed = try watcher.wait { message -> LinkRemoval? in
            guard case .removed(let removal) = message else {
                return nil
            }
            return removal
        }
        #expect(added == Project(id: id, name: "Shop", folder: HavenState.clean(folder), groups: [], sessionOrder: [], listOrder: []))
        #expect(renamed?.id == id)
        #expect(removed == LinkRemoval(projects: [id]))
        #expect(other.received.contains { if case .projectChanged = $0 { true } else { false } } == false)
    }

    @Test func aWatcherGetsTheNewNameOfTheHavenAndANewClientGetsItToo() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let watcher = try haven.client("watcher")
        try watcher.send(.watch)
        _ = try watcher.state()
        let other = try haven.client("other")

        try other.send(.renameHaven(RenameHaven(request: 1, name: " Mac in the office ")))
        let done = try other.done(1)
        let changed = try watcher.wait { message -> HavenInfo? in
            guard case .havenChanged(let changed) = message else {
                return nil
            }
            return changed
        }
        let later = try haven.client("later")

        #expect(done != nil)
        #expect(changed == HavenInfo(id: watcher.haven.id, name: "Mac in the office"))
        #expect(later.haven == changed)
        #expect(haven.storedState()?.haven == changed)
    }

    @Test func aHavenWithoutANameGetsTheReason() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()

        try client.send(.renameHaven(RenameHaven(request: 1, name: "  ")))

        #expect(try client.failure(1)?.reason == "Haven needs a name.")
        #expect(haven.storedState()?.haven.name == client.haven.name)
    }

    @Test func theSettingsThatAClientChangesAreStoredAndComeBack() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        let settings: (Int) throws -> HavenSettings? = { request in
            try client.send(.settingsRequest(SettingsRequest(request: request)))
            return try client.wait { message -> HavenSettings? in
                guard case .settings(let answer) = message, answer.request == request else {
                    return nil
                }
                return answer.settings
            }
        }
        let atTheStart = try settings(1)

        try client.send(.changeSettings(ChangeSettings(request: 2, settings: HavenSettings(keepsMacAwake: false))))
        let done = try client.done(2)

        #expect(atTheStart == HavenSettings(keepsMacAwake: true))
        #expect(done != nil)
        #expect(try settings(3) == HavenSettings(keepsMacAwake: false))
        #expect(haven.storedState()?.settings == HavenSettings(keepsMacAwake: false))
    }

    @Test func aClientGetsAnAnswerAboutTheAccessToAllFilesWhileASessionOfTheDaemonRuns() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let home = try #require(try client.state()?.projects.first)
        let session = try #require(try client.startSession(in: home.id, size: haven.size))

        try client.send(.accessRequest(AccessRequest(request: 7)))
        try client.send(.accessRequest(AccessRequest(request: 8)))

        let answers = try [7, 8].map { request in
            try client.wait(seconds: 5) { message -> LinkAccess? in
                guard case .access(let access) = message, access.request == request else {
                    return nil
                }
                return access
            }
        }
        #expect(answers.map { $0?.request } == [7, 8])
        #expect(answers.map { $0?.canOpenAllFiles } == [FileAccess.canOpenAllFiles(), FileAccess.canOpenAllFiles()])
        #expect(try haven.waitUntilTheShellIsIdle { try client.programRuns(in: session) != false })
    }

    @Test func aRequestThatCannotWorkGetsTheReason() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let home = try #require(try client.state()?.projects.first)

        try client.send(.removeProject(RemoveProject(request: 1, project: home.id)))
        try client.send(.addProject(AddProject(request: 2, name: "Gone", folder: haven.file("no-such-folder"))))

        #expect(try client.failure(1)?.reason == "The Home folder project can't be removed.")
        #expect(try client.failure(2)?.reason == "The folder \(HavenState.clean(haven.file("no-such-folder"))) doesn't exist.")
    }

    @Test func aSessionThatAClientStartsShowsItsTerminalThroughTheDaemon() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let folder = try haven.folder("user/shop")
        let project = try #require(try client.addProject("Shop", folder: folder))

        let id = try #require(try client.startSession(in: project, size: haven.size))
        let window = try KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .terminal, size: haven.size))
        try window.send(.input(Array("echo relay-$((40 + 2))\r".utf8)))

        #expect(try window.waitForOutput(containing: "relay-42") != nil)
        #expect(window.session.id == id)
        #expect(window.session.workingDirectory == HavenState.clean(folder))
        let reported = try #require(try client.session(id) { $0.windows == 1 })
        #expect(reported.project == project)
        #expect(reported.program == .terminal)
        #expect(reported.folder == HavenState.clean(folder))
        #expect(!reported.isEnded)
    }

    @Test func anEndedTerminalLeavesTheWatcherAndItsWindowGetsTheEnd() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let project = try #require(try client.addProject("Shop", folder: haven.folder("user/shop")))
        let id = try #require(try client.startSession(in: project, size: haven.size))
        let window = try KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .terminal, size: haven.size))

        try client.send(.endSession(EndSession(request: 20, session: id)))

        #expect(try client.done(20) != nil)
        #expect(try client.removal(of: id) != nil)
        #expect(try client.session(id, seconds: 0.5) { $0.isEnded } == nil)
        var lastMessages: [WireMessage] = []
        do {
            while true {
                lastMessages.append(try window.nextMessage(timeout: 5000))
            }
        } catch ConnectionError.closed {
        }
        #expect(lastMessages.contains { if case .programExit = $0 { true } else { false } })
    }

    @Test func aCrashedTerminalStaysUntilTheClientClosesIt() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let home = try #require(try client.state()?.projects.first)
        let id = try #require(try client.startSession(in: home.id, size: haven.size))
        try haven.type("kill -SEGV $$\r", in: id)
        let crashed = try #require(try client.session(id) { $0.isEnded })

        try client.send(.closeSession(CloseSession(request: 30, session: id)))

        #expect(crashed.needsClose)
        #expect(try client.done(30) != nil)
        #expect(try client.removal(of: id) != nil)
    }

    @Test func aClientLearnsIfAProgramRunsInATerminal() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let home = try #require(try client.state()?.projects.first)
        let id = try #require(try client.startSession(in: home.id, size: haven.size))
        let started = haven.file("sleep-started")

        let becameIdle = try haven.waitUntilTheShellIsIdle { try client.programRuns(in: id) != false }
        try haven.typeSleep(markedBy: started, in: id)
        _ = try haven.wait { FileManager.default.fileExists(atPath: started) }
        let whileSleeping = try client.programRuns(in: id)

        #expect(becameIdle)
        #expect(whileSleeping == true)
    }

    @Test func aSessionOfTheHavenToolReachesAWatcher() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let home = try #require(try client.state()?.projects.first)

        let id = try haven.launchKeeper(name: "ticket-9", in: haven.userHome)

        let reported = try #require(try client.session(id))
        #expect(reported.project == home.id)
        #expect(reported.program == .other)
        #expect(reported.name == "ticket-9")
        #expect(reported.command == ["/bin/sh"])
    }

    @Test func aClientGetsTheMemoryOfEachSessionThatRuns() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try client.session(id)

        try client.send(.memoryRequest(MemoryRequest(request: 30)))

        let memory = try #require(try client.wait { message -> LinkMemory? in
            guard case .memory(let memory) = message, memory.request == 30 else {
                return nil
            }
            return memory
        })
        #expect(memory.sessions.map(\.session) == [id])
        #expect(memory.sessions.allSatisfy { $0.bytes > 0 })
    }

    @Test func aNameOfTheUserStaysUntilTheSwitchIsOnAgain() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let id = try haven.launchKeeper(command: ["/bin/sh", "-c", "printf '\\033]0;Build\\007'; exec sleep 60"], in: haven.userHome)
        _ = try client.session(id) { $0.name == "Build" }

        try client.send(.renameSession(RenameSession(request: 40, session: id, name: "Release notes")))
        let renamed = try client.session(id) { $0.name == "Release notes" }
        let afterRename = client.received.count
        try client.send(.allowNameChange(AllowNameChange(request: 41, session: id, allowed: true)))
        let allowed = try client.session(id, from: afterRename) { $0.programCanChangeTheName }

        #expect(try client.done(40) != nil)
        #expect(try client.done(41) != nil)
        let renameReport = client.received.firstIndex { if case .sessionChanged(let session) = $0 { session.name == "Release notes" } else { false } }
        let renameAnswer = client.received.firstIndex { if case .done(let done) = $0 { done.request == 40 } else { false } }
        #expect(try #require(renameReport) < #require(renameAnswer))
        #expect(renamed?.programCanChangeTheName == false)
        #expect(allowed?.name == "Build")
        #expect(allowed?.earlierNames == ["Release notes"])
    }

    @Test func aTitleThatChangesOftenReachesTheClientFewerTimesAndItsLastValueArrives() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let script = "i=0; while [ $i -lt 50 ]; do printf '\\033]0;title-%d\\007' $i; i=$((i + 1)); sleep 0.02; done; exec sleep 60"

        let start = Date.now
        let id = try haven.launchKeeper(command: ["/bin/sh", "-c", script], in: haven.userHome)

        let last = try client.session(id, seconds: 30) { $0.name == "title-49" }
        let mostReports = Int(Date.now.timeIntervalSince(start) / 0.25) + 2
        #expect(last != nil)
        #expect(client.reports(of: id).count <= mostReports)
        #expect(client.reports(of: id).count < 50)
    }

    @Test func aSecondDaemonOnTheSameFoldersStopsAndTheFirstKeepsItsSocket() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }

        let second = try haven.startDaemon()
        let stopped = try haven.wait { !second.isRunning }
        let client = try haven.client()

        #expect(stopped)
        #expect(second.terminationStatus == 1)
        #expect(daemon.isRunning)
        #expect(client.haven == haven.storedState()?.haven)
    }

    @Test func aSessionThatDoesNotRunCannotBeOpened() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }

        #expect(throws: ConnectionError.refused("This session no longer exists.")) {
            try KeeperConnection.open(session: .random(), throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .terminal, size: haven.size))
        }
    }

    @Test func theKeeperOfASessionOfTheDaemonContinuesWhenTheDaemonStops() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let project = try #require(try client.addProject("Shop", folder: haven.folder("user/shop")))
        let id = try #require(try client.startSession(in: project, size: haven.size))

        haven.stop(daemon)
        let socketIsGone = !FileManager.default.fileExists(atPath: haven.paths.daemonSocket.path(percentEncoded: false))
        let killedDaemon = try haven.startDaemon()
        kill(killedDaemon.processIdentifier, SIGKILL)
        _ = try haven.wait { !killedDaemon.isRunning }
        let lastDaemon = try haven.startDaemon()
        defer { haven.stop(lastDaemon) }
        let laterClient = try haven.client()
        try laterClient.send(.watch)
        let state = try #require(try laterClient.state())

        #expect(socketIsGone)
        #expect(SessionDirectory(paths: haven.paths).sessions().map(\.id) == [id])
        #expect(state.sessions.map(\.id) == [id])
        #expect(state.sessions.first?.isEnded == false)
    }

    @Test func listShowsTheProjectAndTheMemoryWhenTheDaemonRuns() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let client = try haven.client()
        try client.send(.watch)
        let folder = try haven.folder("user/shop")
        _ = try client.addProject("Shop", folder: folder)
        let id = try haven.launchKeeper(name: "ticket-9", in: folder)
        _ = try client.session(id)

        let table = try runTool(["list"], haven)
        let json = try runTool(["list", "--json"], haven)

        let rows = table.output.split(separator: "\n").map { line in
            line.components(separatedBy: "  ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        #expect(table.code == 0)
        #expect(rows.first == ["ID", "NAME", "STATE", "PROJECT", "PROGRAM", "WINDOWS", "MEMORY", "STARTED", "FOLDER"])
        #expect(rows.last?.prefix(6) == [id.rawValue, "ticket-9", "-", "Shop", "sh", "0"])
        #expect(rows.last?[6].hasSuffix("B") == true)
        let listed = try #require(try JSONSerialization.jsonObject(with: Data(json.output.utf8)) as? [[String: Any]])
        #expect(listed.first?["project"] as? String == "Shop")
        #expect((listed.first?["memory"] as? Int ?? 0) > 0)
        #expect(listed.first?["workingDirectory"] as? String == folder)
    }

    private func runTool(_ arguments: [String], _ haven: TestHaven) throws -> (output: String, code: Int32) {
        let tool = Process()
        tool.executableURL = URL(filePath: TestProducts.haven)
        tool.arguments = arguments
        tool.environment = [HavenVariable.home: haven.paths.home.path(percentEncoded: false), "PATH": "/usr/bin:/bin"]
        let output = Pipe()
        tool.standardOutput = output
        tool.standardError = FileHandle.nullDevice
        try tool.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        tool.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), tool.terminationStatus)
    }
}
