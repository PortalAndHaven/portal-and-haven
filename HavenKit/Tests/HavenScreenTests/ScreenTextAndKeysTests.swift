import Foundation
import Testing
@testable import HavenCore
@testable import HavenScreen

struct ScreenTextAndKeysTests {
    private func screen(_ output: String = "", columns: UInt16 = 20, rows: UInt16 = 5) throws -> ScreenCopy {
        let screen = try ScreenCopy(columns: columns, rows: rows)
        screen.write(Array(output.utf8))
        return screen
    }

    private func bytes(_ key: String, after output: String = "") throws -> String {
        let press = try #require(KeyPress(key))
        return String(decoding: try screen(output).bytes(for: press), as: UTF8.self)
    }

    @Test func theLastLinesLeaveOutTheEmptyEndOfTheWindow() throws {
        let screen = try screen("one\r\ntwo\r\n\r\nthree\r\n")

        #expect(screen.lastLines(10).text == "one\ntwo\n\nthree")
        #expect(!screen.lastLines(10).hasEarlierLines)
        #expect(!screen.lastLines(4).hasEarlierLines)
        #expect(screen.lastLines(2).text == "\nthree")
        #expect(screen.lastLines(2).hasEarlierLines)
        #expect(screen.lastLines(0).text == "")
    }

    @Test func theLastLinesReachIntoTheHistory() throws {
        let screen = try screen((1...100).map { "line \($0)\r\n" }.joined())

        #expect(screen.lastLines(30).text.split(separator: "\n").count == 30)
        #expect(screen.lastLines(30).text.hasPrefix("line 71\n"))
        #expect(screen.lastLines(30).text.hasSuffix("line 100"))
        #expect(screen.lastLines(200).text.hasPrefix("line 1\n"))
    }

    @Test func aLineThatTheWindowWrapsIsOneLine() throws {
        let long = String(repeating: "abcdefghij", count: 6)
        let screen = try screen("first\r\n\(long)\r\n")

        #expect(screen.lastLines(1).text == long)
    }

    @Test func anEmptyScreenHasNoText() throws {
        #expect(try screen().lastLines(10).text == "")
        #expect(try screen("\r\n  \r\n").lastLines(10).text == "")
    }

    @Test(arguments: [
        ("enter", "\r"),
        ("tab", "\t"),
        ("shift+tab", "\u{1B}[Z"),
        ("escape", "\u{1B}"),
        ("backspace", "\u{7F}"),
        ("space", " "),
        ("up", "\u{1B}[A"),
        ("down", "\u{1B}[B"),
        ("page-up", "\u{1B}[5~"),
        ("ctrl+c", "\u{03}"),
        ("Ctrl+C", "\u{03}"),
        ("option+b", "\u{1B}b"),
        ("1", "1"),
        ("y", "y"),
        ("Y", "Y"),
        ("shift+g", "G"),
        ("É", "É"),
        ("?", "?"),
        ("é", "é"),
    ])
    func aPlainProgramGetsTheOldFormOfAKey(key: String, expected: String) throws {
        #expect(try bytes(key) == expected)
    }

    @Test func aKeyFollowsTheModesOfTheProgram() throws {
        let applicationCursorKeys = "\u{1B}[?1h"
        let kittyKeyboard = "\u{1B}[>1u"

        #expect(try bytes("up", after: applicationCursorKeys) == "\u{1B}OA")
        #expect(try bytes("escape", after: kittyKeyboard) == "\u{1B}[27u")
        #expect(try bytes("ctrl+c", after: kittyKeyboard) == "\u{1B}[99;5u")
        #expect(try bytes("enter", after: kittyKeyboard) == "\r")
        #expect(try bytes("1", after: kittyKeyboard) == "1")
    }

    @Test func aTextGetsPasteMarksWhenTheProgramAskedForThem() throws {
        let text = Array("one\ntwo".utf8)

        #expect(try screen().bytes(forTyping: text) == Array("one\rtwo".utf8))
        #expect(try screen("\u{1B}[?2004h").bytes(forTyping: text) == Array("\u{1B}[200~one\rtwo\u{1B}[201~".utf8))
    }
}
