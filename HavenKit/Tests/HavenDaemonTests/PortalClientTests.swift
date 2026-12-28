import Foundation
import HavenTestSupport
import Synchronization
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenDaemon
@testable import HavenLink
@testable import HavenScreen
@testable import HavenWire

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
        try await connection.changeSettings(to: HavenSettings(awakeTime: .never))
        let canOpenAllFiles = try await connection.canOpenAllFiles()

        #expect(nameAtTheStart != nil)
        #expect(nameAtTheStart == storedNameAtTheStart)
        #expect(try haven.wait { snapshots.last?.haven?.name == "Mac in the office" })
        #expect(settingsAtTheStart == HavenSettings(awakeTime: .whileBusy))
        #expect(try await connection.settings() == HavenSettings(awakeTime: .never))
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

        let reason = "Haven on the Mac and this app use different versions (\(LinkProtocol.version) and 99). Update both to the latest version."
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
        let offline = try haven.wait { statuses.last == .offline("Haven isn't running.") }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }

        connection.retryNow()

        #expect(offline)
        #expect(try haven.wait { if case .connected = statuses.last { true } else { false } })
        #expect(statuses.all.filter { $0 == .connecting }.count == 2)
    }

    private func connection(to haven: TestHaven, _ quickTries: QuickTries, version: UInt16 = LinkProtocol.version) -> (HavenConnection, Recorder<HavenConnection.Status>, Recorder<Bool>) {
        let hello = LinkHello(client: .portal, name: "test", version: version)
        let connection = HavenConnection(route: .local(haven.paths.daemonSocket), hello: hello, retryDelay: 600, quickTries: quickTries)
        let statuses = Recorder<HavenConnection.Status>()
        let triesSoon = Recorder<Bool>()
        connection.onStatus = { statuses.add($0) }
        connection.onQuickTries = { triesSoon.add($0) }
        return (connection, statuses, triesSoon)
    }

    @Test func aHavenThatIsBackSoonAfterALostConnectionGetsAQuickTry() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let (connection, statuses, triesSoon) = connection(to: haven, QuickTries(delay: 0.1, time: .seconds(60)))
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { if case .connected = statuses.last { true } else { false } }

        haven.stop(daemon)
        let lost = try haven.wait { if case .offline = statuses.last { true } else { false } }
        let restarted = try haven.startDaemon()
        defer { haven.stop(restarted) }
        let back = try haven.wait { if case .connected = statuses.last { true } else { false } }

        #expect(lost)
        #expect(back)
        #expect(triesSoon.all == [true])
    }

    @Test func theQuickTriesEndWhenHavenStaysAway() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let (connection, statuses, triesSoon) = connection(to: haven, QuickTries(delay: 0.1, time: .milliseconds(500)))
        defer { connection.stop() }

        connection.start()
        let ended = try haven.wait { triesSoon.last == false }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        usleep(500_000)

        #expect(ended)
        #expect(triesSoon.all == [true, false])
        #expect(statuses.all == [.connecting, .offline(HavenConnection.notRunning)])
    }

    @Test func aHavenThatRefusesThisClientGetsNoQuickTry() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let (connection, statuses, triesSoon) = connection(to: haven, QuickTries(delay: 0.1, time: .seconds(60)), version: 99)
        defer { connection.stop() }

        connection.start()
        let refused = try haven.wait { if case .refused = statuses.last { true } else { false } }

        #expect(refused)
        #expect(triesSoon.all.isEmpty)
    }

    @Test func aTryWithAResultTellsIfHavenAnswers() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 600)
        let statuses = Recorder<HavenConnection.Status>()
        connection.onStatus = { statuses.add($0) }
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { statuses.last == .offline(HavenConnection.notRunning) }

        let withoutHaven = await connection.tryNow()
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let withHaven = await connection.tryNow()
        let whileConnected = await connection.tryNow()
        let isConnected = if case .connected = withHaven { true } else { false }

        #expect(withoutHaven == .offline("Haven isn't running."))
        #expect(isConnected)
        #expect(whileConnected == withHaven)
    }

    @Test func aTryWithAResultRunsNoTryBeforeTheStart() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let connection = HavenConnection(socket: haven.paths.daemonSocket, client: .portal, name: "test", retryDelay: 600)

        let neverStarted = await connection.tryNow()

        #expect(neverStarted == .connecting)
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

        await #expect(throws: HavenRequestError.failed("The Home folder project can't be removed.")) {
            try await connection.removeProject(home.id)
        }
    }

    @Test func aRequestWithoutHavenSaysThatPortalIsOffline() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let (connection, statuses, _) = connection(to: haven)
        defer { connection.stop() }
        connection.start()
        _ = try haven.wait { statuses.last == .offline("Haven isn't running.") }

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
        await #expect(throws: HavenRequestError.failed("The folder \(HavenState.clean(haven.file("gone"))) doesn't exist.")) {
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

    // In `haven attach` this key leaves the session.
    @Test func controlBackslashInPortalGoesToTheProgram() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }
        let stream = SessionStream(session: id, socket: haven.paths.daemonSocket)
        let output = Recorder<Data>()
        let ends = Recorder<SessionStream.End>()
        stream.onOutput = { output.add($0) }
        stream.onEnd = { ends.add($0) }
        let text = { String(decoding: output.all.reduce(Data(), +), as: UTF8.self) }
        stream.layoutChanged(to: haven.size)
        stream.engineChanged(columns: haven.size.columns, rows: haven.size.rows)
        stream.typed(Data("sh -c 'stty -isig; echo ready-$((4 + 4)); cat -v'\r".utf8))
        let isReady = try haven.wait { text().contains("ready-8") }

        stream.typed(Data("a\u{1C}b\r".utf8))
        let arrived = try haven.wait { text().contains("a^\\b") }

        #expect(isReady)
        #expect(arrived)
        #expect(ends.all.isEmpty)
        stream.leave()
    }

    // A Mac with much work can need some seconds for the answer of a keeper.
    @Test func aStreamWaitsForAKeeperThatIsSlow() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        let keepers = Recorder<Int32>()
        _ = try haven.wait {
            if let opened = try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control)) {
                keepers.add(opened.session.keeperProcess)
            }
            return keepers.last != nil
        }
        let keeper = try #require(keepers.last)
        let stream = SessionStream(session: id, socket: haven.paths.daemonSocket)
        let output = Recorder<Data>()
        let ends = Recorder<SessionStream.End>()
        stream.onOutput = { output.add($0) }
        stream.onEnd = { ends.add($0) }

        kill(keeper, SIGSTOP)
        stream.layoutChanged(to: haven.size)
        stream.engineChanged(columns: haven.size.columns, rows: haven.size.rows)
        usleep(3_000_000)
        kill(keeper, SIGCONT)

        #expect(try haven.wait { !output.all.isEmpty })
        #expect(ends.all.isEmpty)
        stream.leave()
    }

    // Haven gives a person no reason that Portal does not know. A changed Haven can.
    @Test func aSharedSessionShowsNoReasonThatPortalDoesNotKnow() throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let missing = try #require(SessionID("abcdefgh"))
        let route = HavenRoute.local(haven.paths.daemonSocket)
        let ends = [false, true].map { onlyLooks in
            let stream = SessionStream(session: missing, route: route, onlyLooks: onlyLooks)
            let ends = Recorder<SessionStream.End>()
            stream.onEnd = { ends.add($0) }
            stream.layoutChanged(to: haven.size)
            stream.engineChanged(columns: haven.size.columns, rows: haven.size.rows)
            return ends
        }

        _ = try haven.wait { ends.allSatisfy { $0.last != nil } }

        #expect(ends.map(\.last) == [.refused(StateError.sessionNotFound.description), .refused(ReasonForAPerson.isNotKnown)])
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

    private static let wide = TerminalSize(columns: 100, rows: 30, cellWidth: 8, cellHeight: 17)
    private static let narrow = TerminalSize(columns: 60, rows: 20, cellWidth: 8, cellHeight: 17)

    // A window of Portal on the session, with the screen that it got.
    private func window(on id: SessionID, of haven: TestHaven, size: TerminalSize) throws -> (stream: SessionStream, text: @Sendable () -> String) {
        let stream = SessionStream(session: id, socket: haven.paths.daemonSocket)
        let output = Recorder<Data>()
        stream.onOutput = { output.add($0) }
        stream.layoutChanged(to: size)
        stream.engineChanged(columns: size.columns, rows: size.rows)
        _ = try haven.wait { !output.all.isEmpty }
        return (stream, { String(decoding: output.all.reduce(Data(), +), as: UTF8.self) })
    }

    private func size(of id: SessionID, in haven: TestHaven) -> TerminalSize? {
        SessionDirectory(paths: haven.paths).sessions().first { $0.id == id }?.size
    }

    private struct SizeReport: Sendable {
        let note: SessionSizeNote
        let number: Int
        let time: ContinuousClock.Instant
    }

    // A window of Portal that follows the size of the session. It does not wait for its screen:
    // the stream keeps the screen until the test answers the size report. The window keeps the
    // time of each size report and of each piece of output. So a test can compare the times and
    // does not depend on how fast the Mac runs it.
    private func windowThatFollowsTheSize(
        on id: SessionID,
        of haven: TestHaven,
        size: TerminalSize,
        longestWaitForTheView: DispatchTimeInterval = .seconds(60)
    ) -> (stream: SessionStream, reports: Recorder<SizeReport>, output: Recorder<ContinuousClock.Instant>) {
        let stream = SessionStream(session: id, socket: haven.paths.daemonSocket)
        let reports = Recorder<SizeReport>()
        let output = Recorder<ContinuousClock.Instant>()
        stream.longestWaitForTheView = longestWaitForTheView
        stream.onSessionSize = { reports.add(SizeReport(note: $0, number: $1, time: .now)) }
        stream.onOutput = { _ in output.add(.now) }
        stream.layoutChanged(to: size)
        stream.engineChanged(columns: size.columns, rows: size.rows)
        return (stream, reports, output)
    }

    @Test func theStreamKeepsTheScreenOfTheSessionUntilTheEngineOfTheViewIsReadyForIt() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }
        let active = try window(on: id, of: haven, size: Self.wide)
        let viewer = windowThatFollowsTheSize(on: id, of: haven, size: Self.narrow)
        defer {
            active.stream.leave()
            viewer.stream.leave()
        }
        let gotTheSize = try haven.wait { !viewer.reports.all.isEmpty }
        let report = try #require(viewer.reports.all.first)

        try await Task.sleep(for: .milliseconds(300))
        // The view shows the columns of the session now. Its engine still has the grid of before.
        viewer.stream.viewShows(columns: Self.wide.columns, rows: 70, forSizeReport: report.number)
        try await Task.sleep(for: .milliseconds(300))
        let engineWasReadyAt = ContinuousClock.now
        viewer.stream.engineChanged(columns: Self.wide.columns, rows: 70)
        let gotTheScreen = try haven.wait { !viewer.output.all.isEmpty }
        let screenCameAt = try #require(viewer.output.all.first)

        #expect(gotTheSize)
        #expect(report.note == SessionSizeNote(size: Self.wide, isOfThisWindow: false))
        #expect(gotTheScreen)
        #expect(screenCameAt >= engineWasReadyAt)
    }

    @Test func anAnswerForAnEarlierSizeReportDoesNotGiveTheScreen() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }
        let active = try window(on: id, of: haven, size: Self.wide)
        let viewer = windowThatFollowsTheSize(on: id, of: haven, size: Self.narrow)
        defer {
            active.stream.leave()
            viewer.stream.leave()
        }
        _ = try haven.wait { !viewer.reports.all.isEmpty }
        let report = try #require(viewer.reports.all.first)

        viewer.stream.viewShows(columns: Self.narrow.columns, rows: Self.narrow.rows, forSizeReport: report.number - 1)
        try await Task.sleep(for: .milliseconds(300))
        let theRightAnswerWasAt = ContinuousClock.now
        viewer.stream.viewShows(columns: Self.narrow.columns, rows: Self.narrow.rows, forSizeReport: report.number)
        let gotTheScreen = try haven.wait { !viewer.output.all.isEmpty }
        let screenCameAt = try #require(viewer.output.all.first)

        #expect(gotTheScreen)
        #expect(screenCameAt >= theRightAnswerWasAt)
    }

    // The terminal of a window that gets smaller at the moment that a screen for its size of before arrives.
    // With `answersAfter`, its view needs that time for each size, as the view of an app does.
    private final class TerminalThatGetsSmaller: Sendable {
        let screen: Mutex<ScreenCopy>
        let notes = Recorder<SessionSizeNote>()
        let output = Recorder<Data>()
        private let answers = DispatchQueue(label: "test.view")

        init(_ stream: SessionStream, from size: TerminalSize, to smaller: TerminalSize, answersAfter delay: DispatchTimeInterval? = nil) throws {
            screen = Mutex(try ScreenCopy(columns: size.columns, rows: size.rows))
            stream.longestWaitForTheView = .seconds(60)
            stream.onOutput = { [self] data in
                screen.withLock { $0.write(Array(data)) }
                output.add(data)
            }
            stream.onSessionSize = { [self, weak stream] note, number in
                notes.add(note)
                let now = note.isOfThisWindow ? smaller : note.size
                let answer: @Sendable () -> Void = { [self, weak stream] in
                    screen.withLock { $0.resize(columns: now.columns, rows: now.rows, cellWidth: now.cellWidth, cellHeight: now.cellHeight) }
                    if note.isOfThisWindow {
                        stream?.layoutChanged(to: now)
                    }
                    stream?.engineChanged(columns: now.columns, rows: now.rows)
                    stream?.viewShows(columns: now.columns, rows: now.rows, forSizeReport: number)
                }
                guard let delay else {
                    answer()
                    return
                }
                answers.asyncAfter(deadline: .now() + delay, execute: answer)
            }
            stream.layoutChanged(to: size)
            stream.engineChanged(columns: size.columns, rows: size.rows)
        }

        var text: String {
            screen.withLock { $0.plainText() }
        }

        var window: String {
            screen.withLock { $0.visibleText() }
        }
    }

    private static let short = TerminalSize(columns: 60, rows: 12, cellWidth: 8, cellHeight: 17)
    // The test shell has no TERM, so `clear` does nothing there.
    private static let emptyWindowWithOneLine = "printf '\\033[H\\033[2Jfirst-%s\\n' $((3 + 4))\r"

    // A screen for more rows would move its first lines out of the window.
    @Test func aWindowThatGetsSmallerWhileItConnectsGetsAScreenForItsNewSize() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }
        let before = try window(on: id, of: haven, size: Self.narrow)
        before.stream.typed(Data(Self.emptyWindowWithOneLine.utf8))
        _ = try haven.wait { before.text().contains("first-7") }
        before.stream.leave()
        let stream = SessionStream(session: id, socket: haven.paths.daemonSocket)
        defer { stream.leave() }

        let terminal = try TerminalThatGetsSmaller(stream, from: Self.narrow, to: Self.short)
        let gotTheScreen = try haven.wait { !terminal.output.all.isEmpty }

        #expect(gotTheScreen)
        #expect(terminal.window.hasPrefix("first-7"))
        #expect(terminal.notes.last?.size == Self.short)
        #expect(try haven.wait { size(of: id, in: haven) == Self.short })
    }

    @Test func aWindowThatGetsSmallerWhileItTakesTheSessionGetsAScreenForItsNewSize() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }
        let other = try window(on: id, of: haven, size: Self.wide)
        other.stream.typed(Data(Self.emptyWindowWithOneLine.utf8))
        _ = try haven.wait { other.text().contains("first-7") }
        let stream = SessionStream(session: id, socket: haven.paths.daemonSocket)
        defer {
            other.stream.leave()
            stream.leave()
        }
        let terminal = try TerminalThatGetsSmaller(stream, from: Self.narrow, to: Self.short)
        let sawTheSessionOfTheOther = try haven.wait { terminal.text.contains("first-7") }

        stream.userIsHere()
        let tookTheSession = try haven.wait { size(of: id, in: haven) == Self.short }
        let gotTheScreen = try haven.wait { terminal.notes.last?.size == Self.short && terminal.window.hasPrefix("first-7") }

        #expect(sawTheSessionOfTheOther)
        #expect(tookTheSession)
        #expect(gotTheScreen)
        #expect(terminal.text.components(separatedBy: "first-7").count == 2)
    }

    // Haven sends the screen for the size of the other window, and directly after it the one for this window.
    @Test func eachScreenShowsAtItsOwnSizeWhenTheViewNeedsAMoment() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }
        let other = try window(on: id, of: haven, size: Self.wide)
        other.stream.typed(Data(Self.emptyWindowWithOneLine.utf8))
        _ = try haven.wait { other.text().contains("first-7") }
        let stream = SessionStream(session: id, socket: haven.paths.daemonSocket)
        defer {
            other.stream.leave()
            stream.leave()
        }

        stream.userIsHere()
        let terminal = try TerminalThatGetsSmaller(stream, from: Self.narrow, to: Self.narrow, answersAfter: .milliseconds(150))
        let gotTheScreen = try haven.wait { terminal.notes.last?.size == Self.narrow && terminal.window.hasPrefix("first-7") && terminal.output.all.count > 1 }

        #expect(gotTheScreen)
        #expect(terminal.notes.all.map(\.size) == [Self.wide, Self.narrow])
        #expect(terminal.text.components(separatedBy: "first-7").count == 2)
    }

    // A fault in a view must not leave a window with no screen.
    @Test func aViewThatDoesNotAnswerGetsTheScreenAfterAMoment() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }
        let viewer = windowThatFollowsTheSize(on: id, of: haven, size: Self.narrow, longestWaitForTheView: .milliseconds(500))
        defer { viewer.stream.leave() }
        _ = try haven.wait { !viewer.reports.all.isEmpty }
        let report = try #require(viewer.reports.all.first)

        let gotTheScreen = try haven.wait { !viewer.output.all.isEmpty }
        let screenCameAt = try #require(viewer.output.all.first)

        #expect(report.note == SessionSizeNote(size: Self.narrow, isOfThisWindow: true))
        #expect(gotTheScreen)
        #expect(screenCameAt - report.time >= .milliseconds(450))
    }

    @Test func theSessionTakesTheSizeOfTheWindowWhereTheUserIs() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }
        let first = try window(on: id, of: haven, size: Self.wide)
        let second = try window(on: id, of: haven, size: Self.narrow)
        defer {
            first.stream.leave()
            second.stream.leave()
        }
        let sizeWithTwoWindows = size(of: id, in: haven)

        second.stream.userIsHere()
        let tookTheSecond = try haven.wait { size(of: id, in: haven) == Self.narrow }
        first.stream.focusChanged(to: true)
        let tookTheFirst = try haven.wait { size(of: id, in: haven) == Self.wide }
        // A window sends one report in each half second.
        try await Task.sleep(for: .milliseconds(600))
        second.stream.userIsHere()
        let tookTheSecondAgain = try haven.wait { size(of: id, in: haven) == Self.narrow }

        #expect(sizeWithTwoWindows == Self.wide)
        #expect(tookTheSecond)
        #expect(tookTheFirst)
        #expect(tookTheSecondAgain)
    }

    // The engine of a window in the background of the Mac reports the focus too. Only the window
    // itself knows if the user is there.
    @Test func theFocusReportOfTheEngineDoesNotGiveTheSessionToAWindow() async throws {
        let haven = try TestHaven()
        defer { haven.cleanUp() }
        let daemon = try haven.startDaemon()
        defer { haven.stop(daemon) }
        let id = try haven.launchKeeper(in: haven.userHome)
        _ = try haven.wait { (try? KeeperConnection.open(session: id, throughDaemon: haven.paths.daemonSocket, hello: Hello(kind: .control))) != nil }
        let first = try window(on: id, of: haven, size: Self.wide)
        let second = try window(on: id, of: haven, size: Self.narrow)
        defer {
            first.stream.leave()
            second.stream.leave()
        }

        second.stream.typed(Data("\u{1B}[I".utf8))
        first.stream.typed(Data("echo after-$((3 + 4))\r".utf8))
        let typed = try haven.wait { first.text().contains("after-7") }

        #expect(typed)
        #expect(size(of: id, in: haven) == Self.wide)
    }
}
