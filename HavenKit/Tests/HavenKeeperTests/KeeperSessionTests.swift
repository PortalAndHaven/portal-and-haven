import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenWire

struct KeeperSessionTests {
    private let wide = TerminalSize(columns: 100, rows: 30)
    private let narrow = TerminalSize(columns: 60, rows: 20)

    // Another test of this process can start a program with fork at this moment. The new child
    // then keeps a copy of the socket open for a moment, and a connect still works in that time.
    private func waitUntilNobodyListens(on socket: URL) -> Bool {
        let deadline = Date.now.addingTimeInterval(5)
        while Date.now < deadline {
            do {
                Descriptor.close(try UnixSocket.connect(to: socket))
            } catch let error as SystemError where error.code == ECONNREFUSED {
                return true
            } catch {
                return false
            }
            usleep(5000)
        }
        return false
    }

    @Test func aClientSeesTheOutputOfTheProgram() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)

        try terminal.type("echo result-$((40+2))\r")

        #expect(terminal.waitForText("result-42"))
    }

    @Test func aNewClientGetsTheScreenAgain() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session)
        try first.type("echo result-$((40+2))\r")
        #expect(first.waitForText("result-42\n$"))
        first.disappear()

        let second = try TestTerminal(session)

        #expect(second.waitForText("result-42\n$"))
        #expect(second.screen.plainText() == first.screen.plainText())
        #expect(second.screen.cursor == first.screen.cursor)
    }

    @Test func aNewClientGetsTheScrollbackAgain() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session)
        try first.type("seq 1 300; echo end-$((1+1))-list\r")
        #expect(first.waitForText("end-2-list\n$"))
        first.disappear()

        let second = try TestTerminal(session)

        #expect(second.waitForText("end-2-list\n$"))
        #expect(second.screen.scrollbackRows == first.screen.scrollbackRows)
        #expect(second.screen.plainText() == first.screen.plainText())
        #expect(second.screen.plainText().contains("\n57\n58\n"))
    }

    @Test func aLongScrollbackComesBackInMoreThanOneMessage() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session)
        try first.type("seq -f '%g: a longer line of text that fills the scrollback 0123456789' 1 8000; echo end-$((1+1))-list\r")
        #expect(first.waitForText("end-2-list\n$", seconds: 30))
        first.disappear()

        let second = try TestTerminal(session)

        #expect(second.waitForText("end-2-list\n$", seconds: 30))
        #expect(second.receivedBytes > WireFrame.largestOutputPiece)
        #expect(second.screen.scrollbackRows == first.screen.scrollbackRows)
        #expect(second.screen.plainText() == first.screen.plainText())
    }

    @Test func twoClientsSeeTheSameOutput() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session)
        let second = try TestTerminal(session)
        #expect(first.waitForText("$"))
        #expect(second.waitForText("$"))

        try first.type("echo shared-$((1+1))\r")

        #expect(first.waitForText("shared-2"))
        #expect(second.waitForText("shared-2"))
    }

    @Test func aClientThatDisappearsDoesNotEndTheSession() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session)
        try first.type("echo before\r")
        #expect(first.waitForText("before"))

        first.disappear()
        let second = try TestTerminal(session)
        try second.type("echo after\r")

        #expect(second.waitForText("after"))
        #expect(session.isRunning)
    }

    @Test func theProgramGetsTheSizeOfTheFirstClient() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session, size: wide)

        try terminal.type("stty size\r")

        #expect(terminal.waitForText("30 100"))
    }

    @Test func theSessionTakesTheSizeOfTheClientThatTypes() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session, size: wide)
        #expect(first.waitForText("$"))
        let second = try TestTerminal(session, size: narrow)
        #expect(second.waitForText("$"))

        try second.type("stty size\r")

        #expect(second.waitForText("20 60"))
        #expect(session.info?.size == narrow)
    }

    @Test func theSessionTakesTheSizeOfTheWindowThatReportsTheFocus() throws {
        let session = try TestSession(command: ["/bin/sh", "-c", "trap 'stty size' WINCH; echo ready; while true; do sleep 0.1; done"])
        defer { session.end() }
        let first = try TestTerminal(session, size: wide)
        #expect(first.waitForText("ready"))
        let second = try TestTerminal(session, size: narrow)
        #expect(second.waitForText("ready"))
        let sizeWithTwoWindows = session.info?.size

        try second.send(.focus(true))

        #expect(sizeWithTwoWindows == wide)
        #expect(second.waitForText("20 60"))
        #expect(session.info?.size == narrow)
    }

    @Test func aWindowThatLosesTheFocusDoesNotGetTheSession() throws {
        let session = try TestSession()
        defer { session.end() }
        let active = try TestTerminal(session, size: wide)
        #expect(active.waitForText("$"))
        let viewer = try TestTerminal(session, size: narrow)
        #expect(viewer.waitForText("$"))

        try viewer.send(.focus(false))
        try active.type("stty size\r")

        #expect(active.waitForText("30 100"))
        #expect(session.info?.size == wide)
    }

    @Test func aWindowWithTheFocusGetsTheSessionWhenTheActiveWindowLeaves() throws {
        let session = try TestSession()
        defer { session.end() }
        let oldest = try TestTerminal(session, size: wide)
        #expect(oldest.waitForText("$"))
        let withTheFocus = try TestTerminal(session, size: narrow)
        #expect(withTheFocus.waitForText("$"))
        try oldest.send(.focus(false))
        let active = try TestTerminal(session, size: TerminalSize(columns: 90, rows: 25))
        try active.type("stty size\r")
        #expect(active.waitForText("25 90"))

        active.disappear()

        #expect(withTheFocus.wait { session.info?.size == narrow })
    }

    @Test func aWindowThatFollowsTheSizeGetsItBeforeItsFirstScreen() throws {
        let session = try TestSession()
        defer { session.end() }
        let active = try TestTerminal(session, size: wide, followsTheSize: true)
        #expect(active.waitForText("$"))

        let viewer = try TestTerminal(session, size: narrow, followsTheSize: true)
        #expect(viewer.waitForText("$"))

        #expect(active.sizeNotes.map(\.note) == [SessionSizeNote(size: wide, isOfThisWindow: true)])
        #expect(viewer.sizeNotes.map(\.note) == [SessionSizeNote(size: wide, isOfThisWindow: false)])
        #expect(active.sizeNotes.first?.bytesBefore == 0)
        #expect(viewer.sizeNotes.first?.bytesBefore == 0)
    }

    @Test func aWindowThatFollowsTheSizeGetsEachNewSizeBeforeItsNewScreen() throws {
        let session = try TestSession()
        defer { session.end() }
        let active = try TestTerminal(session, size: wide, followsTheSize: true)
        #expect(active.waitForText("$"))
        let viewer = try TestTerminal(session, size: narrow, followsTheSize: true)
        #expect(viewer.waitForText("$"))
        let larger = TerminalSize(columns: 120, rows: 40)
        let bytesOfTheFirstScreen = viewer.receivedBytes

        try active.resize(to: larger)
        let gotTheNewSize = viewer.wait { viewer.sizeNotes.count == 2 }
        let gotANewScreen = viewer.wait { viewer.receivedBytes > bytesOfTheFirstScreen }

        #expect(gotTheNewSize)
        #expect(gotANewScreen)
        #expect(viewer.sizeNotes.last?.note == SessionSizeNote(size: larger, isOfThisWindow: false))
        #expect(viewer.sizeNotes.last?.bytesBefore == bytesOfTheFirstScreen)
    }

    // The session follows the window that changes its own size. That window draws its screen
    // again itself.
    @Test func theWindowThatChangesItsOwnSizeGetsNoMessageAboutIt() throws {
        let session = try TestSession()
        defer { session.end() }
        let active = try TestTerminal(session, size: wide, followsTheSize: true)
        #expect(active.waitForText("$"))

        try active.resize(to: TerminalSize(columns: 120, rows: 40))
        try active.type("stty size\r")

        #expect(active.waitForText("40 120"))
        #expect(active.sizeNotes.count == 1)
    }

    @Test func theWindowThatGetsTheSessionHearsThatTheSessionHasItsSize() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session, size: wide, followsTheSize: true)
        #expect(first.waitForText("$"))
        let second = try TestTerminal(session, size: narrow, followsTheSize: true)
        #expect(second.waitForText("$"))

        try second.send(.focus(true))
        let secondHeard = second.wait { second.sizeNotes.count == 2 }
        let firstHeard = first.wait { first.sizeNotes.count == 2 }

        #expect(secondHeard)
        #expect(firstHeard)
        #expect(second.sizeNotes.last?.note == SessionSizeNote(size: narrow, isOfThisWindow: true))
        #expect(first.sizeNotes.last?.note == SessionSizeNote(size: narrow, isOfThisWindow: false))
    }

    // No window gets a new screen here, because the session keeps its size. The size message
    // is then the only way for a window to know that the session follows it now.
    @Test func twoWindowsOfTheSameSizeHearWhichOneHasTheSession() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session, size: wide, followsTheSize: true)
        #expect(first.waitForText("$"))
        let second = try TestTerminal(session, size: wide, followsTheSize: true)
        #expect(second.waitForText("$"))
        first.waitUntilQuiet(for: 0.5)
        second.waitUntilQuiet(for: 0.5)
        let bytesOfTheSecond = second.receivedBytes

        try second.send(.focus(true))
        let secondHeard = second.wait { second.sizeNotes.count == 2 }
        let firstHeard = first.wait { first.sizeNotes.count == 2 }

        #expect(secondHeard)
        #expect(firstHeard)
        #expect(second.sizeNotes.last?.note == SessionSizeNote(size: wide, isOfThisWindow: true))
        #expect(first.sizeNotes.last?.note == SessionSizeNote(size: wide, isOfThisWindow: false))
        #expect(second.receivedBytes == bytesOfTheSecond)
    }

    // A window of before the size message does not know it and would close its connection.
    @Test func aWindowThatDoesNotFollowTheSizeGetsNoMessageAboutIt() throws {
        let session = try TestSession()
        defer { session.end() }
        let active = try TestTerminal(session, size: wide)
        #expect(active.waitForText("$"))
        let viewer = try TestTerminal(session, size: narrow)
        #expect(viewer.waitForText("$"))

        try active.resize(to: TerminalSize(columns: 120, rows: 40))
        try viewer.send(.focus(true))
        try viewer.type("stty size\r")

        #expect(viewer.waitForText("20 60"))
        #expect(active.wait { session.info?.size == narrow })
        #expect(active.sizeNotes.isEmpty)
        #expect(viewer.sizeNotes.isEmpty)
    }

    @Test func aResizeOfTheActiveClientReachesTheProgram() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session, size: wide)
        #expect(terminal.waitForText("$"))

        try terminal.send(.resize(TerminalSize(columns: 120, rows: 40)))
        try terminal.type("stty size\r")

        #expect(terminal.waitForText("40 120"))
    }

    @Test func aResizeOfAClientThatOnlyLooksChangesNothing() throws {
        let session = try TestSession()
        defer { session.end() }
        let active = try TestTerminal(session, size: wide)
        #expect(active.waitForText("$"))
        let viewer = try TestTerminal(session, size: narrow)
        #expect(viewer.waitForText("$"))

        try viewer.send(.resize(TerminalSize(columns: 50, rows: 10)))
        try active.type("stty size\r")

        #expect(active.waitForText("30 100"))
    }

    @Test func theExitCodeOfTheProgramReachesTheClient() throws {
        let session = try TestSession(command: ["/bin/sh", "-c", "read line; exit 3"])
        defer { session.end() }
        let terminal = try TestTerminal(session)

        try terminal.type("\r")

        #expect(terminal.wait { terminal.programExit != nil })
        #expect(terminal.programExit == ProgramExit(code: 3, signal: nil, requested: false))
        #expect(session.waitUntilGone())
    }

    @Test func endStopsTheProgramAndRemovesTheSocket() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))

        try session.control().send(.endProgram)

        #expect(terminal.wait { terminal.programExit != nil })
        #expect(terminal.programExit?.signal == SIGHUP)
        #expect(terminal.programExit?.requested == true)
        #expect(session.waitUntilGone())
    }

    @Test func aProgramThatIgnoresTheHangupIsKilled() throws {
        let session = try TestSession(command: ["/bin/sh", "-c", "trap '' HUP; echo ready; while true; do sleep 1; done"])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("ready"))

        try session.control().send(.endProgram)

        #expect(terminal.wait(seconds: 15) { terminal.programExit != nil })
        #expect(terminal.programExit?.signal == SIGKILL)
        #expect(terminal.programExit?.requested == true)
    }

    @Test func aDetachPutsTheTerminalBackAndKeepsTheSession() throws {
        let session = try TestSession(command: ["/bin/sh", "-c", "printf '\\033[?1049h\\033[?2004hfull screen'; sleep 60"])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("full screen"))
        #expect(terminal.screen.isAlternateScreen)

        try terminal.send(.detach)

        #expect(terminal.wait { terminal.wasDetached })
        #expect(!terminal.screen.isAlternateScreen)
        #expect(!terminal.screen.isModeSet(.bracketedPaste))
        #expect(session.isRunning)
    }

    @Test func detachClientsMakesEachWindowLeave() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session)
        let second = try TestTerminal(session)
        #expect(first.waitForText("$"))
        #expect(second.waitForText("$"))

        try session.control().send(.detachClients)

        #expect(first.wait { first.wasDetached })
        #expect(second.wait { second.wasDetached })
        #expect(session.isRunning)
    }

    @Test func theProgramKnowsItsSession() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)

        try terminal.type("echo id=$HAVEN_SESSION=\r")

        #expect(terminal.waitForText("id=\(session.id.rawValue)="))
    }

    @Test func theProgramKnowsTheHavenToolOfItsSession() throws {
        let session = try TestSession(environment: [HavenVariable.tool: "/the/tool/of/a/different/haven"])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        let tool = URL(filePath: TestProducts.haven).resolvingSymlinksInPath().path(percentEncoded: false)

        try terminal.type("[ \"$HAVEN_TOOL\" = '\(tool)' ] && echo same-$((40 + 2))\r")

        #expect(terminal.waitForText("same-42"))
    }

    @Test func theListShowsTheSessionWithItsName() throws {
        let session = try TestSession(command: ["/bin/sh"], name: "ticket-7")
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))

        let found = try SessionDirectory(paths: session.paths).find("ticket-7")

        #expect(found.id == session.id)
        #expect(found.command == ["/bin/sh"])
        #expect(found.terminalClients == 1)
        #expect(try SessionDirectory(paths: session.paths).find(session.id.rawValue).name == "ticket-7")
    }

    @Test func anUnknownSessionIsAnError() throws {
        let session = try TestSession()
        defer { session.end() }

        #expect(throws: SessionLookupError.notFound("other")) {
            _ = try SessionDirectory(paths: session.paths).find("other")
        }
    }

    @Test func aSocketWithoutAKeeperIsRemovedFromTheList() throws {
        let paths = TestSession.makeHome()
        try paths.prepare()
        defer { try? FileManager.default.removeItem(at: paths.home) }
        let leftover = paths.socket(for: .random())
        Descriptor.close(try UnixSocket.listen(at: leftover))
        #expect(waitUntilNobodyListens(on: leftover))

        let sessions = SessionDirectory(paths: paths).sessions()

        #expect(sessions.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: leftover.path(percentEncoded: false)))
    }

    @Test func aCommandThatDoesNotExistGivesAClearError() {
        let paths = TestSession.makeHome()
        defer { try? FileManager.default.removeItem(at: paths.home) }

        #expect(throws: LaunchError.keeperFailed("The command no-such-program wasn't found.")) {
            _ = try TestSession(command: ["no-such-program"], paths: paths)
        }
    }

    @Test func aClientWithAnotherVersionIsRefused() throws {
        let session = try TestSession()
        defer { session.end() }

        #expect(throws: ConnectionError.self) {
            _ = try KeeperConnection.open(socket: session.socket, hello: Hello(kind: .control, version: 999))
        }
    }

    @Test func aClientThatDoesNotReadGetsAFreshScreenLater() throws {
        let session = try TestSession()
        defer { session.end() }
        let slow = try TestTerminal(session)
        #expect(slow.waitForText("$"))
        let total = 30_000_000

        try slow.type("yes 0123456789012345678901234567890123456789 | head -c \(total); echo; echo done-$((1+1))-marker\r")
        let watcher = try TestTerminal(session)
        #expect(watcher.waitForText("done-2-marker\n$", seconds: 60))

        #expect(slow.waitForText("done-2-marker\n$", seconds: 60))
        #expect(slow.receivedBytes < total)
        #expect(slow.wait { slow.screen.cursor == watcher.screen.cursor })
    }
}
