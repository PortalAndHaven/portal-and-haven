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

    @Test func aWatcherGetsWhatTheSignalsOfTheProgramSay() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
        let watcher = try TestWatcher(session)

        try terminal.type("printf '\\033]9;4;3\\007'\r")
        let works = watcher.waitForInfo { $0.activity == .working }
        try terminal.type("printf '\\033]9;4;0\\007'\r")

        #expect(works)
        #expect(watcher.waitForInfo { $0.activity == .done })
        #expect(watcher.welcome.activity == nil)
    }

    // The terminal shows a key before the shell reads it, so the first output of a session can
    // come before its shell runs. `/bin/sh` of macOS also starts a different shell program in
    // its place. The shell that runs after the start is still the shell of the user, and a
    // progress mark of that shell is no work.
    @Test func aShellThatStartsThroughADifferentProgramIsStillTheShellOfTheUser() throws {
        let paths = TestSession.makeHome()
        try paths.prepare()
        let slowShell = paths.home.appending(path: "slow-shell").path(percentEncoded: false)
        try Data("#!/bin/zsh\nsleep 1\nexec /bin/bash\n".utf8).write(to: URL(filePath: slowShell))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slowShell)
        let session = try TestSession(command: [], environment: ["SHELL": slowShell], paths: paths)
        defer { session.end() }
        let terminal = try TestTerminal(session)
        let watcher = try TestWatcher(session)

        try terminal.type("printf '\\033]9;4;1;50\\007'; echo mark-$((1+1))-sent\r")

        #expect(terminal.waitForText("mark-2-sent"))
        terminal.waitUntilQuiet(for: 1)
        #expect(!watcher.waitForInfo(seconds: 1) { $0.activity == .working })
    }

    @Test func aWatcherGetsTheTextOfANotificationUntilTheUserTypes() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
        let watcher = try TestWatcher(session)

        try terminal.type("printf '\\033]777;notify;Tool;Run the tests?\\007'\r")
        let calls = watcher.waitForInfo { $0.activity == .needsInput && $0.activityText == "Run the tests?" }
        try terminal.type("x")

        #expect(calls)
        #expect(watcher.wait { watcher.infos.last?.activity == nil })
        #expect(watcher.infos.last?.activityText == nil)
    }

    @Test func aNewWatcherGetsTheActivityAtOnceAndAControlClientNever() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
        let first = try TestWatcher(session)
        try terminal.type("printf '\\033]9;4;3\\007'\r")
        #expect(first.waitForInfo { $0.activity == .working })

        let second = try TestWatcher(session)
        let control = try session.control()
        try control.send(.infoRequest)
        let answer = try control.nextMessage(timeout: 2000)

        #expect(second.welcome.activity == .working)
        #expect(control.session.activity == nil)
        guard case .info(let info) = answer else {
            Issue.record("The answer is no session.")
            return
        }
        #expect(info.activity == nil)
        #expect(session.info?.activity == nil)
    }

    @Test func inASessionWithAShellTheActivityGoesWhenTheProgramThatWorkedEnds() throws {
        let session = try TestSession(command: [], environment: ["SHELL": "/bin/sh"])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
        let watcher = try TestWatcher(session)

        try terminal.type("sh -c 'printf \"\\033]9;4;3\\007\"; sleep 1'\r")

        #expect(watcher.waitForInfo { $0.activity == .working })
        #expect(watcher.wait { watcher.infos.last?.activity == nil })
    }

    @Test func inASessionWithAShellAProgressMarkOfTheShellItselfIsNoActivity() throws {
        let session = try TestSession(command: [], environment: ["SHELL": "/bin/sh"])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
        let watcher = try TestWatcher(session)

        try terminal.type("printf '\\033]9;4;3\\007\\033]9;4;0\\007'; echo marker-$((40 + 2))\r")
        #expect(terminal.waitForText("marker-42"))
        try terminal.type("printf '\\033]9;The build is ready\\007'\r")

        #expect(watcher.waitForInfo { $0.activity == .needsInput && $0.activityText == "The build is ready" })
        #expect(!watcher.infos.contains { $0.activity == .working || $0.activity == .done })
    }

    @Test func theActivityGoesWhenTheProgramThatWorkedEndsAndNothingElseOccurs() throws {
        let session = try TestSession(command: [], environment: ["SHELL": "/bin/sh"])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
        let watcher = try TestWatcher(session)

        try terminal.type("sh -c 'printf \"\\033]9;4;3\\007\"; sleep 1'; sleep 6\r")

        #expect(watcher.waitForInfo { $0.activity == .working })
        #expect(watcher.wait(seconds: 4) { watcher.infos.last?.activity == nil })
    }

    @Test func aProgramThatReplacesTheShellIsTheProgramOfTheSession() throws {
        let session = try TestSession(command: [], environment: ["SHELL": "/bin/sh"])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
        let watcher = try TestWatcher(session)

        try terminal.type("exec /bin/zsh -f -c 'printf \"\\033]9;4;3\\007\"; sleep 3'\r")

        #expect(watcher.waitForInfo { $0.activity == .working })
    }

    @Test func aMoveOfTheMouseOverAWindowDoesNotAnswerACall() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
        let watcher = try TestWatcher(session)
        try terminal.type("stty -echo; printf '\\033]9;Run the tests?\\007'; read line\r")
        #expect(watcher.waitForInfo { $0.activity == .needsInput })

        try terminal.type("\u{1B}[<35;10;5M")
        let afterTheMouse = watcher.wait(seconds: 0.5) { watcher.infos.last?.activity == nil }
        try terminal.type("y\r")

        #expect(!afterTheMouse)
        #expect(watcher.wait { watcher.infos.last?.activity == nil })
    }

    @Test func theExitAfterARequestTellsHowLongTheProgramTook() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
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
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))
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
