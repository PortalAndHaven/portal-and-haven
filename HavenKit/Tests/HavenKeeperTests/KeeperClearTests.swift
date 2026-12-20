import Darwin
import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenKeeper
@testable import HavenWire

// The clear key of a window. The keeper clears the output of the session, so the cleared output
// does not come back in a window that opens later.
struct KeeperClearTests {
    private static let manyLines = "seq 1 300; echo end-$((1+1))-list\r"

    @Test func aNewWindowAfterAClearGetsNoOlderOutput() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session)
        try first.type(Self.manyLines)
        #expect(first.waitForText("end-2-list\n$"))

        try first.send(.clearScreen)
        #expect(first.wait { first.screen.scrollbackRows == 0 && first.screen.plainText() == "$" })
        first.disappear()
        let second = try TestTerminal(session)

        #expect(second.waitForText("$"))
        second.waitUntilQuiet(for: 0.3)
        #expect(second.screen.scrollbackRows == 0)
        #expect(second.screen.plainText() == "$")
        #expect(second.screen.cursor == first.screen.cursor)
    }

    @Test func eachOpenWindowLosesTheOutputAtAClear() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session)
        let second = try TestTerminal(session)
        try first.type(Self.manyLines)
        #expect(first.waitForText("end-2-list\n$"))
        #expect(second.waitForText("end-2-list\n$"))

        try first.send(.clearScreen)

        #expect(second.wait { second.screen.scrollbackRows == 0 && second.screen.plainText() == "$" })
        #expect(first.wait { first.screen.scrollbackRows == 0 && first.screen.plainText() == "$" })
        #expect(second.screen.cursor == first.screen.cursor)
    }

    @Test func theSessionGoesOnAfterAClear() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)
        try terminal.type(Self.manyLines)
        #expect(terminal.waitForText("end-2-list\n$"))
        try terminal.send(.clearScreen)
        #expect(terminal.wait { terminal.screen.scrollbackRows == 0 })

        try terminal.type("echo after-$((1+1))-clear\r")

        #expect(terminal.waitForText("after-2-clear\n$"))
        #expect(terminal.screen.plainText() == "$ echo after-$((1+1))-clear\nafter-2-clear\n$")
    }

    @Test func onlyAWindowHearsThatTheKeeperClears() throws {
        let session = try TestSession()
        defer { session.end() }

        let window = try KeeperConnection.open(socket: session.socket, hello: Hello(kind: .terminal, size: TerminalSize(columns: 80, rows: 24)))
        let tool = try KeeperConnection.open(socket: session.socket, hello: Hello(kind: .control))
        let watcher = try KeeperConnection.open(socket: session.socket, hello: Hello(kind: .watcher))

        #expect(window.clearsTheScreen)
        #expect(!tool.clearsTheScreen)
        #expect(!watcher.clearsTheScreen)
    }

    @Test func aClearFromAClientThatIsNoWindowDoesNothing() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)
        try terminal.type(Self.manyLines)
        #expect(terminal.waitForText("end-2-list\n$"))
        let rows = terminal.screen.scrollbackRows

        try session.control().send(.clearScreen)
        try terminal.type("echo after-$((1+1))-request\r")

        #expect(terminal.waitForText("after-2-request\n$"))
        #expect(terminal.screen.scrollbackRows > rows)
    }

    // A program draws the alternate screen itself. The terminal engine does nothing there at
    // its clear key, and the keeper follows that.
    @Test func aClearDoesNothingWhileAProgramHasTheAlternateScreen() throws {
        let session = try TestSession()
        defer { session.end() }
        let terminal = try TestTerminal(session)
        try terminal.type("seq 1 300; printf '\\033[?1049hfull-%s-screen' $((1+1)); read answer; printf '\\033[?1049l'; echo back-$((1+1))-again\r")
        #expect(terminal.waitForText("full-2-screen"))
        let rows = terminal.screen.scrollbackRows

        try terminal.send(.clearScreen)
        try terminal.type("\r")

        #expect(terminal.waitForText("back-2-again\n$"))
        #expect(terminal.screen.scrollbackRows >= rows)
        #expect(terminal.screen.plainText().contains("\n299\n300\n"))
    }

    // The engine gives the clear key to a program on the alternate screen. A program gets a key
    // with Command only when it asked for the kitty keyboard protocol. This program asks for it
    // and then tells the 8 bytes that it got.
    @Test func aProgramOnTheAlternateScreenWithTheKittyKeyboardGetsTheClearKey() throws {
        let program = "stty -icanon -echo min 1; printf '\\033[?1049h\\033[>1uready-%s-now' $((1+1)); "
            + "key=$(dd bs=1 count=8 2>/dev/null | od -An -tx1 | tr -d ' \\n'); printf '\\033[?1049l\\033[<ugot-%s-key' \"$key\"; sleep 30"
        let session = try TestSession(command: ["/bin/sh", "-c", program])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("ready-2-now"))

        try terminal.send(.clearScreen)

        #expect(terminal.waitForText("got-1b5b3130373b3975-key"))
    }

    // A shell that marks its prompt (OSC 133) draws its prompt again after a form feed. This
    // program writes a marked prompt and then tells which key it got.
    @Test func aClearAtAMarkedPromptGivesTheProgramAFormFeed() throws {
        let program = "stty -icanon -echo min 1; seq 1 300; printf '\\033]133;A\\033\\\\$ \\033]133;B\\033\\\\'; "
            + "key=$(dd bs=1 count=1 2>/dev/null | od -An -tx1 | tr -d ' \\n'); printf 'got-%s-key' \"$key\"; sleep 30"
        let session = try TestSession(command: ["/bin/sh", "-c", program])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("300\n$"))

        try terminal.send(.clearScreen)

        #expect(terminal.waitForText("got-0c-key"))
        #expect(terminal.screen.scrollbackRows == 0)
        #expect(terminal.screen.plainText() == "got-0c-key")
    }

    // A window that asks for a clear before it got its first screen gets the cleared screen.
    @Test func aClearOfAWindowThatJustOpenedReachesTheSession() throws {
        let session = try TestSession()
        defer { session.end() }
        let first = try TestTerminal(session)
        try first.type(Self.manyLines)
        #expect(first.waitForText("end-2-list\n$"))

        let second = try TestTerminal(session)
        try second.send(.clearScreen)

        #expect(second.waitForText("$"))
        #expect(first.wait { first.screen.scrollbackRows == 0 && first.screen.plainText() == "$" })
        second.waitUntilQuiet(for: 0.3)
        #expect(second.screen.scrollbackRows == 0)
        #expect(second.screen.plainText() == "$")
    }

    // MARK: - A window that is behind

    private let liveOutput = WireFrame.encode(.output([UInt8](repeating: 2, count: 100)))
    private let clear = WireFrame.encode(.output(Array("\u{1B}[3J".utf8)))

    @Test func aClearThatWaitsForAWindowIsMissedWhenTheWaitingOutputIsDropped() {
        let client = KeeperClient(descriptor: -1)
        client.outbox.append(liveOutput)
        client.sendClear(clear)

        client.dropWaitingOutput()

        #expect(client.takeMissedClear())
        #expect(!client.takeMissedClear())
    }

    @Test func aClearThatAWindowGotIsNotMissedAfterALaterDrop() throws {
        var ends: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        defer { Descriptor.close(ends[0]); Descriptor.close(ends[1]) }
        let client = KeeperClient(descriptor: ends[0])
        client.sendClear(clear)
        #expect(client.outbox.write(to: ends[0]) == .empty)
        client.outbox.append(liveOutput)

        client.dropWaitingOutput()

        #expect(!client.takeMissedClear())
    }

    @Test func aWindowThatWaitsForAFreshScreenMissesAClear() {
        let client = KeeperClient(descriptor: -1)

        client.missesAClear()

        #expect(client.takeMissedClear())
    }
}
