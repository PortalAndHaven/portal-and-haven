import Darwin
import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenWire

struct KeeperWatcherTests {
    private let standard = TerminalSize(columns: 80, rows: 24)
    private let wide = TerminalSize(columns: 100, rows: 30)
    private let larger = TerminalSize(columns: 120, rows: 40)

    @Test func aWatcherGetsTheTitleThatTheProgramSets() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
        let watcher = try TestWatcher(session)

        try terminal.type("printf '\\033]2;new title\\007'\r")

        #expect(watcher.waitForInfo { $0.title == "new title" })
    }

    @Test func aWatcherGetsTheNumberOfTerminalClientsWhenOneConnectsAndLeaves() throws {
        let session = try TestSession()
        defer { session.end() }
        let watcher = try TestWatcher(session)

        let terminal = try TestTerminal(session)
        #expect(watcher.waitForInfo { $0.terminalClients == 1 })
        terminal.disappear()

        #expect(watcher.waitForInfo { $0.terminalClients == 0 })
        #expect(watcher.infos.map(\.terminalClients) == [1, 0])
    }

    @Test func aWatcherGetsTheNewSizeAfterAResizeOfATerminalClient() throws {
        let session = try TestSession()
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let terminal = try TestTerminal(session, size: wide)
        #expect(terminal.waitForText("$"))

        try terminal.resize(to: larger)

        #expect(watcher.waitForInfo { $0.size == larger })
        #expect(watcher.infos.contains { $0.size == wide })
    }

    @Test func aWatcherGetsTheExitOfTheProgramBeforeTheConnectionCloses() throws {
        let session = try TestSession(command: ["/bin/sh", "-c", "read line; exit 3"])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        let watcher = try TestWatcher(session)

        try terminal.type("\r")

        #expect(watcher.wait { watcher.connectionClosed })
        #expect(watcher.programExit == ProgramExit(code: 3, signal: nil, requested: false))
        #expect(session.waitUntilGone())
    }

    @Test func theExitAfterARequestTellsHowLongTheProgramTook() throws {
        let session = try TestSession()
        defer { session.end() }
        let watcher = try TestWatcher(session)

        try session.control().send(.endProgram)

        #expect(watcher.wait { watcher.connectionClosed })
        let exit = try #require(watcher.programExit)
        let seconds = try #require(exit.secondsSinceRequest)
        #expect(exit.requested == true)
        #expect(seconds >= 0)
        #expect(seconds < 4)
    }

    @Test func aWatcherGetsNoOutput() throws {
        let session = try TestSession()
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let terminal = try TestTerminal(session)
        try terminal.type("echo result-$((40+2))\r")
        #expect(terminal.waitForText("result-42"))

        terminal.disappear()

        #expect(watcher.waitForInfo { $0.terminalClients == 0 })
        #expect(watcher.outputMessages == 0)
    }

    @Test func aWatcherDoesNotCountAsATerminalClient() throws {
        let session = try TestSession()
        defer { session.end() }

        let watcher = try TestWatcher(session)

        #expect(watcher.welcome.terminalClients == 0)
        #expect(session.info?.terminalClients == 0)
    }

    @Test func endProgramFromAWatcherEndsTheProgram() throws {
        let session = try TestSession()
        defer { session.end() }
        let watcher = try TestWatcher(session)

        try watcher.send(.endProgram)

        #expect(watcher.wait { watcher.programExit != nil })
        #expect(watcher.programExit?.signal == SIGHUP)
        #expect(session.waitUntilGone())
    }

    @Test func aWatcherGetsNoSecondInfoWhenNothingChanged() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
        let watcher = try TestWatcher(session)
        try terminal.type("printf '\\033]2;first title\\007'\r")
        #expect(watcher.waitForInfo { $0.title == "first title" })

        try terminal.type("printf '\\033]2;first title\\007'; echo same-$((1+1))\r")
        #expect(terminal.waitForText("same-2"))
        try terminal.type("printf '\\033]2;last title\\007'\r")

        #expect(watcher.waitForInfo { $0.title == "last title" })
        #expect(watcher.infos.map(\.title) == ["first title", "last title"])
    }

    @Test func aWatcherGetsAnAnswerToAnInfoRequest() throws {
        let session = try TestSession(command: ["/bin/sh"], name: "ticket-7")
        defer { session.end() }
        let watcher = try TestWatcher(session)

        try watcher.send(.infoRequest)

        #expect(watcher.waitForInfo { $0.name == "ticket-7" })
        #expect(watcher.infos == [watcher.welcome])
    }

    @Test func detachClientsFromAWatcherMakesAWindowLeaveAndKeepsTheWatcher() throws {
        let session = try TestSession()
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))

        try watcher.send(.detachClients)

        #expect(terminal.wait { terminal.wasDetached })
        #expect(watcher.waitForInfo { $0.terminalClients == 0 })
        #expect(!watcher.connectionClosed)
        #expect(session.isRunning)
    }

    @Test func aResizeFromAWatcherDoesNotChangeTheSizeOfTheSession() throws {
        let session = try TestSession()
        defer { session.end() }
        let watcher = try TestWatcher(session)

        try watcher.send(.resize(wide))
        try watcher.send(.infoRequest)

        #expect(watcher.wait { !watcher.infos.isEmpty })
        #expect(watcher.infos.first?.size == standard)
    }
}
