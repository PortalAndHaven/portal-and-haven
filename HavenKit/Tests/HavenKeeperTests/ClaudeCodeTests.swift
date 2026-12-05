import Darwin
import Foundation
import Testing
@testable import HavenClient
@testable import HavenCore
@testable import HavenScreen
@testable import HavenWire

// These tests start the real Claude Code. They need a Mac where `claude` is installed and logged
// in, so they only run when HAVEN_TEST_CLAUDE is set:
//
//     HAVEN_TEST_CLAUDE=1 HAVEN_TEST_CLAUDE_FOLDER=<a folder that you trust> swift test --filter ClaudeCodeTests
//
// They type in the prompt and never send it, so they use no model.
//
// Each test runs for the two renderers of Claude Code: "0" is the classic renderer and "1" is the
// fullscreen renderer (the value of CLAUDE_CODE_NO_FLICKER).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["HAVEN_TEST_CLAUDE"] != nil), .serialized)
struct ClaudeCodeTests {
    private static let size = TerminalSize(columns: 100, rows: 30, cellWidth: 8, cellHeight: 17)
    private static let largerSize = TerminalSize(columns: 130, rows: 42, cellWidth: 8, cellHeight: 17)
    private static let smallerSize = TerminalSize(columns: 72, rows: 22, cellWidth: 8, cellHeight: 17)

    // The bytes that a terminal with the kitty keyboard protocol sends for Shift+Enter.
    private static let shiftEnter = "\u{1B}[13;2u"

    // Claude Code asks if it can trust a new folder. A test cannot answer that for the user, so
    // HAVEN_TEST_CLAUDE_FOLDER names a folder that the user trusted before.
    private static var projectFolder: String {
        ProcessInfo.processInfo.environment["HAVEN_TEST_CLAUDE_FOLDER"] ?? FileManager.default.currentDirectoryPath
    }

    private func startClaudeCode(renderer: String) throws -> TestSession {
        let own = ProcessInfo.processInfo.environment
        return try TestSession(
            command: ["claude"],
            size: Self.size,
            environment: [
                "HOME": own["HOME"] ?? NSHomeDirectory(),
                "PATH": own["PATH"] ?? "/usr/bin:/bin",
                "USER": own["USER"] ?? "",
                "LOGNAME": own["LOGNAME"] ?? "",
                "LANG": "en_US.UTF-8",
                "TERM": "xterm-ghostty",
                "TERM_PROGRAM": "ghostty",
                "TERM_PROGRAM_VERSION": "1.3.2",
                "COLORTERM": "truecolor",
                "CLAUDE_CODE_NO_FLICKER": renderer,
            ],
            workingDirectory: Self.projectFolder
        )
    }

    private func window(on session: TestSession, size: TerminalSize = ClaudeCodeTests.size) throws -> TestTerminal {
        let terminal = try TestTerminal(session, size: size)
        terminal.answersAsGhostty = true
        return terminal
    }

    // The prompt is on the screen. Before that, a key could answer a start dialog of Claude Code.
    private func waitForPrompt(_ terminal: TestTerminal) -> Bool {
        terminal.waitUntilQuiet(for: 3, seconds: 60) && terminal.screen.visibleText().contains("❯")
    }

    // Claude Code puts a no-break space after the prompt sign.
    private func promptText(_ terminal: TestTerminal) -> String {
        terminal.screen.visibleText().replacingOccurrences(of: "\u{A0}", with: " ")
    }

    // Claude Code changes its hints by itself, also while no window is open. The hints are in the
    // row above the prompt box and in the rows below it.
    private func screenWithoutTheHints(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let borders = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("─") }
        guard let top = borders.first, let bottom = borders.last, top > 0 else {
            return text
        }
        return (lines[..<(top - 1)] + lines[top...bottom]).joined(separator: "\n")
    }

    private func expectSameScreen(_ new: TestTerminal, as open: TestTerminal) {
        #expect(new.screen.visibleText() == open.screen.visibleText())
        #expect(new.screen.styledText() == open.screen.styledText())
        #expect(new.screen.plainText() == open.screen.plainText())
        #expect(new.screen.cursor == open.screen.cursor)
        #expect(new.screen.isAlternateScreen == open.screen.isAlternateScreen)
        #expect(new.screen.kittyKeyboardFlags == open.screen.kittyKeyboardFlags)
        #expect(new.screen.isModeSet(.bracketedPaste) == open.screen.isModeSet(.bracketedPaste))
        #expect(new.screen.isModeSet(.focusEvents) == open.screen.isModeSet(.focusEvents))
    }

    @Test(arguments: ["0", "1"])
    func claudeCodeUsesTheRendererThatWeAskFor(renderer: String) throws {
        let session = try startClaudeCode(renderer: renderer)
        defer { session.end() }

        let open = try window(on: session)

        #expect(waitForPrompt(open))
        #expect(open.screen.isAlternateScreen == (renderer == "1"))
        #expect(open.screen.kittyKeyboardFlags != 0)
    }

    @Test(arguments: ["0", "1"])
    func aNewWindowShowsTheSameScreenAsAWindowThatStayedOpen(renderer: String) throws {
        let session = try startClaudeCode(renderer: renderer)
        defer { session.end() }
        let open = try window(on: session)
        try #require(waitForPrompt(open))

        let new = try window(on: session)
        #expect(TestTerminal.waitUntilQuiet([open, new]))

        expectSameScreen(new, as: open)
    }

    @Test(arguments: ["0", "1"])
    func shiftEnterGivesANewLineInThePrompt(renderer: String) throws {
        let session = try startClaudeCode(renderer: renderer)
        defer { session.end() }
        let open = try window(on: session)
        try #require(waitForPrompt(open))

        try open.type("first line of the test")
        try open.type(Self.shiftEnter)
        try open.type("second line of the test")
        #expect(open.waitUntilQuiet())
        let new = try window(on: session)
        #expect(TestTerminal.waitUntilQuiet([open, new]))

        #expect(promptText(open).contains("❯ first line of the test\n  second line of the test"))
        expectSameScreen(new, as: open)
    }

    @Test(arguments: ["0", "1"])
    func aLargerAndASmallerWindowGiveTheSameScreenInANewWindow(renderer: String) throws {
        let session = try startClaudeCode(renderer: renderer)
        defer { session.end() }
        let open = try window(on: session)
        try #require(waitForPrompt(open))
        try open.type("text that stays in the prompt")
        #expect(open.waitUntilQuiet())

        for size in [Self.largerSize, Self.smallerSize] {
            try open.resize(to: size)
            #expect(open.waitUntilQuiet())
            let new = try window(on: session, size: size)
            #expect(TestTerminal.waitUntilQuiet([open, new]))

            #expect(promptText(open).contains("❯ text that stays in the prompt"))
            #expect(new.screen.visibleText() == open.screen.visibleText())
            #expect(new.screen.styledText() == open.screen.styledText())
            #expect(new.screen.cursor == open.screen.cursor)
            new.disappear()
        }
    }

    @Test(arguments: ["0", "1"])
    func aWindowThatComesBackAfterEachWindowClosedShowsTheSameScreen(renderer: String) throws {
        let session = try startClaudeCode(renderer: renderer)
        defer { session.end() }
        let open = try window(on: session)
        try #require(waitForPrompt(open))
        try open.type("text that stays in the prompt")
        #expect(open.waitUntilQuiet())
        let textBefore = open.screen.visibleText()

        open.disappear()
        usleep(1_500_000)
        let back = try window(on: session)
        #expect(back.waitUntilQuiet())

        #expect(screenWithoutTheHints(back.screen.visibleText()) == screenWithoutTheHints(textBefore))
        #expect(screenWithoutTheHints(textBefore).contains("text that stays in the prompt"))
        #expect(back.screen.isAlternateScreen == (renderer == "1"))
        #expect(back.screen.kittyKeyboardFlags == open.screen.kittyKeyboardFlags)
    }
}
