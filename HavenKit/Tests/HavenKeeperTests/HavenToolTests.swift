import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenScreen
@testable import HavenWire

// These tests run the real `haven` tool in a terminal window of the test.
struct HavenToolTests {
    private static let detachKey: [UInt8] = [0x1C]

    private func makeHome() throws -> (HavenPaths, [String: String]) {
        let home = TestSession.makeHome()
        try home.prepare()
        return (home, TestWindow.environment(home: home))
    }

    private func cleanUp(_ home: HavenPaths, _ environment: [String: String]) {
        for session in SessionDirectory(paths: home).sessions() {
            _ = try? Tool.run(["end", session.id.rawValue], environment: environment)
        }
        try? FileManager.default.removeItem(at: home.home)
    }

    private func onlySession(_ home: HavenPaths) throws -> SessionInfo {
        try #require(SessionDirectory(paths: home).sessions().first)
    }

    @Test func startShowsTheSessionAndTheDetachKeyLeavesIt() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let window = try TestWindow([TestProducts.haven, "start", "--name", "work", "--", "/bin/sh"], environment: environment)
        #expect(window.waitForText("$"))

        window.type("echo e2e-$((6*7))\r")
        #expect(window.waitForText("e2e-42"))
        window.press(Self.detachKey)

        #expect(window.waitForText("detached from work"))
        #expect(window.waitForExit() == 0)
        #expect(try onlySession(home).name == "work")
    }

    @Test func attachShowsTheScreenOfARunningSession() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let first = try TestWindow([TestProducts.haven, "start", "--", "/bin/sh"], environment: environment)
        first.type("echo e2e-$((6*7))\r")
        #expect(first.waitForText("e2e-42"))
        first.press(Self.detachKey)
        #expect(first.waitForExit() == 0)

        let second = try TestWindow([TestProducts.haven, "attach", try onlySession(home).id.rawValue], environment: environment)

        #expect(second.waitForText("e2e-42"))
    }

    @Test func theTextOfTheWindowMovesToTheScrollbackOnAttach() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let session = try TestSession(paths: home)
        let script = "echo text-of-the-window; exec '\(TestProducts.haven)' attach \(session.id.rawValue)"

        let window = try TestWindow(["/bin/sh", "-c", script], environment: environment)

        #expect(window.waitForText("$"))
        #expect(window.screen.scrollbackRows == 1)
        #expect(window.screen.plainText() == "text-of-the-window\n$")
        #expect(window.screen.cursor == ScreenPosition(column: 2, row: 0))
    }

    @Test func aKeyThatTheUserPressesDuringTheStartIsNotLost() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let session = try TestSession(paths: home)

        let window = try TestWindow([TestProducts.haven, "attach", session.id.rawValue], environment: environment)
        window.type("echo early-$((2+3))\r")

        #expect(window.waitForText("early-5"))
    }

    @Test func theEndOfTheProgramEndsTheToolWithTheSameExitCode() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let window = try TestWindow([TestProducts.haven, "start", "--", "/bin/sh"], environment: environment)
        #expect(window.waitForText("$"))

        window.type("exit 4\r")

        #expect(window.waitForText("ended"))
        #expect(window.waitForExit() == 4)
        #expect(SessionDirectory(paths: home).sessions().isEmpty)
    }

    @Test func aKilledToolDoesNotEndTheSession() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let first = try TestWindow([TestProducts.haven, "start", "--", "/bin/sh"], environment: environment)
        first.type("echo before-$((1+1))\r")
        #expect(first.waitForText("before-2"))

        first.kill()
        #expect(first.waitForExit() == 128 + SIGKILL)
        let second = try TestWindow([TestProducts.haven, "attach", try onlySession(home).id.rawValue], environment: environment)

        #expect(second.waitForText("before-2"))
    }

    @Test func aClosedWindowDoesNotEndTheSession() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let first = try TestWindow([TestProducts.haven, "start", "--", "/bin/sh"], environment: environment)
        first.type("echo before-$((1+1))\r")
        #expect(first.waitForText("before-2"))

        first.close()
        #expect(first.waitForExit() != nil)
        let second = try TestWindow([TestProducts.haven, "attach", try onlySession(home).id.rawValue], environment: environment)

        #expect(second.waitForText("before-2"))
    }

    @Test func aResizeOfTheWindowReachesTheProgram() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let window = try TestWindow([TestProducts.haven, "start", "--", "/bin/sh"], environment: environment)
        #expect(window.waitForText("$"))

        window.resize(to: TerminalSize(columns: 132, rows: 43))
        window.type("stty size\r")

        #expect(window.waitForText("43 132"))
    }

    @Test func theKeysOfTheKittyProtocolReachTheProgram() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let window = try TestWindow([TestProducts.haven, "start", "--", "/bin/sh"], environment: environment)
        #expect(window.waitForText("$"))
        window.type("stty raw -echo; keys=$(od -An -tx1 -N 8 | tr -d ' \\n'); stty sane; echo keys=$keys=\r")
        window.wait(seconds: 1) { false }

        window.press(Array("\u{1B}[13;2u".utf8) + [0x61])

        #expect(window.waitForText("keys=\("\u{1B}[13;2ua".hexOfUTF8)="))
    }

    @Test func listShowsTheSessions() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let session = try TestSession(name: "ticket-9", paths: home)

        let result = try Tool.run(["list"], environment: environment)

        #expect(result.code == 0)
        #expect(result.output.contains("ID"))
        #expect(result.output.contains("\(session.id.rawValue)  ticket-9  sh"))
    }

    @Test func listNamesTheProgramThatStartedThroughTheLoginShell() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let session = try TestSession(command: ["/bin/sh", "-l", "-i", "-c", "/bin/sleep 30"], name: "ticket-9", paths: home)

        let result = try Tool.run(["list"], environment: environment)

        #expect(result.output.contains("\(session.id.rawValue)  ticket-9  sleep"))
    }

    @Test func listWithoutSessionsSaysSo() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }

        let result = try Tool.run(["list"], environment: environment)

        #expect(result.output == "No sessions run. Start one with `haven start`.\n")
    }

    @Test func endStopsTheSession() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let session = try TestSession(name: "ticket-9", paths: home)

        let result = try Tool.run(["end", "ticket-9"], environment: environment)

        #expect(result.code == 0)
        #expect(result.output == "Ended the session ticket-9 (\(session.id.rawValue)).\n")
        #expect(!session.isRunning)
    }

    @Test func startWithoutAWindowKeepsTheSessionForLater() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }

        let result = try Tool.run(["start", "--detached", "--name", "later", "--", "/bin/sh"], environment: environment)

        #expect(result.code == 0)
        #expect(result.output.hasPrefix("Started the session later ("))
        #expect(try onlySession(home).name == "later")
    }

    @Test func aSecondSessionWithTheSameNameIsRefused() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        _ = try TestSession(name: "ticket-9", paths: home)

        let result = try Tool.run(["start", "--detached", "--name", "ticket-9"], environment: environment)

        #expect(result.code == 1)
        #expect(result.errors == "haven: A session with the name ticket-9 exists already. Open it with `haven attach ticket-9`.\n")
    }

    @Test func attachInsideASessionIsRefused() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let session = try TestSession(paths: home)
        var inside = environment
        inside[HavenVariable.session] = "abcdefgh"

        let result = try Tool.run(["attach", session.id.rawValue], environment: inside)

        #expect(result.code == 1)
        #expect(result.errors == "haven: This terminal is inside the session abcdefgh. Detach first with Ctrl+\\.\n")
    }

    @Test func attachWithoutATerminalIsRefused() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let session = try TestSession(paths: home)

        let result = try Tool.run(["attach", session.id.rawValue], environment: environment)

        #expect(result.code == 1)
        #expect(result.errors == "haven: A session needs a terminal. Run this command in a terminal window.\n")
    }

    // MARK: - The option --next-to

    private func session(_ name: String, in home: HavenPaths) throws -> SessionInfo {
        try #require(SessionDirectory(paths: home).sessions().first { $0.name == name })
    }

    // A script can look for this text to know that the tool has the option.
    @Test func theHelpOfStartShowsTheOptionNextTo() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }

        let result = try Tool.run(["help", "start"], environment: environment)

        #expect(result.code == 0)
        #expect(result.output.contains("--next-to <session>"))
        #expect(result.output.contains("haven start --detached --next-to ticket-12 -- claude"))
    }

    @Test func startNextToASessionTakesItsIdOrItsNameAndTellsTheKeeperItsId() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let neighbor = try TestSession(name: "ticket-9", paths: home)

        let byID = try Tool.run(["start", "--detached", "--name", "by-id", "--next-to", neighbor.id.rawValue, "--", "/bin/sh"], environment: environment)
        let byName = try Tool.run(["start", "--detached", "--name", "by-name", "--next-to", "ticket-9", "--", "/bin/sh"], environment: environment)

        #expect(byID.code == 0)
        #expect(byName.code == 0)
        #expect(try session("by-id", in: home).nextTo == neighbor.id)
        #expect(try session("by-name", in: home).nextTo == neighbor.id)
        #expect(neighbor.info?.nextTo == nil)
    }

    @Test func startNextToASessionWorksWithAWindowToo() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let neighbor = try TestSession(paths: home)

        let window = try TestWindow([TestProducts.haven, "start", "--name", "shown", "--next-to", neighbor.id.rawValue, "--", "/bin/sh"], environment: environment)
        #expect(window.waitForText("$"))
        window.type("echo e2e-$((6*7))\r")

        #expect(window.waitForText("e2e-42"))
        #expect(try session("shown", in: home).nextTo == neighbor.id)
        window.press(Self.detachKey)
        #expect(window.waitForExit() == 0)
    }

    @Test func startNextToASessionThatDoesNotRunGivesTheReasonAndStartsNothing() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let ended = try TestSession(name: "ticket-9", paths: home)
        _ = try Tool.run(["end", "ticket-9"], environment: environment)
        #expect(ended.waitUntilGone())

        for reference in ["ticket-9", ended.id.rawValue, "abcd2345"] {
            let result = try Tool.run(["start", "--detached", "--next-to", reference, "--", "/bin/sh"], environment: environment)

            #expect(result.code == 1)
            #expect(result.output == "")
            #expect(result.errors == "haven: No session with the id or the name \(reference) is running, so nothing was started. Run `haven list` to see the sessions.\n")
        }
        #expect(SessionDirectory(paths: home).sessions().isEmpty)
    }

    @Test func startNextToANameOfTwoSessionsGivesTheirIdsAndStartsNothing() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let first = try TestSession(name: "ticket-9", paths: home)
        let second = try TestSession(name: "ticket-9", paths: home)

        let result = try Tool.run(["start", "--detached", "--next-to", "ticket-9", "--", "/bin/sh"], environment: environment)

        #expect(result.code == 1)
        #expect(result.errors.hasPrefix("haven: More than one session has the name ticket-9. Use an id: "))
        #expect(Set(SessionDirectory(paths: home).sessions().map(\.id)) == [first.id, second.id])
    }

    // Inside a session the variable gives the session. The option of the user comes first.
    @Test func aStartInsideASessionGoesNextToThatSessionAndTheOptionComesFirst() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        let calling = try TestSession(paths: home)
        let other = try TestSession(paths: home)
        var inside = environment
        inside[HavenVariable.session] = calling.id.rawValue

        _ = try Tool.run(["start", "--detached", "--name", "plain", "--", "/bin/sh"], environment: inside)
        _ = try Tool.run(["start", "--detached", "--name", "with-option", "--next-to", other.id.rawValue, "--", "/bin/sh"], environment: inside)
        _ = try Tool.run(["start", "--detached", "--name", "outside", "--", "/bin/sh"], environment: environment)

        #expect(try session("plain", in: home).nextTo == calling.id)
        #expect(try session("with-option", in: home).nextTo == other.id)
        #expect(try session("outside", in: home).nextTo == nil)
    }

    // The session of the variable can be a session of a different Haven. The tool then still
    // starts the session, and Haven uses the folder of the new session.
    @Test func aStartInsideASessionThatThisHavenDoesNotKnowStillStarts() throws {
        let (home, environment) = try makeHome()
        defer { cleanUp(home, environment) }
        var inside = environment
        inside[HavenVariable.session] = "abcd2345"

        let result = try Tool.run(["start", "--detached", "--name", "plain", "--", "/bin/sh"], environment: inside)

        #expect(result.code == 0)
        #expect(try session("plain", in: home).nextTo == SessionID("abcd2345"))
    }
}
