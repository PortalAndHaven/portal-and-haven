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

        #expect(session.takeSignals() == [.progress(isShown: false)])
    }

    @Test func onlyTheNewestSignalsWaitWhenNobodyTakesThem() throws {
        let session = try screen(String(repeating: "\(escape)]9;note\u{07}", count: 200) + "\(escape)]9;4;3\u{07}")

        let signals = session.takeSignals()

        #expect(signals.count == 64)
        #expect(signals.first == .notification("note"))
        #expect(signals.last == .progress(isShown: true))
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
}
