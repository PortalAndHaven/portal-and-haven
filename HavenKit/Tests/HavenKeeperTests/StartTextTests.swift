import Foundation
import Testing
@testable import HavenCore
@testable import HavenKeeper
@testable import HavenWire

// The rules for the moment at which the keeper types the text of a template.
struct StartTextRuleTests {
    private let start = ContinuousClock.now
    private let text = Array("/jira-auto FCT-415".utf8)

    private func after(_ seconds: Double) -> ContinuousClock.Instant {
        start + .milliseconds(Int(seconds * 1000))
    }

    // The check macro of a test takes no call that changes a value. So the rules are behind a
    // class here.
    private final class Rules {
        private var startText: StartText

        init(isForAnAITool: Bool = false) {
            startText = StartText(isForAnAITool: isForAnAITool)
        }

        var isWaiting: Bool { startText.isWaiting }
        var loss: StartText.Loss? { startText.loss }

        func drop() {
            startText.drop()
        }

        @discardableResult
        func take(_ text: [UInt8], now: ContinuousClock.Instant) -> Bool {
            startText.take(text, now: now)
        }

        func theToolReportedItsStart() {
            startText.theToolReportedItsStart()
        }

        func theSessionWrote(now: ContinuousClock.Instant, programRuns: Bool) {
            startText.theSessionWrote(now: now, programRuns: programRuns)
        }

        @discardableResult
        func next(now: ContinuousClock.Instant, shellIsIdle: Bool, textIsRead: Bool = true, aCommandHasTheKeyboard: Bool = false) -> StartText.Step? {
            startText.next(now: now, shellIsIdle: shellIsIdle, textIsRead: textIsRead, aCommandHasTheKeyboard: aCommandHasTheKeyboard)
        }

        func theOutputWasNotOfTheProgram() {
            startText.theOutputWasNotOfTheProgram()
        }

        func theEarlierOutputCounts() {
            startText.theEarlierOutputCounts()
        }

        func deadline(now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
            startText.deadline(now: now)
        }
    }

    private func waiting() -> Rules {
        let startText = Rules()
        startText.take(text, now: start)
        return startText
    }

    @Test func withoutATextTheKeeperTypesNothing() {
        let startText = Rules()
        startText.theSessionWrote(now: start, programRuns: true)

        #expect(startText.next(now: after(5), shellIsIdle: true) == nil)
        #expect(startText.deadline(now: start) == nil)
        #expect(!startText.isWaiting)
    }

    @Test func aProgramThatWroteNothingGetsNoText() {
        let startText = waiting()

        #expect(startText.next(now: after(5), shellIsIdle: true) == nil)
        #expect(startText.isWaiting)
    }

    @Test func aProgramWithoutASignGetsTheTextAfterTwoSecondsWithNoOutput() {
        let startText = waiting()
        startText.theSessionWrote(now: after(1), programRuns: true)

        #expect(startText.next(now: after(2.9), shellIsIdle: false) == nil)
        #expect(startText.next(now: after(3), shellIsIdle: false) == .text(text))
    }

    @Test func newOutputStartsTheWaitAgain() {
        let startText = waiting()
        startText.theSessionWrote(now: after(1), programRuns: true)
        startText.theSessionWrote(now: after(2.5), programRuns: true)

        #expect(startText.next(now: after(3), shellIsIdle: false) == nil)
        #expect(startText.next(now: after(4.5), shellIsIdle: false) == .text(text))
    }

    @Test func theOutputFromBeforeTheTextCounts() {
        let startText = Rules()
        startText.theSessionWrote(now: after(1), programRuns: true)

        startText.take(text, now: after(10))

        #expect(startText.next(now: after(10), shellIsIdle: false) == .text(text))
    }

    @Test func aShellWithTheKeyboardGetsTheTextAfterAShortTime() {
        let startText = waiting()
        startText.theSessionWrote(now: after(1), programRuns: true)

        #expect(startText.next(now: after(1.4), shellIsIdle: true) == nil)
        #expect(startText.next(now: after(1.5), shellIsIdle: true) == .text(text))
    }

    @Test func aToolThatReportedItsStartGetsTheTextAfterAShortTime() {
        let startText = waiting()
        startText.theSessionWrote(now: after(1), programRuns: false)
        startText.theToolReportedItsStart()

        #expect(startText.next(now: after(1.4), shellIsIdle: false) == nil)
        #expect(startText.next(now: after(1.5), shellIsIdle: false) == .text(text))
    }

    // The tool can ask the user a question before its start. The text would answer it.
    @Test func anAIToolGetsNoTextBeforeTheReportOfItsStart() {
        let startText = Rules(isForAnAITool: true)
        startText.take(text, now: start)
        startText.theSessionWrote(now: after(1), programRuns: true)

        #expect(startText.next(now: after(30), shellIsIdle: false) == nil)
        startText.theToolReportedItsStart()
        #expect(startText.next(now: after(30), shellIsIdle: false) == .text(text))
    }

    @Test func theOutputOfTheLoginShellBeforeTheProgramDoesNotCount() {
        let startText = waiting()
        startText.theSessionWrote(now: after(0.2), programRuns: false)

        #expect(startText.next(now: after(5), shellIsIdle: false) == nil)

        startText.theSessionWrote(now: after(6), programRuns: true)
        #expect(startText.next(now: after(7.9), shellIsIdle: false) == nil)
        #expect(startText.next(now: after(8), shellIsIdle: false) == .text(text))
    }

    @Test func theOutputOfACommandOfTheStartFilesDoesNotCount() {
        let startText = waiting()
        startText.theSessionWrote(now: after(1), programRuns: true)
        startText.theOutputWasNotOfTheProgram()

        #expect(startText.next(now: after(5), shellIsIdle: false) == nil)

        startText.theSessionWrote(now: after(6), programRuns: true)
        #expect(startText.next(now: after(8), shellIsIdle: false) == .text(text))
    }

    @Test func withoutASignInTimeTheEarlierOutputCounts() {
        let startText = waiting()
        startText.theSessionWrote(now: after(2), programRuns: false)

        #expect(startText.next(now: after(9), shellIsIdle: false) == nil)

        startText.theEarlierOutputCounts()
        #expect(startText.next(now: after(10), shellIsIdle: false) == .text(text))
    }

    @Test func withoutOutputTheEndOfTheTimeGivesNoText() {
        let startText = waiting()
        startText.theEarlierOutputCounts()

        #expect(startText.next(now: after(10), shellIsIdle: false) == nil)
        #expect(startText.isWaiting)
    }

    @Test func theTextWaitsWhileACommandHasTheKeyboard() {
        let startText = waiting()
        startText.theSessionWrote(now: after(1), programRuns: true)

        #expect(startText.next(now: after(5), shellIsIdle: false, aCommandHasTheKeyboard: true) == nil)
        #expect(startText.isWaiting)
        #expect(startText.next(now: after(5.1), shellIsIdle: false) == .text(text))
    }

    @Test func theEnterKeyComesAShortTimeAfterTheText() {
        let startText = waiting()
        startText.theSessionWrote(now: after(1), programRuns: true)
        startText.next(now: after(3), shellIsIdle: false)

        #expect(startText.next(now: after(3.2), shellIsIdle: false) == nil)
        #expect(startText.deadline(now: after(3.2)) == after(3.25))
        #expect(startText.next(now: after(3.25), shellIsIdle: false) == .enter)
        #expect(startText.next(now: after(9), shellIsIdle: true) == nil)
        #expect(startText.deadline(now: after(9)) == nil)
    }

    @Test func theEnterKeyWaitsWhileTheProgramStillTakesTheText() {
        let startText = waiting()
        startText.theSessionWrote(now: after(1), programRuns: true)
        startText.next(now: after(3), shellIsIdle: false)

        #expect(startText.next(now: after(3.25), shellIsIdle: false, textIsRead: false) == nil)
        #expect(startText.next(now: after(3.4), shellIsIdle: false, textIsRead: false) == nil)
        #expect(startText.deadline(now: after(3.4)) == after(3.65))

        #expect(startText.next(now: after(3.5), shellIsIdle: false) == nil)
        #expect(startText.next(now: after(3.65), shellIsIdle: false) == .enter)
    }

    @Test func aProgramThatDoesNotReadTheTextForAMinuteGetsNoEnterKey() {
        let startText = waiting()
        startText.theSessionWrote(now: after(1), programRuns: true)
        startText.next(now: after(3), shellIsIdle: false)

        #expect(startText.next(now: after(62.9), shellIsIdle: false, textIsRead: false) == nil)
        #expect(startText.next(now: after(63), shellIsIdle: false, textIsRead: false) == nil)

        #expect(startText.next(now: after(70), shellIsIdle: false) == nil)
        #expect(startText.deadline(now: after(70)) == nil)
    }

    @Test func aTextThatWaitedAMinuteIsGone() {
        let startText = waiting()

        #expect(startText.next(now: after(60), shellIsIdle: true) == nil)
        #expect(!startText.isWaiting)

        startText.theSessionWrote(now: after(61), programRuns: true)
        #expect(startText.next(now: after(70), shellIsIdle: true) == nil)
    }

    @Test func aTextThatTheProgramDidNotGetHasAReason() {
        let late = waiting()
        late.next(now: after(60), shellIsIdle: true)
        #expect(late.loss == .programWasNotReady)

        let ended = waiting()
        ended.drop()
        #expect(ended.loss == .programEnded)

        let endedBeforeTheText = Rules()
        endedBeforeTheText.drop()
        #expect(endedBeforeTheText.loss == nil)
        endedBeforeTheText.take(text, now: start)
        #expect(endedBeforeTheText.loss == .programEnded)

        let tooLong = Rules()
        tooLong.take([UInt8](repeating: 0x61, count: TypedText.longest + 1), now: start)
        #expect(tooLong.loss == .textIsTooLong)
    }

    @Test func aTextThatTheProgramGotHasNoLoss() {
        let startText = waiting()
        startText.theSessionWrote(now: start, programRuns: true)
        #expect(startText.next(now: after(3), shellIsIdle: true) == .text(text))
        #expect(startText.next(now: after(4), shellIsIdle: true) == .enter)

        startText.drop()
        startText.take(Array("a second text".utf8), now: after(5))

        #expect(startText.loss == nil)
    }

    @Test func onlyTheFirstTextCounts() {
        let startText = waiting()

        #expect(!startText.take(Array("a second text".utf8), now: after(1)))

        startText.theSessionWrote(now: after(1), programRuns: true)
        #expect(startText.next(now: after(3), shellIsIdle: false) == .text(text))
        #expect(!startText.take(Array("a third text".utf8), now: after(4)))
    }

    @Test func anEmptyTextAndATextThatIsTooLongAreNoText() {
        let startText = Rules()

        #expect(!startText.take([], now: start))
        #expect(!startText.take([0x1B, 0x03], now: start))
        #expect(!startText.take([UInt8](repeating: 0x61, count: TypedText.longest + 1), now: start))
        #expect(!startText.isWaiting)
    }

    @Test func aKeyInTheTextIsNotTyped() {
        let startText = Rules()
        startText.take(Array("a\u{1B}[201~b\u{03}\tc\nd\u{7F}é".utf8), now: start)
        startText.theSessionWrote(now: start, programRuns: true)

        #expect(startText.next(now: after(2), shellIsIdle: false) == .text(Array("a[201~b\tc\ndé".utf8)))
    }

    @Test func aNewLineIsTypedAsTheReturnKeyAndAPasteHasItsMarks() {
        let lines = Array("one\ntwo".utf8)

        #expect(TypedText.bytes(lines, withPasteMarks: false) == Array("one\rtwo".utf8))
        #expect(TypedText.bytes(lines, withPasteMarks: true) == Array("\u{1B}[200~one\rtwo\u{1B}[201~".utf8))
    }

    @Test func aTabIsTypedAsSpacesWithoutPasteMarks() {
        let text = Array("make\ttest".utf8)

        #expect(TypedText.bytes(text, withPasteMarks: false) == Array("make    test".utf8))
        #expect(TypedText.bytes(text, withPasteMarks: true) == Array("\u{1B}[200~make\ttest\u{1B}[201~".utf8))
    }

    @Test func theEnterKeyHasTheFormThatTheProgramAskedFor() {
        #expect(StartText.enter(allKeysAsEscapeCodes: false) == [0x0D])
        #expect(StartText.enter(allKeysAsEscapeCodes: true) == Array("\u{1B}[13u".utf8))
    }
}

// The keeper with a real program.
struct StartTextTests {
    // Shows a prompt, reads one line and shows what it got.
    private static let reader = "printf \"ready> \"; read line; echo \"got: $line\"; sleep 30"

    @Test func theKeeperTypesTheTextAndTheEnterKeyIntoTheShellOfATerminalSession() throws {
        let session = try TestSession(command: [], environment: ["SHELL": "/bin/sh"])
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let terminal = try TestTerminal(session)

        try watcher.send(.startText(Array("echo typed-$((40 + 2))".utf8)))

        #expect(terminal.waitForText("typed-42"))
    }

    @Test func theTextOfATerminalSessionWaitsWhileACommandOfTheStartFilesReadsTheKeyboard() throws {
        let home = TestSession.makeHome()
        try FileManager.default.createDirectory(at: home.home, withIntermediateDirectories: true)
        let startFile = home.home.appending(path: ".zshrc")
        try Data("/bin/sh -c 'printf \"question? \"; read answer; echo \"answer: $answer\"'\n".utf8).write(to: startFile)
        let environment = ["SHELL": "/bin/zsh", "ZDOTDIR": home.home.path(percentEncoded: false)]
        let session = try TestSession(command: [], environment: environment, paths: home)
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("question?"))

        try watcher.send(.startText(Array("hello".utf8)))

        #expect(!terminal.waitForText("answer: hello", seconds: 5))
    }

    @Test func theKeeperTypesTheTextIntoAProgramThatReportedItsStart() throws {
        let session = try TestSession(command: ["/bin/sh", "-c", Self.reader])
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("ready>"))

        try watcher.send(.startText(Array("/jira-auto FCT-415".utf8)))
        try watcher.send(.programIsReady)

        #expect(terminal.waitForText("got: /jira-auto FCT-415", seconds: 1.8))
    }

    @Test func aProgramWithoutASignGetsTheTextAfterTwoSecondsWithNoOutput() throws {
        let session = try TestSession(command: ["/bin/sh", "-c", "sleep 1; \(Self.reader)"])
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let terminal = try TestTerminal(session)

        try watcher.send(.startText(Array("hello".utf8)))
        #expect(terminal.waitForText("ready>"))

        #expect(!terminal.waitForText("got: hello", seconds: 1.5))
        #expect(terminal.waitForText("got: hello"))
    }

    @Test func theTextWaitsForTheProgramThatTheLoginShellStarts() throws {
        let command = ["/bin/zsh", "-f", "-c", "printf 'from the start files'; sleep 3; exec /bin/sh -c '\(Self.reader)'"]
        let session = try TestSession(command: command)
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let terminal = try TestTerminal(session)

        try watcher.send(.startText(Array("hello".utf8)))
        #expect(terminal.waitForText("ready>"))

        #expect(!terminal.waitForText("got: hello", seconds: 1.5))
        #expect(terminal.waitForText("got: hello"))
    }

    // An interactive shell gives the keyboard to each command of its start files, as it does
    // later to the program. The first command here writes and the second one is silent for
    // longer than the wait of the keeper.
    @Test func theTextWaitsWhileACommandOfTheStartFilesHasTheKeyboard() throws {
        let startFiles = "/bin/sh -c 'echo from the start files; sleep 0.5'; sleep 3"
        let command = ["/bin/zsh", "-f", "-i", "-c", "\(startFiles); exec /bin/sh -c '\(Self.reader)'"]
        let session = try TestSession(command: command)
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let terminal = try TestTerminal(session)

        try watcher.send(.startText(Array("hello".utf8)))
        #expect(terminal.waitForText("ready>"))

        #expect(!terminal.waitForText("got: hello", seconds: 1.5))
        #expect(terminal.waitForText("got: hello"))
    }

    // This program shows no sign: it is the command itself, and it does not become a different
    // program. It draws its prompt at once and then writes nothing more.
    @Test func aProgramWithNoSignGetsTheTextWhenTheTimeForTheStartFilesIsOver() throws {
        let session = try TestSession(command: ["/bin/bash", "-c", Self.reader])
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("ready>"))

        try watcher.send(.startText(Array("hello".utf8)))

        #expect(!terminal.waitForText("got: hello", seconds: 5))
        #expect(terminal.waitForText("got: hello", seconds: 9))
    }

    @Test func aWindowOfTheSessionCannotGiveAStartText() throws {
        let session = try TestSession(command: [], environment: ["SHELL": "/bin/sh"])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        #expect(terminal.waitForText("$"))

        try terminal.send(.startText(Array("echo typed-$((40 + 2))".utf8)))

        #expect(!terminal.waitForText("typed-42", seconds: 3))
    }

    @Test func aProgramThatAskedForPasteMarksGetsThemAroundTheText() throws {
        let home = TestSession.makeHome()
        let file = home.home.appending(path: "keys").path(percentEncoded: false)
        let keys = "\u{1B}[200~ab\rcd\u{1B}[201~\r"
        let script = "printf '\\033[?2004h'; stty raw -echo; dd bs=1 count=\(keys.utf8.count) of='\(file)' 2>/dev/null; stty sane; echo done; sleep 30"
        let session = try TestSession(command: ["/bin/sh", "-c", script], paths: home)
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let terminal = try TestTerminal(session)
        #expect(terminal.wait { terminal.receivedBytes > 0 })

        try watcher.send(.startText(Array("ab\ncd".utf8)))
        try watcher.send(.programIsReady)

        #expect(terminal.waitForText("done"))
        #expect(FileManager.default.contents(atPath: file) == Data(keys.utf8))
    }
}
