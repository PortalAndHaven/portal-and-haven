import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenWire

// A different person who looks at a session that the user shares.
struct KeeperViewerTests {
    private func startWithASecretAboveTheScreen() throws -> (session: TestSession, owner: TestTerminal) {
        let session = try TestSession(name: "private-name", workingDirectory: "/private/tmp")
        let owner = try TestTerminal(session)
        try owner.type("printf '\\033]2;private-title\\007'; echo se''cret; seq 1 100; echo present-$((1+1))\r")
        #expect(owner.waitForText("present-2\n$"))
        return (session, owner)
    }

    @Test func aViewerGetsThePresentScreenAndNotTheLinesAboveIt() throws {
        let (session, owner) = try startWithASecretAboveTheScreen()
        defer { session.end() }

        let viewer = try TestTerminal(session, kind: .viewer)

        #expect(viewer.waitForText("present-2"))
        #expect(viewer.screen.visibleText() == owner.screen.visibleText())
        #expect(owner.screen.plainText().contains("\nsecret\n"))
        #expect(!viewer.screen.plainText().contains("secret"))
        #expect(viewer.screen.scrollbackRows == 0)
        #expect(viewer.screen.title != "private-title")
    }

    @Test func aViewerWithTheEarlierOutputCanScrollBackAsTheUserCan() throws {
        let (session, owner) = try startWithASecretAboveTheScreen()
        defer { session.end() }

        let viewer = try TestTerminal(session, kind: .viewer, includesEarlierOutput: true)

        #expect(viewer.waitForText("present-2"))
        #expect(viewer.screen.plainText() == owner.screen.plainText())
        #expect(viewer.screen.scrollbackRows == owner.screen.scrollbackRows)
        #expect(viewer.screen.scrollbackRows > 0)
        #expect(viewer.screen.title != "private-title")
    }

    @Test func aWindowOfTheUserAlwaysGetsTheEarlierOutput() throws {
        let (session, owner) = try startWithASecretAboveTheScreen()
        defer { session.end() }

        let window = try TestTerminal(session, includesEarlierOutput: false)

        #expect(window.waitForText("present-2"))
        #expect(window.screen.plainText() == owner.screen.plainText())
    }

    @Test func theEarlierOutputHasNoAddressBehindALink() throws {
        let session = try TestSession()
        defer { session.end() }
        let owner = try TestTerminal(session)
        try owner.type("printf '\\033]8;;https://private.example\\033\\\\readable\\033]8;;\\033\\\\\\n'; clear -x; seq 1 100; echo present-$((1+1))\r")
        #expect(owner.waitForText("present-2\n$"))

        let viewer = try TestTerminal(session, kind: .viewer, includesEarlierOutput: true)
        viewer.keepsTheOutput = true

        #expect(viewer.waitForText("present-2"))
        #expect(!viewer.output.isEmpty)
        #expect(!String(decoding: viewer.output, as: UTF8.self).contains("\u{1B}]8;"))
    }

    @Test func aViewerLearnsNothingElseAboutTheSession() throws {
        let session = try TestSession(name: "private-name", workingDirectory: "/private/tmp")
        defer { session.end() }

        let info = try KeeperConnection.open(socket: session.socket, hello: Hello(kind: .viewer)).session

        #expect(info.name == nil)
        #expect(info.command.isEmpty)
        #expect(info.workingDirectory.isEmpty)
        #expect(info.programProcess == 0)
        #expect(info.title == nil)
    }

    @Test func aViewerSeesTheOutputAndItsKeysDoNothing() throws {
        let session = try TestSession()
        defer { session.end() }
        let owner = try TestTerminal(session)
        let viewer = try TestTerminal(session, kind: .viewer)
        #expect(viewer.waitForText("$"))

        try viewer.sendTogether([.input(Array("echo typed-$((1+1))\r".utf8)), .clearScreen, .endProgram, .detachClients, .typing(Typing(text: "typed-too"))])
        try owner.type("echo live-$((40+2))\r")

        #expect(viewer.waitForText("live-42\n$"))
        #expect(owner.waitForText("live-42\n$"))
        #expect(!owner.screen.plainText().contains("typed-"))
        #expect(!owner.wasDetached)
        #expect(session.isRunning)
    }

    @Test func aViewerDoesNotGetANewTitleWhileItLooks() throws {
        let session = try TestSession()
        defer { session.end() }
        let owner = try TestTerminal(session)
        let viewer = try TestTerminal(session, kind: .viewer)
        #expect(viewer.waitForText("$"))

        try owner.type("printf '\\033]2;private-title\\007'; echo live-$((40+2))\r")

        #expect(viewer.waitForText("live-42\n$"))
        #expect(owner.waitForText("live-42\n$"))
        #expect(owner.screen.title == "private-title")
        #expect(viewer.screen.title != "private-title")
    }

    @Test func aViewerDoesNotCountAsAWindowAndDoesNotChangeTheSize() throws {
        let session = try TestSession(size: TerminalSize(columns: 90, rows: 20))
        defer { session.end() }
        let viewer = try TestTerminal(session, size: TerminalSize(columns: 40, rows: 10), kind: .viewer)
        #expect(viewer.waitForText("$"))

        try viewer.sendTogether([.focus(true), .resize(TerminalSize(columns: 41, rows: 11))])
        viewer.waitUntilQuiet(for: 0.3)

        #expect(session.info?.terminalClients == 0)
        #expect(session.info?.size.columns == 90)
        #expect(viewer.sizeNotes.first?.note.size.columns == 90)
        #expect(viewer.sizeNotes.allSatisfy { !$0.note.isOfThisWindow })
    }

    @Test func theProgramGetsAnAnswerWhileOnlyAViewerLooks() throws {
        let session = try TestSession(command: ["/bin/sh", "-c", "sleep 1; stty raw -echo; printf '\\033[6n'; dd bs=1 count=6 2>/dev/null | od -c; sleep 30"])
        defer { session.end() }

        let viewer = try TestTerminal(session, kind: .viewer)

        #expect(viewer.waitForText("033"))
        #expect(viewer.waitForText("R"))
    }

    @Test func aSessionTakesOnlySomeViewersSoTheWindowsOfTheUserHaveRoom() throws {
        let session = try TestSession()
        defer { session.end() }
        let viewers = try (0..<16).map { _ in try KeeperConnection.open(socket: session.socket, hello: Hello(kind: .viewer)) }

        #expect(throws: ConnectionError.refused("Too many people are looking at this session right now.")) {
            try KeeperConnection.open(socket: session.socket, hello: Hello(kind: .viewer))
        }
        #expect(viewers.count == 16)
        #expect(try TestTerminal(session).waitForText("$"))
    }
}
