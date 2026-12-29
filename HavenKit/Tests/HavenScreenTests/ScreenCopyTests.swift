import Foundation
import Testing
@testable import HavenScreen

struct ScreenCopyTests {
    private let escape = "\u{1B}"

    private func screen(columns: UInt16 = 40, rows: UInt16 = 8, _ output: String) throws -> ScreenCopy {
        let screen = try ScreenCopy(columns: columns, rows: rows)
        screen.write(Array(output.utf8))
        return screen
    }

    private func clientTerminal(after bytes: [UInt8], columns: UInt16 = 40, rows: UInt16 = 8) throws -> ScreenCopy {
        let client = try ScreenCopy(columns: columns, rows: rows)
        client.write(bytes)
        return client
    }

    @Test func aRedrawGivesTheSameTextAndCursorInAnotherTerminal() throws {
        let session = try screen("first line\r\n\(escape)[1;31mred\(escape)[0m and normal\r\n> typed")

        let client = try clientTerminal(after: session.redraw())

        #expect(client.plainText() == session.plainText())
        #expect(client.cursor == session.cursor)
    }

    @Test func aRedrawKeepsTheColorsTheStylesAndTheLinks() throws {
        let session = try screen(
            "\(escape)[1mbold\(escape)[0m \(escape)[3;4mitalic underline\(escape)[0m \(escape)[38;2;10;200;30mtrue color\(escape)[0m\r\n"
                + "\(escape)[48;5;196mbackground\(escape)[0m \(escape)[7mreverse\(escape)[0m \(escape)[9mstrike\(escape)[0m \(escape)[2mfaint\(escape)[0m\r\n"
                + "\(escape)]8;;https://example.com\(escape)\\a link\(escape)]8;;\(escape)\\ and \(escape)[4:3mcurly\(escape)[0m ✓ 日本語\r\n> "
        )

        let client = try clientTerminal(after: session.redraw())

        #expect(session.styledText().contains("38;2;10;200;30"))
        #expect(session.styledText().contains("https://example.com"))
        #expect(client.styledText() == session.styledText())
    }

    @Test func aRedrawRebuildsTheScrollback() throws {
        let session = try screen(rows: 4, (1...30).map { "line \($0)\r\n" }.joined() + "> ")

        let client = try clientTerminal(after: session.redraw(), rows: 4)

        #expect(session.scrollbackRows == 27)
        #expect(client.scrollbackRows == session.scrollbackRows)
        #expect(client.plainText() == session.plainText())
        #expect(client.cursor == session.cursor)
    }

    @Test func aRedrawOfAShortScrollbackAddsNoEmptyLines() throws {
        let session = try screen(rows: 6, (1...8).map { "line \($0)\r\n" }.joined())

        let client = try clientTerminal(after: session.redraw(), rows: 6)

        #expect(client.scrollbackRows == session.scrollbackRows)
        #expect(client.plainText() == session.plainText())
    }

    @Test func aLongLineWrapsAgainInTheClient() throws {
        let session = try screen(columns: 20, rows: 4, "a long line that is wider than the window of the terminal")

        let client = try clientTerminal(after: session.redraw(), columns: 20, rows: 4)
        client.resize(columns: 60, rows: 4, cellWidth: 0, cellHeight: 0)

        #expect(client.plainText() == "a long line that is wider than the window of the terminal")
    }

    private static let lineOfElevenRows = (1...30).map { "word\($0) " }.joined()
    private static let lineOfThreeRows = (1...8).map { "part\($0) " }.joined()

    @Test(arguments: [
        "first\r\n" + lineOfElevenRows,
        "first\r\n" + lineOfThreeRows + "\r\n" + (1...6).map { "short \($0)\r\n" }.joined() + "> ",
        lineOfElevenRows,
    ])
    func aRedrawOfALineThatStartsInTheScrollbackGivesTheSameScreen(output: String) throws {
        let session = try screen(columns: 20, rows: 8, output)

        let client = try clientTerminal(after: session.redraw(), columns: 20, rows: 8)

        #expect(session.scrollbackRows > 0)
        #expect(client.scrollbackRows == session.scrollbackRows)
        #expect(client.plainText() == session.plainText())
        #expect(client.styledText() == session.styledText())
        #expect(client.cursor == session.cursor)
    }

    @Test(arguments: [
        "first\r\n" + lineOfElevenRows,
        "first\r\n" + lineOfThreeRows + "\r\n" + (1...6).map { "short \($0)\r\n" }.joined() + "> ",
        lineOfElevenRows,
    ])
    func aLineThatStartsInTheScrollbackStaysOneLineAfterAResizeOfTheClient(output: String) throws {
        let session = try screen(columns: 20, rows: 8, output)
        let client = try clientTerminal(after: session.redraw(), columns: 20, rows: 8)

        client.resize(columns: 50, rows: 8, cellWidth: 0, cellHeight: 0)
        session.resize(columns: 50, rows: 8, cellWidth: 0, cellHeight: 0)

        #expect(client.plainText() == session.plainText())
    }

    @Test func aRedrawRestoresTheAlternateScreen() throws {
        let session = try screen("shell prompt\r\n\(escape)[?1049h\(escape)[2J\(escape)[3;5Hfull screen program")

        let client = try clientTerminal(after: session.redraw())

        #expect(client.isAlternateScreen)
        #expect(client.plainText() == session.plainText())
        #expect(client.cursor == session.cursor)
    }

    @Test func aRedrawRestoresTheKeyboardProtocolAndTheModes() throws {
        let session = try screen("\(escape)[>1u\(escape)[?2004h\(escape)[?1004hprompt")

        let client = try clientTerminal(after: session.redraw())

        #expect(client.kittyKeyboardFlags == 1)
        #expect(client.isModeSet(.bracketedPaste))
        #expect(client.isModeSet(.focusEvents))
    }

    @Test func aRedrawRestoresTheTitle() throws {
        let session = try screen("\(escape)]2;my session\u{07}text")

        let client = try clientTerminal(after: session.redraw())

        #expect(client.title == "my session")
    }

    @Test(arguments: [
        ("", "0"),
        ("\u{1B}[1 q", "1"),
        ("\u{1B}[2 q", "2"),
        ("\u{1B}[3 q", "3"),
        ("\u{1B}[4 q", "4"),
        ("\u{1B}[5 q", "5"),
        ("\u{1B}[6 q", "6"),
        ("\u{1B}[5 q\u{1B}[0 q", "0"),
    ])
    func aRedrawRestoresTheShapeOfTheCursor(output: String, shape: String) throws {
        let session = try screen(output + "text")

        let redraw = String(decoding: session.redraw(), as: UTF8.self)

        #expect(redraw.hasSuffix("\u{1B}[\(shape) q"))
    }

    @Test func aRedrawLeavesOutSynchronizedOutputAndKeepsItInTheSession() throws {
        let session = try screen("\(escape)[?2026hhalf a frame")

        let client = try clientTerminal(after: session.redraw())

        #expect(!client.isModeSet(.synchronizedOutput))
        #expect(session.isModeSet(.synchronizedOutput))
    }

    @Test func theLeaveSequencePutsTheClientBackToNormal() throws {
        let session = try screen("\(escape)[?1049h\(escape)[>1u\(escape)[?2004h\(escape)[?1004h\(escape)[?25lprogram")
        let client = try clientTerminal(after: session.redraw())

        client.write(session.leaveSequence())

        #expect(!client.isAlternateScreen)
        #expect(client.kittyKeyboardFlags == 0)
        #expect(!client.isModeSet(.bracketedPaste))
        #expect(!client.isModeSet(.focusEvents))
    }

    @Test func aClientThatMissedOutputGetsTheCurrentScreen() throws {
        let session = try screen("\(escape)[?1049h\(escape)[?2004hold program")
        let client = try clientTerminal(after: session.redraw())
        session.write(Array("\(escape)[?2004l\(escape)[?1049lback in the shell\r\n$ ".utf8))

        client.write(session.resynchronize())

        #expect(!client.isAlternateScreen)
        #expect(!client.isModeSet(.bracketedPaste))
        #expect(client.plainText() == session.plainText())
        #expect(client.cursor == session.cursor)
    }

    @Test func theCopyAnswersTheQuestionsOfAProgram() throws {
        let session = try ScreenCopy(columns: 40, rows: 8)
        session.terminalVersion = "ghostty 1.3.2"

        session.write(Array("\(escape)[c\(escape)[>c\(escape)[>q\(escape)[?2026$p".utf8))

        let replies = String(decoding: session.takeReplies(), as: UTF8.self)
        #expect(replies == "\(escape)[?62;22c\(escape)[>1;10;0c\(escape)P>|ghostty 1.3.2\(escape)\\\(escape)[?2026;2$y")
        #expect(session.takeReplies().isEmpty)
    }

    @Test func theCopyReportsItsSize() throws {
        let session = try ScreenCopy(columns: 40, rows: 8)
        session.resize(columns: 100, rows: 30, cellWidth: 8, cellHeight: 16)

        session.write(Array("\(escape)[18t".utf8))

        #expect(String(decoding: session.takeReplies(), as: UTF8.self) == "\(escape)[8;30;100t")
    }

    @Test func theCopyKnowsWhenAProgramIsInTheMiddleOfASequence() throws {
        let session = try screen("text\(escape)[38;2;10")

        #expect(!session.isAtGround)
        #expect(session.unfinishedSequence() == Array("\(escape)[38;2;10".utf8))

        session.write(Array(";20;30m".utf8))

        #expect(session.isAtGround)
        #expect(session.unfinishedSequence() == [])
    }

    @Test func aResizeWrapsTheLinesAgain() throws {
        let session = try screen(columns: 40, rows: 4, "one line of exactly forty characters ...")

        session.resize(columns: 20, rows: 4, cellWidth: 0, cellHeight: 0)

        #expect(session.plainText() == "one line of exactly\nforty characters ...")
    }

    @Test(arguments: [
        ("9;4;3", true),
        ("9;4;1;40", true),
        ("9;4;2", true),
        ("9;4;4", true),
        ("9;4;0", false),
    ])
    func theProgressOfTheProgramIsASignal(sequence: String, isShown: Bool) throws {
        let session = try screen("before \(escape)]\(sequence)\u{07}after")

        #expect(session.takeSignals() == [.progress(isShown: isShown)])
        #expect(session.plainText() == "before after")
    }

    @Test func aNotificationOfTheProgramIsASignalWithItsText() throws {
        let session = try screen("\(escape)]777;notify;Claude Code;Claude needs your permission\u{07}\(escape)]9;Build finished\(escape)\\")

        #expect(session.takeSignals() == [.notification("Claude needs your permission"), .notification("Build finished")])
        #expect(session.plainText() == "")
    }

    @Test func aNotificationWithOnlyATitleHasTheTitleAsItsText() throws {
        let session = try screen("\(escape)]777;notify;Tests passed;\u{07}")

        #expect(session.takeSignals() == [.notification("Tests passed")])
    }

    @Test func theBellIsASignalAndTheEndOfATitleIsNot() throws {
        let session = try screen("\(escape)]2;a title\u{07}text\u{07}")

        #expect(session.takeSignals() == [.bell])
        #expect(session.title == "a title")
    }

    @Test func aNotificationOfTheKittyProtocolIsNoSignal() throws {
        let session = try screen("\(escape)]99;;Build finished\(escape)\\")

        #expect(session.takeSignals() == [])
        #expect(session.plainText() == "")
    }

    @Test func theSignalsAreTakenOneTime() throws {
        let session = try screen("\u{07}")
        _ = session.takeSignals()

        session.write(Array("text".utf8))

        #expect(session.takeSignals().isEmpty)
    }

    @Test func aResetOfTheTerminalRemovesTheProgress() throws {
        let session = try screen("\(escape)]9;4;3\u{07}")
        _ = session.takeSignals()

        session.write(Array("\(escape)c".utf8))

        #expect(session.takeSignals() == [.progress(isShown: false), .programStatus(ProgramStatus(state: .clear))])
    }

    @Test func onlyTheNewestSignalsWaitWhenNobodyTakesThem() throws {
        let notes = (1...300).map { "\(escape)]9;note \($0)\u{07}" }.joined()
        let session = try screen(notes + "\(escape)]9;4;3\u{07}")

        let signals = session.takeSignals()

        #expect(signals.count == 256)
        #expect(signals.first == .notification("note 46"))
        #expect(signals.last == .progress(isShown: true))
    }

    @Test(arguments: [
        ("state=idle", ProgramStatus(state: .idle)),
        ("state=working:app=codex", ProgramStatus(state: .working)),
        ("state=done", ProgramStatus(state: .done)),
        ("state=error:msg=VGVzdHMgZmFpbGVk", ProgramStatus(state: .error, message: "Tests failed")),
        ("state=blocked:kind=permission:id=startup/hooks:app=codex", ProgramStatus(id: "startup/hooks", state: .blocked(.permission))),
        ("state=blocked:kind=question:msg=QXBwbHk/", ProgramStatus(state: .blocked(.question), message: "Apply?")),
        ("state=blocked:kind=auth", ProgramStatus(state: .blocked(.login))),
        ("state=blocked", ProgramStatus(state: .blocked(nil))),
        ("state=blocked:kind=new", ProgramStatus(state: .blocked(nil))),
        ("state=working:msg=%%%", ProgramStatus(state: .working)),
        ("state=clear:id=startup", ProgramStatus(id: "startup", state: .clear)),
    ])
    func theStatusOfTheProgramIsASignal(report: String, status: ProgramStatus) throws {
        let session = try screen("before \(escape)]7501;\(report)\(escape)\\after")

        #expect(session.takeSignals() == [.programStatus(status)])
        #expect(session.plainText() == "before after")
    }

    @Test(arguments: ["state=new", "kind=permission", ""])
    func aStatusThatTheProtocolDoesNotKnowIsNoSignal(report: String) throws {
        let session = try screen("before \(escape)]7501;\(report)\(escape)\\after")

        #expect(session.takeSignals() == [])
        #expect(session.plainText() == "before after")
    }

    @Test func aProgramThatAsksForTheProtocolOfTheStatusGetsAnAnswer() throws {
        let session = try screen("\(escape)]7501;?\(escape)\\\(escape)[5n")

        #expect(String(decoding: session.takeReplies(), as: UTF8.self) == "\(escape)[0n")
        #expect(String(decoding: session.takeRepliesAboutTheStatus(), as: UTF8.self) == "\(escape)]7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth\(escape)\\")
        #expect(session.takeSignals() == [])
    }

    @Test func onlyAFirstPromptOfTheShellIsASignal() throws {
        let session = try screen("\(escape)]133;A\u{07}$ \(escape)]133;B\u{07}\(escape)]133;P;k=r\u{07}right\(escape)]133;C\u{07}")

        #expect(session.takeSignals() == [.prompt])
    }

    @Test func manyBellsDoNotPushOutTheProgressBeforeThem() throws {
        let session = try screen("\(escape)]9;4;3\u{07}" + String(repeating: "\u{07}", count: 200))

        #expect(session.takeSignals() == [.progress(isShown: true), .bell])
    }

    @Test func aNotificationOfMoreThanTheLimitOfTheLibraryIsNoSignal() throws {
        let short = try screen("\(escape)]9;" + String(repeating: "é", count: 1000) + "\u{07}")
        let long = try screen("\(escape)]9;" + String(repeating: "é", count: 3000) + "\u{07}after")

        #expect(short.takeSignals() == [.notification(String(repeating: "é", count: 1000))])
        #expect(long.takeSignals() == [])
        #expect(long.plainText() == "after")
    }

    // MARK: - Clear

    private static let thirtyLinesAndAPrompt = (1...30).map { "line \($0)\r\n" }.joined() + "$ typed"

    @Test func aClearRemovesTheHistoryAndTheRowsAboveTheCursor() throws {
        let session = try screen(Self.thirtyLinesAndAPrompt)
        let column = session.cursor.column

        let clear = try #require(session.clearSequences())
        session.write(clear.output)

        #expect(clear.keys.isEmpty)
        #expect(session.scrollbackRows == 0)
        #expect(session.plainText() == "$ typed")
        #expect(session.cursor == ScreenPosition(column: column, row: 0))
    }

    @Test func aClearKeepsTheRowsBelowTheCursor() throws {
        let session = try screen((1...30).map { "line \($0)\r\n" }.joined() + "$ typed\r\nbelow the cursor\(escape)[A")

        session.write(try #require(session.clearSequences()).output)

        #expect(session.scrollbackRows == 0)
        #expect(session.plainText() == "$ typed\nbelow the cursor")
        #expect(session.cursor.row == 0)
    }

    @Test func aClearWithTheCursorOnTheFirstRowErasesOnlyTheHistory() throws {
        let session = try screen("\(escape)[H$ typed")

        let clear = try #require(session.clearSequences())

        #expect(clear == ScreenClear(output: Array("\(escape)[3J".utf8), keys: []))
    }

    @Test func aTerminalThatReadsTheBytesOfAClearShowsTheSameAsTheCopy() throws {
        let session = try screen(Self.thirtyLinesAndAPrompt)
        let client = try clientTerminal(after: session.redraw())

        let clear = try #require(session.clearSequences())
        session.write(clear.output)
        client.write(clear.output)

        #expect(client.scrollbackRows == 0)
        #expect(client.styledText() == session.styledText())
        #expect(client.cursor == session.cursor)
    }

    @Test func aRedrawAfterAClearHasNoOlderOutput() throws {
        let session = try screen(Self.thirtyLinesAndAPrompt)
        session.write(try #require(session.clearSequences()).output)

        let client = try clientTerminal(after: session.redraw())

        #expect(client.scrollbackRows == 0)
        #expect(client.plainText() == "$ typed")
    }

    // A window that is too far behind gets no bytes of a clear. It gets a fresh screen later.
    @Test func aClientThatMissedAClearLosesItsHistoryWithItsFreshScreen() throws {
        let session = try screen(Self.thirtyLinesAndAPrompt)
        let client = try clientTerminal(after: session.redraw())
        session.write(try #require(session.clearSequences()).output)

        client.write(session.resynchronize(erasesTheHistory: true))

        #expect(client.scrollbackRows == 0)
        #expect(client.plainText() == "$ typed")
        #expect(client.cursor == session.cursor)
    }

    @Test func aFreshScreenWithoutAClearKeepsTheHistoryOfTheClient() throws {
        let session = try screen(Self.thirtyLinesAndAPrompt)
        let client = try clientTerminal(after: session.redraw())
        let rows = client.scrollbackRows

        client.write(session.resynchronize())

        #expect(rows > 0)
        #expect(client.scrollbackRows >= rows)
    }

    @Test func aClearDoesNothingOnTheAlternateScreen() throws {
        let session = try screen((1...30).map { "line \($0)\r\n" }.joined() + "\(escape)[?1049hprogram")

        #expect(session.clearSequences() == nil)
    }

    // A shell with prompt marks (OSC 133) draws its prompt again after a form feed, as it does
    // for Ctrl+L.
    @Test func aClearAtAMarkedPromptErasesTheWindowAndAsksTheShellForItsPrompt() throws {
        let session = try screen((1...30).map { "line \($0)\r\n" }.joined() + "\(escape)]133;A\(escape)\\info\r\n$ \(escape)]133;B\(escape)\\typed")

        let clear = try #require(session.clearSequences())
        session.write(clear.output)

        #expect(clear.keys == [0x0C])
        #expect(session.scrollbackRows == 0)
        #expect(session.plainText() == "")
    }

    // A window that opens later gets the screen as text. It does not get the marks of the prompt.
    @Test func aTerminalWithoutTheMarksShowsTheSameAsTheCopyAfterAClearAtAMarkedPrompt() throws {
        let session = try screen((1...30).map { "line \($0)\r\n" }.joined() + "\(escape)]133;A\(escape)\\info\r\n$ \(escape)]133;B\(escape)\\typed")
        let client = try clientTerminal(after: session.redraw())

        let clear = try #require(session.clearSequences())
        session.write(clear.output)
        client.write(clear.output)

        #expect(!client.cursorIsAtPrompt)
        #expect(client.scrollbackRows == 0)
        #expect(client.plainText() == "")
        #expect(client.cursor == session.cursor)
        #expect(session.cursor == ScreenPosition(column: 0, row: 0))
    }

    @Test func theOutputOfACommandAfterAMarkedPromptIsNotAtThePrompt() throws {
        let session = try screen("\(escape)]133;A\(escape)\\$ \(escape)]133;B\(escape)\\make\r\n\(escape)]133;C\(escape)\\line 1\r\nline 2")

        let clear = try #require(session.clearSequences())
        session.write(clear.output)

        #expect(clear.keys.isEmpty)
        #expect(session.plainText() == "line 2")
    }

    // The shell answers a form feed with a move to the first row, an erase of the window and
    // its prompt. The library moves a window with a marked prompt into the history at that erase.
    @Test func theHistoryStaysEmptyWhenTheShellDrawsItsPromptAgainAfterAClear() throws {
        let session = try screen((1...30).map { "line \($0)\r\n" }.joined() + "\(escape)]133;A\(escape)\\$ \(escape)]133;B\(escape)\\")
        session.write(try #require(session.clearSequences()).output)

        session.write(Array("\(escape)[H\(escape)[2J\(escape)]133;A\(escape)\\$ \(escape)]133;B\(escape)\\".utf8))

        #expect(session.scrollbackRows == 0)
        #expect(session.plainText() == "$")
    }
}
