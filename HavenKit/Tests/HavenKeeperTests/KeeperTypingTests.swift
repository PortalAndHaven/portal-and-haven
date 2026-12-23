import Foundation
import HavenTestSupport
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenKeeper
@testable import HavenWire

struct TypingQueueTests {
    private let start = ContinuousClock.now
    private let text = Array("git status".utf8)

    private func after(_ milliseconds: Int) -> ContinuousClock.Instant {
        start + .milliseconds(milliseconds)
    }

    @Test func theKeysComeAfterTheTextWithATimeBetweenThem() {
        var queue = TypingQueue()
        let enter = KeyPress(.enter)

        let isTaken = queue.take(Typing(text: "git status", keys: [enter]), from: 1)

        #expect(isTaken)
        #expect(queue.next(now: start, inputIsRead: true) == .text(text))
        #expect(queue.next(now: after(200), inputIsRead: true) == nil)
        #expect(queue.next(now: after(250), inputIsRead: true) == .key(enter))
        #expect(queue.next(now: after(300), inputIsRead: true) == nil)
        #expect(queue.next(now: after(350), inputIsRead: true) == .done(client: 1))
        #expect(queue.isEmpty)
    }

    @Test func theTimeStartsWhenTheProgramReadTheText() {
        var queue = TypingQueue()
        _ = queue.take(Typing(text: "git status", keys: [KeyPress(.enter)]), from: 1)
        _ = queue.next(now: start, inputIsRead: true)

        #expect(queue.next(now: after(1000), inputIsRead: false) == nil)
        #expect(queue.next(now: after(1100), inputIsRead: true) == nil)
        #expect(queue.next(now: after(1250), inputIsRead: true) == .key(KeyPress(.enter)))
    }

    @Test func aProgramThatDoesNotReadEndsTheTypingAndTheNextOneStarts() {
        var queue = TypingQueue()
        _ = queue.take(Typing(text: "git status", keys: [KeyPress(.enter)]), from: 1)
        _ = queue.take(Typing(), from: 2)
        _ = queue.next(now: start, inputIsRead: true)

        #expect(queue.next(now: after(59_000), inputIsRead: false) == nil)
        #expect(queue.next(now: after(60_000), inputIsRead: false) == .notRead(client: 1))
        #expect(queue.next(now: after(60_100), inputIsRead: true) == .startTextIsOver(client: 2))
    }

    @Test func aControlCharacterInATextIsNoKey() {
        var queue = TypingQueue()
        _ = queue.take(Typing(text: "a\u{1B}b\u{03}\tc\nd"), from: 1)

        #expect(queue.next(now: start, inputIsRead: true) == .text(Array("ab\tc\nd".utf8)))
    }

    @Test func aTextOrAListOfKeysThatIsTooLongIsRefused() {
        var queue = TypingQueue()

        let takesTheText = queue.take(Typing(text: String(repeating: "a", count: TypedText.longest + 1)), from: 1)
        let takesTheKeys = queue.take(Typing(keys: Array(repeating: KeyPress(.down), count: Typing.mostKeys + 1)), from: 1)

        #expect(!takesTheText)
        #expect(!takesTheKeys)
        #expect(queue.isEmpty)
    }

    @Test func aProgramThatIsGoneGivesTheClientsThatWait() {
        var queue = TypingQueue()
        _ = queue.take(Typing(text: "one"), from: 1)
        _ = queue.take(Typing(text: "two"), from: 2)

        #expect(queue.drop() == [.notTyped(client: 1), .notTyped(client: 2)])
        #expect(queue.isEmpty)
    }

    @Test func aProgramThatEndsBecauseOfTheLastKeyGotAllOfTheTyping() {
        var queue = TypingQueue()
        _ = queue.take(Typing(text: "exit"), from: 1)
        _ = queue.take(Typing(), from: 2)
        _ = queue.next(now: start, inputIsRead: true)

        #expect(queue.drop() == [.typed(client: 1), .startTextIsOver(client: 2)])
    }
}

// The keeper with a real program.
struct KeeperTypingTests {
    private func answer(to message: WireMessage, of session: TestSession, timeout: Int32 = 10_000) throws -> WireMessage {
        let control = try session.control()
        try control.send(message)
        return try control.nextMessage(timeout: timeout)
    }

    private func text(of session: TestSession, lines: Int = 100) throws -> SessionText? {
        guard case .sessionText(let text) = try answer(to: .textRequest(TextRequest(lines: lines)), of: session) else {
            return nil
        }
        return text
    }

    private func waitForText(_ wanted: String, in session: TestSession) throws -> Bool {
        let deadline = Date.now.addingTimeInterval(10)
        while try text(of: session)?.text.contains(wanted) != true {
            guard Date.now < deadline else {
                return false
            }
            usleep(20_000)
        }
        return true
    }

    @Test func aControlClientLearnsThatTheKeeperGivesTextAndTypes() throws {
        let session = try TestSession()
        defer { session.end() }

        #expect(try session.control().givesTextAndTypes)
    }

    @Test func aTypedCommandRunsAndItsOutputIsInTheText() throws {
        let session = try TestSession()
        defer { session.end() }
        #expect(try waitForText("$", in: session))

        let typed = try answer(to: .typing(Typing(text: "echo typed-$((6*7))", keys: [KeyPress(.enter)])), of: session)

        #expect(typed == .typed)
        #expect(try waitForText("typed-42\n$", in: session))
        #expect(session.info?.terminalClients == 0)
        #expect(session.info?.size == TerminalSize(columns: 80, rows: 24))
    }

    @Test func aTextWithoutAKeyStaysAtThePrompt() throws {
        let session = try TestSession()
        defer { session.end() }
        #expect(try waitForText("$", in: session))

        #expect(try answer(to: .typing(Typing(text: "echo not-$((6*7))")), of: session) == .typed)

        #expect(try waitForText("$ echo not-$((6*7))", in: session))
        #expect(try text(of: session)?.text.contains("not-42") == false)
    }

    @Test func aCommandThatEndsTheSessionCountsAsTyped() throws {
        let session = try TestSession()
        defer { session.end() }
        #expect(try waitForText("$", in: session))

        #expect(try answer(to: .typing(Typing(text: "exit 3", keys: [KeyPress(.enter)])), of: session) == .typed)

        #expect(session.waitUntilGone())
    }

    @Test func aKeyReachesTheProgram() throws {
        let session = try TestSession(command: ["/bin/sh", "-c", "stty raw -echo; printf ready; key=$(od -An -tx1 -N 3 | tr -d ' \\n'); stty sane; echo key=$key=; sleep 30"])
        defer { session.end() }
        #expect(try waitForText("ready", in: session))

        #expect(try answer(to: .typing(Typing(keys: [KeyPress(.down)])), of: session) == .typed)

        #expect(try waitForText("key=1b5b42=", in: session))
    }

    @Test func whatAClientTypesComesAfterTheStartText() throws {
        let session = try TestSession()
        defer { session.end() }
        let control = try session.control()

        try control.send([.startText(Array("echo first-$((1+1))".utf8)), .typing(Typing(text: "echo second-$((1+2))", keys: [KeyPress(.enter)]))])

        #expect(try control.nextMessage(timeout: 15_000) == .typed)
        #expect(try waitForText("second-3", in: session))
        let lines = try #require(try text(of: session)).text.split(separator: "\n")
        #expect(try #require(lines.firstIndex(of: "first-2")) < #require(lines.firstIndex(of: "second-3")))
    }

    @Test func aClientLearnsThatTheProgramEndedBeforeItGotTheStartText() throws {
        let session = try TestSession(command: ["/bin/sh", "-c", "sleep 1"])
        defer { session.end() }
        let control = try session.control()

        try control.send([.startText(Array("hello".utf8)), .typing(Typing())])

        #expect(try control.nextMessage(timeout: 15_000) == .refused("The program ended before it got all of the text."))
    }

    @Test func aClientLearnsThatTheStartTextIsTyped() throws {
        let session = try TestSession()
        defer { session.end() }
        let control = try session.control()

        try control.send([.startText(Array("echo first-$((1+1))".utf8)), .typing(Typing())])

        #expect(try control.nextMessage(timeout: 15_000) == .typed)
        #expect(try waitForText("first-2", in: session))
    }

    @Test func theTextTellsThatAProgramUsesTheWholeWindow() throws {
        let session = try TestSession(command: ["/bin/sh", "-c", "echo before; printf '\\033[?1049h\\033[H'; echo inside; sleep 30"])
        defer { session.end() }
        #expect(try waitForText("inside", in: session))

        let text = try #require(try text(of: session))

        #expect(text == SessionText(text: "inside", hasEarlierLines: false, isOnlyTheWindow: true))
    }

    @Test func aWindowGetsNoAnswerToTheMessagesOfTheTool() throws {
        let session = try TestSession()
        defer { session.end() }
        #expect(try waitForText("$", in: session))
        let window = try TestTerminal(session)
        #expect(window.waitForText("$"))

        try window.sendTogether([.typing(Typing(text: "echo typed-$((6*7))", keys: [KeyPress(.enter)])), .input(Array("echo window-$((6*7))\r".utf8))])

        #expect(window.waitForText("window-42"))
        #expect(!window.screen.plainText().contains("typed-42"))
    }
}
