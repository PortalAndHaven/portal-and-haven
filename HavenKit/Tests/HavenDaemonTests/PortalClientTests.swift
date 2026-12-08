import Foundation
import HavenTestSupport
import Synchronization
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenWire

// What a callback of a client gave, for a check in the test.
final class Recorder<Value: Sendable>: Sendable {
    private let values = Mutex<[Value]>([])

    func add(_ value: Value) {
        values.withLock { $0.append(value) }
    }

    var all: [Value] {
        values.withLock { $0 }
    }

    var last: Value? {
        all.last
    }
}

struct PortalClientTests {
    private func connection(to haven: TestHaven) -> (HavenConnection, Recorder<HavenConnection.Status>, Recorder<HavenSnapshot>) {
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 0.2)
        let statuses = Recorder<HavenConnection.Status>()
        let snapshots = Recorder<HavenSnapshot>()
        connection.onStatus = { statuses.add($0) }
        connection.onChange = { snapshots.add($0) }
        return (connection, statuses, snapshots)
    }

    @Test func theConnectionFollowsTheProjectsAndComesBackAfterARestartOfHaven() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let (connection, statuses, snapshots) = connection(to: haven)
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { snapshots.last?.isLoaded == true }

        let project = try #require(try await connection.addProject(name: "Shop", folder: haven.folder("user/shop")))
        let added = try haven.wait { snapshots.last?.project(project) != nil }
        haven.stop(daemon)
        let lost = try haven.wait { if case .offline = statuses.last { true } else { false } }
        let restarted = try haven.startDaemon()
        defer { haven.stop(restarted) }
        let back = try haven.wait { if case .connected = statuses.last { true } else { false } }

        #expect(added)
        #expect(lost)
        #expect(back)
        #expect(statuses.all.first == .connecting)
        #expect(statuses.all.filter { $0 == .connecting }.count == 1)
        #expect(try haven.wait { snapshots.last?.project(project)?.name == "Shop" })
    }

    @Test func theConnectionFollowsTheNameOfTheHavenAndReadsAndChangesItsSettings() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let (connection, _, snapshots) = connection(to: haven)
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { snapshots.last?.isLoaded == true }
        let nameAtTheStart = snapshots.last?.haven?.name
        let storedNameAtTheStart = haven.storedState()?.haven.name

        try await connection.renameHaven(to: "Mac in the office")
        let settingsAtTheStart = try await connection.settings()
        try await connection.changeSettings(to: HavenSettings(keepsMacAwake: false))
        let canOpenAllFiles = try await connection.canOpenAllFiles()

        #expect(nameAtTheStart != nil)
        #expect(nameAtTheStart == storedNameAtTheStart)
        #expect(try haven.wait { snapshots.last?.haven?.name == "Mac in the office" })
        #expect(settingsAtTheStart == HavenSettings(keepsMacAwake: true))
        #expect(try await connection.settings() == HavenSettings(keepsMacAwake: false))
        #expect(canOpenAllFiles == FileAccess.canOpenAllFiles())
    }

    @Test func aHavenOfADifferentVersionGivesTheStatusRefusedWithItsReason() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let connection = HavenConnection(route: .local(haven.paths.daemonSocket), hello: LinkHello(client: .havenApp, name: "old", version: 99), retryDelay: 0.2)
        let statuses = Recorder<HavenConnection.Status>()
        connection.onStatus = { statuses.add($0) }
        defer { connection.stop() }

        connection.start()

        let reason = "This Haven uses version \(LinkProtocol.version) of the messages and the client uses version 99."
        #expect(try haven.wait { statuses.last == .refused(reason) })
        #expect(statuses.all.contains { if case .offline = $0 { true } else { false } } == false)
    }

    @Test func aTryOnRequestDoesNotWaitForThePlannedTry() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 600)
        let statuses = Recorder<HavenConnection.Status>()
        connection.onStatus = { statuses.add($0) }
        defer { connection.stop() }
        connection.start()
        let offline = try haven.wait { statuses.last == .offline("Haven does not run.") }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }

        connection.retryNow()

        #expect(offline)
        #expect(try haven.wait { if case .connected = statuses.last { true } else { false } })
        #expect(statuses.all.filter { $0 == .connecting }.count == 2)
    }

    @Test func aRequestThatFailsThrowsTheReasonOfHaven() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let (connection, _, snapshots) = connection(to: haven)
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { snapshots.last?.isLoaded == true }
        let home = try #require(snapshots.last?.projects.first)

        await #expect(throws: HavenRequestError.failed("The project for the home folder cannot be removed.")) {
            try await connection.removeProject(home.id)
        }
    }

    @Test func aRequestWithoutHavenSaysThatPortalIsOffline() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let (connection, statuses, _) = connection(to: haven)
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { statuses.last == .offline("Haven does not run.") }

        await #expect(throws: HavenRequestError.offline) {
            try await connection.memory()
        }
    }

    @Test func aCrashedTerminalThatTheUserClosesLeavesEachClient() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let (first, _, firstSnapshots) = connection(to: haven)
        let (other, _, otherSnapshots) = connection(to: haven)
        defer {
            first.stop()
            other.stop()
        }
        first.start()
        other.start()
        _ = try haven.wait { firstSnapshots.last?.isLoaded == true && otherSnapshots.last?.isLoaded == true }
        let home = try #require(firstSnapshots.last?.projects.first?.id)
        let id = try #require(try await first.startSession(in: home, program: .terminal, size: haven.size))
        try haven.type("kill -SEGV $$\r", in: id)
        let crashed = try haven.wait { otherSnapshots.last?.session(id)?.needsClose == true }

        try await first.closeSession(id)

        #expect(crashed)
        #expect(try haven.wait { otherSnapshots.last?.isLoaded == true && otherSnapshots.last?.session(id) == nil })
    }

    @Test func havenAnswersWithTheLinesOfTheLook() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let (connection, _, snapshots) = connection(to: haven)
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { snapshots.last?.isLoaded == true }

        let lines = try await connection.appearance()

        #expect(lines.allSatisfy { !$0.hasPrefix("keybind") })
    }

    @Test func havenListsTheFoldersInAFolderWithoutHiddenFoldersAndApps() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let (connection, _, snapshots) = connection(to: haven)
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { snapshots.last?.isLoaded == true }
        for name in ["user/webshop", "user/Admin portal", "user/.cache", "user/Tool.app"] {
            _ = try haven.folder(name)
        }
        try Data().write(to: URL(filePath: haven.file("user/notes.txt")))

        let listed = try await connection.folders(in: haven.userHome)

        #expect(listed.path == HavenState.clean(haven.userHome))
        #expect(listed.folders == ["Admin portal", "webshop"])
        await #expect(throws: HavenRequestError.failed("The folder \(HavenState.clean(haven.file("gone"))) does not exist.")) {
            try await connection.folders(in: haven.file("gone"))
        }
    }

    @Test func aStreamShowsTheTerminalOfASessionAndReportsItsEnd() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let (connection, _, snapshots) = connection(to: haven)
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { snapshots.last?.isLoaded == true }
        let project = try #require(try await connection.addProject(name: "Shop", folder: haven.folder("user/shop")))
        let id = try #require(try await connection.startSession(in: project, program: .terminal, size: haven.size))
        let stream = SessionStream(session: id, socket: haven.paths.daemonSocket)
        let output = Recorder<Data>()
        let ends = Recorder<SessionStream.End>()
        stream.onOutput = { output.add($0) }
        stream.onEnd = { ends.add($0) }
        let text = { String(decoding: output.all.reduce(Data(), +), as: UTF8.self) }

        stream.layoutChanged(to: TerminalSize(columns: 100, rows: 30, cellWidth: 8, cellHeight: 17))
        stream.engineChanged(columns: 80, rows: 24)
        let waitedForTheEngine = try !haven.wait(seconds: 0.5) { !output.all.isEmpty }
        stream.engineChanged(columns: 100, rows: 30)
        let opened = try haven.wait { !output.all.isEmpty }
        stream.typed(Data("echo stream-$((5 + 6))\r".utf8))
        let typed = try haven.wait { text().contains("stream-11") }
        try await connection.endSession(id)
        let ended = try haven.wait { ends.last != nil }

        #expect(waitedForTheEngine)
        #expect(opened)
        #expect(typed)
        #expect(ended)
        #expect(ends.all.count == 1)
        if case .programEnded = ends.last {
        } else {
            Issue.record("The stream did not report the end of the program: \(String(describing: ends.last))")
        }
    }

    @Test func aKeyBeforeTheConnectionWaitsForIt() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }
        let stream = SessionStream(session: id, socket: haven.paths.daemonSocket)
        let output = Recorder<Data>()
        stream.onOutput = { output.add($0) }
        let text = { String(decoding: output.all.reduce(Data(), +), as: UTF8.self) }

        stream.typed(Data("echo early-$((2 + 5))\r".utf8))
        stream.layoutChanged(to: haven.size)
        stream.engineChanged(columns: haven.size.columns, rows: haven.size.rows)

        #expect(try haven.wait { text().contains("early-7") })
        stream.leave()
    }

    @Test func aStreamThatLeavesKeepsTheSessionAndReportsNoEnd() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        let stream = SessionStream(session: id, socket: haven.paths.daemonSocket)
        let output = Recorder<Data>()
        let ends = Recorder<SessionStream.End>()
        stream.onOutput = { output.add($0) }
        stream.onEnd = { ends.add($0) }
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }

        stream.layoutChanged(to: haven.size)
        stream.engineChanged(columns: haven.size.columns, rows: haven.size.rows)
        _ = try haven.wait { !output.all.isEmpty }
        stream.leave()
        try await Task.sleep(for: .milliseconds(500))

        #expect(ends.all.isEmpty)
        #expect(SessionDirectory(paths: haven.paths).sessions().map(\.id) == [id])
    }
}
