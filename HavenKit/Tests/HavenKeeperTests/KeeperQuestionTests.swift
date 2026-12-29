import Darwin
import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenKeeper
@testable import HavenWire

// A program asks the terminal a question and waits for the answer. These tests check who answers.
struct KeeperQuestionTests {
    private static let question = Array("\u{1B}[c".utf8)
    private static let answerOfTheKeeper = "\u{1B}[?62;22"

    private static let report = #"printf 'got=%s=\n' "$(printf '%s' "$reply" | od -An -tx1 | tr -d ' \n')""#

    // Asks "which terminal are you?" and prints the answer in hex. The answer ends with the letter c.
    private static let askAfterEnter = """
    IFS= read -r go
    stty raw -echo
    printf '\\033[c'
    IFS= read -r -d c -t 5 reply
    stty sane
    \(report)
    sleep 60
    """

    private static let askAtOnce = """
    stty raw -echo
    printf '\\033[c'
    IFS= read -r -d c -t 5 reply
    stty sane
    printf '%s' "$reply" | od -An -tx1 | tr -d ' \\n' > "$ANSWER_FILE"
    sleep 60
    """

    // Waits for a file first. So a test can connect a client that does not type before the question.
    private static let askWhenTheFileExists = """
    until [ -e "$GO_FILE" ]; do sleep 0.1; done
    \(askAtOnce)
    """

    // Waits for Enter first, so the program starts to listen while a window is connected.
    private static let waitForFocusLost = """
    IFS= read -r go
    stty raw -echo
    printf '\\033[?1004hready\\r\\n'
    IFS= read -r -d O -t 10 reply
    stty sane
    \(report)
    sleep 60
    """

    private static let focusGained = "\u{1B}[I".hexOfUTF8
    private static let focusLost = "\u{1B}[O".hexOfUTF8

    // Asks for the reports of the focus and prints each byte that it gets in hex, up to the
    // letter X. So a test sees each report at once and in its order.
    private static let printFocusReports = """
    IFS= read -r go
    stty raw -echo
    printf '\\033[?1004hready '
    while IFS= read -r -n 1 -t 10 byte; do
      printf '%s' "$byte" | od -An -tx1 | tr -d ' \\n'
      [ "$byte" = X ] && break
    done
    stty sane
    sleep 60
    """

    private static let questionAboutTheStatus = "\u{1B}]7501;?\u{1B}\\"
    private static let answerAboutTheStatus = "\u{1B}]7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth\u{1B}\\"

    // Asks "do you know the program status?" and prints each byte of the answers in hex, up to the
    // letter X.
    private static let askAboutTheStatus = """
    IFS= read -r go
    stty raw -echo
    printf 'ready \\033]7501;?\\033\\\\'
    while IFS= read -r -n 1 -t 10 byte; do
      [ "$byte" = X ] && break
      printf '%s' "$byte" | od -An -tx1 | tr -d ' \\n'
    done
    stty sane
    printf ' end'
    sleep 60
    """

    private func containsQuestion(_ bytes: [UInt8]) -> Bool {
        bytes.count >= Self.question.count && bytes.indices.dropLast(Self.question.count - 1).contains { index in
            Array(bytes[index..<index + Self.question.count]) == Self.question
        }
    }

    @Test func theKeeperAnswersWhenNoClientIsConnected() throws {
        let paths = TestSession.makeHome()
        let answerFile = paths.home.appending(path: "answer.txt")
        let session = try TestSession(command: ["/bin/bash", "-c", Self.askAtOnce], environment: ["ANSWER_FILE": answerFile.path(percentEncoded: false)], paths: paths)
        defer { session.end() }

        let deadline = Date.now.addingTimeInterval(10)
        var answer = ""
        while answer.isEmpty, Date.now < deadline {
            usleep(50000)
            answer = (try? String(contentsOf: answerFile, encoding: .utf8)) ?? ""
        }

        #expect(answer == Self.answerOfTheKeeper.hexOfUTF8)
    }

    // Returns when the program has its terminal in the mode in which each byte counts at once.
    private func startProgram(_ script: String) throws -> ProgramTerminal {
        let environment = ["PATH": "/usr/bin:/bin"]
        let command = try ProgramCommand.resolve(["/bin/sh", "-c", "stty raw -echo; echo ready; \(script)"], environment: environment, workingDirectory: "/tmp")
        let program = try ProgramTerminal.start(command, environment: environment, workingDirectory: "/tmp", size: TerminalSize(columns: 80, rows: 24))
        var output = [UInt8](repeating: 0, count: 1024)
        let deadline = Date.now.addingTimeInterval(10)
        while Date.now < deadline {
            if case .bytes = program.read(into: &output) {
                break
            }
            usleep(20000)
        }
        return program
    }

    @Test func theBufferForASlowProgramHasNoBytesThatTheProgramReadLongAgo() throws {
        let program = try startProgram("exec cat > /dev/null")
        defer { program.signal(SIGKILL) }
        let limit = ProgramTerminal.mostWaitingBytesForReplies
        var mostReadBytes = 0

        program.queueInput([UInt8](repeating: 0x41, count: 8 * limit))
        let deadline = Date.now.addingTimeInterval(20)
        while program.hasPendingInput, Date.now < deadline {
            program.writePendingInput()
            mostReadBytes = max(mostReadBytes, program.bytesInTheBuffer - program.waitingBytes)
        }

        #expect(!program.hasPendingInput)
        #expect(mostReadBytes <= limit)
        #expect(program.bytesInTheBuffer == 0)
    }

    // `cat` of a file full of questions reads no answer.
    @Test func theAnswersForAProgramThatReadsNothingHaveALimitAndAKeyStillCounts() throws {
        let program = try startProgram("sleep 60")
        defer { program.signal(SIGKILL) }
        let answers = [UInt8](repeating: 0x41, count: 1024)

        for _ in 0..<1000 {
            program.queueReplies(answers)
        }
        let waiting = program.waitingBytes
        program.queueInput([0x03])

        #expect(waiting >= ProgramTerminal.mostWaitingBytesForReplies)
        #expect(waiting < ProgramTerminal.mostWaitingBytesForReplies + answers.count)
        #expect(program.waitingBytes == waiting + 1)
    }

    @Test func theKeeperAnswersWhenOnlyAWatcherIsConnected() throws {
        let paths = TestSession.makeHome()
        let answerFile = paths.home.appending(path: "answer.txt")
        let goFile = paths.home.appending(path: "go.txt")
        let environment = ["ANSWER_FILE": answerFile.path(percentEncoded: false), "GO_FILE": goFile.path(percentEncoded: false)]
        let session = try TestSession(command: ["/bin/bash", "-c", Self.askWhenTheFileExists], environment: environment, paths: paths)
        defer { session.end() }
        let watcher = try TestWatcher(session)

        try Data().write(to: goFile)
        var answer = ""
        watcher.wait {
            answer = (try? String(contentsOf: answerFile, encoding: .utf8)) ?? ""
            return !answer.isEmpty
        }

        #expect(answer == Self.answerOfTheKeeper.hexOfUTF8)
        #expect(watcher.outputMessages == 0)
    }

    @Test func aConnectedTerminalAnswersAndTheKeeperIsSilent() throws {
        let session = try TestSession(command: ["/bin/bash", "-c", Self.askAfterEnter])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        terminal.answer = { [self] output in
            containsQuestion(output) ? .reply(Array("\u{1B}[?1;2c".utf8)) : nil
        }

        try terminal.type("go\r")

        #expect(terminal.waitForText("got=\("\u{1B}[?1;2".hexOfUTF8)="))
    }

    @Test(arguments: [nil, "\u{1B}]7501;?:states=idle\u{1B}\\"])
    func theProgramGetsOneAnswerAboutTheStatusWhileAWindowShowsTheSession(answerOfTheWindow: String?) throws {
        let session = try TestSession(command: ["/bin/bash", "-c", Self.askAboutTheStatus])
        defer { session.end() }
        let terminal = try TestTerminal(session, size: TerminalSize(columns: 400, rows: 24))
        terminal.answer = { output in
            String(decoding: output, as: UTF8.self).contains(Self.questionAboutTheStatus) ? answerOfTheWindow.map { .reply(Array($0.utf8)) } : nil
        }

        try terminal.type("go\r")
        #expect(terminal.waitForText("ready \(Self.answerAboutTheStatus.hexOfUTF8)"))
        try terminal.type("X")

        #expect(terminal.waitForText("ready \(Self.answerAboutTheStatus.hexOfUTF8) end"))
    }

    @Test func onlyTheAnswerOfTheActiveClientReachesTheProgram() throws {
        let session = try TestSession(command: ["/bin/bash", "-c", Self.askAfterEnter])
        defer { session.end() }
        let active = try TestTerminal(session)
        let viewer = try TestTerminal(session)
        viewer.answer = { [self] output in
            containsQuestion(output) ? .reply(Array("\u{1B}[?9;9c".utf8)) : nil
        }
        active.answer = { [self] output in
            containsQuestion(output) ? .reply(Array("\u{1B}[?1;2c".utf8)) : nil
        }

        try active.type("go\r")
        viewer.wait(seconds: 2) { viewer.screen.plainText().contains("got=") }

        #expect(active.waitForText("got=\("\u{1B}[?1;2".hexOfUTF8)="))
    }

    @Test func theProgramHearsThatNobodyLooksAnymore() throws {
        let session = try TestSession(command: ["/bin/bash", "-c", Self.waitForFocusLost])
        defer { session.end() }
        let first = try TestTerminal(session)
        try first.type("go\r")
        #expect(first.waitForText("ready"))

        first.disappear()
        #expect(session.waitUntilWindows(0))
        let second = try TestTerminal(session)

        #expect(second.waitForText("got=\("\u{1B}[".hexOfUTF8)="))
    }

    @Test func aWatcherDoesNotGiveTheSessionFocus() throws {
        let session = try TestSession(command: ["/bin/bash", "-c", Self.waitForFocusLost])
        defer { session.end() }
        let watcher = try TestWatcher(session)
        let first = try TestTerminal(session)
        try first.type("go\r")
        #expect(first.waitForText("ready"))

        try watcher.send(.focus(true))
        first.disappear()
        #expect(watcher.waitForInfo { $0.terminalClients == 0 })
        let second = try TestTerminal(session)

        #expect(second.waitForText("got=\("\u{1B}[".hexOfUTF8)="))
    }

    @Test func theProgramHearsNothingWhenANewWindowTakesOverAtOnce() throws {
        let session = try TestSession(command: ["/bin/bash", "-c", Self.waitForFocusLost])
        defer { session.end() }
        let first = try TestTerminal(session)
        try first.type("go\r")
        #expect(first.waitForText("ready"))

        let second = try TestTerminal(session)
        #expect(session.waitUntilWindows(2))
        first.disappear()
        #expect(session.waitUntilWindows(1))

        #expect(!second.waitForText("got=", seconds: 1))
    }

    @Test func theProgramHearsWhenAWindowLosesFocus() throws {
        let session = try TestSession(command: ["/bin/bash", "-c", Self.waitForFocusLost])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        try terminal.type("go\r")
        #expect(terminal.waitForText("ready"))

        try terminal.send(.focus(false))

        #expect(terminal.waitForText("got=\("\u{1B}[".hexOfUTF8)="))
    }

    @Test func aSecondReportOfTheFocusTellsTheProgramNothing() throws {
        let session = try TestSession(command: ["/bin/bash", "-c", Self.printFocusReports])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        try terminal.type("go\r")
        #expect(terminal.waitForText("ready"))
        try terminal.send(.focus(false))
        #expect(terminal.waitForText("ready \(Self.focusLost)"))
        try terminal.send(.focus(true))
        #expect(terminal.waitForText("ready \(Self.focusLost)\(Self.focusGained)"))

        try terminal.send(.focus(true))
        let second = try TestTerminal(session)
        try second.send(.focus(true))
        try second.type("X")

        #expect(terminal.waitForText("ready \(Self.focusLost)\(Self.focusGained)58"))
    }

    // A window of Portal reports this when the user touches a terminal that has no keyboard.
    @Test func theProgramHearsNothingWhenAWindowReportsTheUserAndNoKeyboardTogether() throws {
        let session = try TestSession(command: ["/bin/bash", "-c", Self.printFocusReports])
        defer { session.end() }
        let terminal = try TestTerminal(session)
        try terminal.type("go\r")
        #expect(terminal.waitForText("ready"))
        try terminal.send(.focus(false))
        #expect(terminal.waitForText("ready \(Self.focusLost)"))

        try terminal.sendTogether([.focus(true), .focus(false)])
        try terminal.type("X")

        #expect(terminal.waitForText("ready \(Self.focusLost)58"))
    }
}
