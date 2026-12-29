import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenKeeper
@testable import HavenWire

// A session that keeps a terminal after its program. Haven asks for this for a session of an AI
// tool: when the tool ends with no error, the login shell of the user takes its place, and the
// session goes on as a terminal session.
struct KeeperShellAfterTests {
    private func session(_ script: String, shellAfterTheCommand: Bool = true) throws -> TestSession {
        try TestSession(command: ["/bin/sh", "-c", script], environment: ["SHELL": "/bin/sh"], shellAfterTheCommand: shellAfterTheCommand)
    }

    // The program of these tests ends with no error when it reads a line.
    private func endTheProgram(of session: TestSession, in terminal: TestTerminal) throws {
        try terminal.type("\r")
        try #require(terminal.wait { session.info?.command == [] })
    }

    @Test func theShellOfTheUserTakesThePlaceOfAProgramThatEndsWithNoError() throws {
        let session = try session("echo tool-$((1+1))-ran; read line")
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("tool-2-ran"))
        let tool = try #require(session.info?.programProcess)

        try endTheProgram(of: session, in: terminal)
        try terminal.type("echo after-$((1+1))-shell\r")

        #expect(terminal.waitForText("after-2-shell"))
        #expect(terminal.screen.plainText().contains("tool-2-ran"))
        #expect(terminal.programExit == nil)
        #expect(session.isRunning)
        let shell = try #require(session.info?.programProcess)
        #expect(shell != tool)
        #expect(kill(shell, 0) == 0)
    }

    @Test func theShellIsALoginShellInTheFolderOfTheSession() throws {
        let session = try session("read line")
        defer { session.end() }
        let terminal = try TestTerminal(session)

        try endTheProgram(of: session, in: terminal)
        try terminal.type("echo name-$0-of-the-shell; echo folder-$(pwd -P)-of-the-shell\r")

        #expect(terminal.waitForText("name--sh-of-the-shell"))
        #expect(terminal.waitForText("folder-/private/tmp-of-the-shell"))
    }

    // Only the command knows the prompt: no client gets it, and the shell after the program does not.
    @Test func theCommandGetsThePromptAndTheShellAfterItDoesNot() throws {
        let command = ["/bin/sh", "-c", "echo \"got-[$HAVEN_PROMPT]\"; read line"]
        let session = try TestSession(command: command, prompt: "it's a prompt", environment: ["SHELL": "/bin/sh"], shellAfterTheCommand: true)
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("got-[it's a prompt]"))
        #expect(session.info?.command == command)

        try endTheProgram(of: session, in: terminal)
        try terminal.type("echo \"after-$((1+1))-[$HAVEN_PROMPT]\"\r")

        #expect(terminal.waitForText("after-2-[]"))
    }

    // A session with no command runs the shell of the user, also when the variable has a value.
    @Test func aPromptWithoutACommandStartsTheShell() throws {
        let session = try TestSession(command: [], prompt: "exit", environment: ["SHELL": "/bin/sh"])
        defer { session.end() }
        let terminal = try TestTerminal(session)

        try terminal.type("echo \"runs-$((1+1))-[$HAVEN_PROMPT]\"\r")

        #expect(terminal.waitForText("runs-2-[]"))
    }

    @Test func aWatcherHearsThatTheShellTookThePlaceOfTheProgram() throws {
        let session = try session("read line")
        defer { session.end() }
        let terminal = try TestTerminal(session)
        let watcher = try TestWatcher(session)
        #expect(watcher.welcome.command == ["/bin/sh", "-c", "read line"])

        try terminal.type("\r")

        #expect(watcher.waitForInfo { $0.command.isEmpty && $0.programProcess != watcher.welcome.programProcess })
        #expect(watcher.programExit == nil)
    }

    @Test func aWindowThatOpensLaterShowsTheOutputOfTheProgramAndOfTheShell() throws {
        let session = try session("echo tool-$((1+1))-ran; read line")
        defer { session.end() }
        let first = try TestTerminal(session)
        #expect(first.waitForText("tool-2-ran"))
        try endTheProgram(of: session, in: first)
        try first.type("echo after-$((1+1))-shell\r")
        #expect(first.waitForText("after-2-shell"))

        let second = try TestTerminal(session)

        #expect(second.waitForText("after-2-shell"))
        #expect(second.screen.plainText().contains("tool-2-ran"))
    }

    @Test func aProgramThatEndsWithAnErrorEndsTheSession() throws {
        let session = try session("read line; exit 3")
        defer { session.end() }
        let terminal = try TestTerminal(session)

        try terminal.type("\r")

        #expect(terminal.wait { terminal.programExit != nil })
        #expect(terminal.programExit == ProgramExit(code: 3, signal: nil, requested: false))
        #expect(session.waitUntilGone())
    }

    // The program waits for a key. A program that stops by itself at once can end the session
    // before the window of the test has its connection.
    @Test func aProgramThatASignalStopsEndsTheSession() throws {
        let session = try session("read line; kill -SEGV $$")
        defer { session.end() }
        let terminal = try TestTerminal(session)

        try terminal.type("\r")

        #expect(terminal.wait { terminal.programExit != nil })
        #expect(terminal.programExit?.signal == SIGSEGV)
        #expect(session.waitUntilGone())
    }

    // The user ended the session. A program that then ends with no error must not get a shell
    // after it.
    @Test func anEndOnRequestEndsTheSessionAlsoWhenTheProgramEndsWithNoError() throws {
        let session = try session("trap 'exit 0' HUP; echo ready; while :; do sleep 0.1; done")
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("ready"))

        try session.control().send(.endProgram)

        #expect(terminal.wait { terminal.programExit != nil })
        #expect(terminal.programExit?.code == 0)
        #expect(terminal.programExit?.requested == true)
        #expect(session.waitUntilGone())
    }

    @Test func aSessionThatDidNotAskForTheShellEndsWithItsProgram() throws {
        let session = try session("read line", shellAfterTheCommand: false)
        defer { session.end() }
        let terminal = try TestTerminal(session)

        try terminal.type("\r")

        #expect(terminal.wait { terminal.programExit != nil })
        #expect(terminal.programExit == ProgramExit(code: 0, signal: nil, requested: false))
        #expect(session.waitUntilGone())
    }

    @Test func theSessionEndsWhenTheShellAfterTheProgramEnds() throws {
        let session = try session("read line")
        defer { session.end() }
        let terminal = try TestTerminal(session)
        try endTheProgram(of: session, in: terminal)

        try terminal.type("exit 0\r")

        #expect(terminal.wait { terminal.programExit != nil })
        #expect(terminal.programExit == ProgramExit(code: 0, signal: nil, requested: false))
        #expect(session.waitUntilGone())
    }

    // The text of a template is for the program. A program that left before it got the text
    // must not leave the text for the shell, which would run it as a command.
    @Test func aStartTextThatWaitedForTheProgramIsNotTypedIntoTheShell() throws {
        let session = try session("read line")
        defer { session.end() }
        let terminal = try TestTerminal(session)
        try session.control().send(.startText(Array("echo typed-by-$((1+1))-haven".utf8)))

        try endTheProgram(of: session, in: terminal)
        try terminal.type("echo after-$((1+1))-shell\r")
        #expect(terminal.waitForText("after-2-shell"))
        terminal.waitUntilQuiet(for: 3)

        #expect(!terminal.screen.plainText().contains("typed-by"))
    }

    // A text that arrives after the shell took the place of the program is not for the shell
    // either: the daemon gave it for the tool.
    @Test func aStartTextThatArrivesAfterTheProgramIsNotTypedIntoTheShell() throws {
        let session = try session("read line")
        defer { session.end() }
        let terminal = try TestTerminal(session)
        try endTheProgram(of: session, in: terminal)

        try session.control().send(.startText(Array("echo typed-by-$((1+1))-haven".utf8)))
        try terminal.type("echo after-$((1+1))-shell\r")
        #expect(terminal.waitForText("after-2-shell"))
        terminal.waitUntilQuiet(for: 3)

        #expect(!terminal.screen.plainText().contains("typed-by"))
    }

    // The program shows its work only after a key. A watcher that connects after the progress
    // mark gets the work in its welcome, and no later message tells it again.
    @Test func whatTheProgramShowedAsItsWorkDoesNotStayForTheShell() throws {
        let session = try session("read first; printf '\\033]9;4;1;50\\007'; read line")
        defer { session.end() }
        let terminal = try TestTerminal(session)
        let watcher = try TestWatcher(session)
        try terminal.type("\r")
        #expect(watcher.waitForInfo { $0.activity == .working })

        try terminal.type("\r")

        #expect(watcher.waitForInfo { $0.command.isEmpty && $0.activity == nil })
        #expect(watcher.infos.last?.activity == nil)
    }

    @Test func theTitleOfTheStatusOfTheProgramDoesNotStayForTheShell() throws {
        let session = try session("read first; printf '\\033]7501;state=idle:title=Rml4IHRoZSB0ZXN0cw==\\033\\\\'; read line")
        defer { session.end() }
        let terminal = try TestTerminal(session)
        let watcher = try TestWatcher(session)
        try terminal.type("\r")
        #expect(watcher.waitForInfo { $0.title == "Fix the tests" })

        try terminal.type("\r")

        #expect(watcher.waitForInfo { $0.command.isEmpty && $0.title == nil })
        #expect(watcher.infos.last?.title == nil)
    }

    // After the change the session is a terminal session for the keeper too: a progress mark of
    // the prompt of the shell is no work, as in a session that started with the shell.
    @Test func aProgressMarkOfTheShellAfterTheProgramIsNoWork() throws {
        let session = try session("read line")
        defer { session.end() }
        let terminal = try TestTerminal(session)
        let watcher = try TestWatcher(session)
        try endTheProgram(of: session, in: terminal)

        try terminal.type("printf '\\033]9;4;1;50\\007'; echo mark-$((1+1))-sent\r")

        #expect(terminal.waitForText("mark-2-sent"))
        terminal.waitUntilQuiet(for: 1)
        #expect(!watcher.waitForInfo(seconds: 1) { $0.activity == .working })
    }
}
