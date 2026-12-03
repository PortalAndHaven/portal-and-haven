// The sequences that put the terminal of a client back in its normal state.
package enum TerminalReset {
    // Each line turns one thing off that a program can turn on. A terminal ignores a line when
    // that thing is already off. The scroll region reset moves the cursor, so the cursor is saved
    // before it and restored after it.
    package static let modes = [
        "\u{1B}[?1000l\u{1B}[?1002l\u{1B}[?1003l\u{1B}[?1005l\u{1B}[?1006l\u{1B}[?1015l\u{1B}[?1016l",
        "\u{1B}[?1004l",
        "\u{1B}[?2004l",
        "\u{1B}[?2026l",
        "\u{1B}[?2048l",
        "\u{1B}[<99u",
        "\u{1B}[>4;0m",
        "\u{1B}[?1l\u{1B}>",
        "\u{1B}[?6l\u{1B}[?7h",
        "\u{1B}7\u{1B}[r\u{1B}8",
        "\u{1B}(B",
        "\u{1B}]8;;\u{1B}\\",
        "\u{1B}[0 q",
        "\u{1B}[0m",
        "\u{1B}[?25h",
    ].joined()

    // On the normal screen this sequence only moves the cursor to the position that the terminal saved last.
    package static let leaveAlternateScreen = "\u{1B}[?1049l"

    // For a terminal of which nobody knows the screen: it leaves the alternate screen in each case.
    package static let fromAnyScreen = leaveAlternateScreen + modes

    package static let emptyWindow = "\u{1B}[2J\u{1B}[H"

    // Moves the top lines of the window into the scrollback of the terminal. A new line on the last
    // row moves each line of the window one row up. The window is empty after it and the cursor
    // is in the top left corner.
    package static func moveLinesToScrollback(_ lines: Int, rows: UInt16) -> String {
        let count = min(max(lines, 0), Int(rows))
        return "\u{1B}[\(rows);1H" + String(repeating: "\n", count: count) + "\u{1B}[H\u{1B}[J"
    }

    package static func moveToLastRow(rows: UInt16) -> String {
        "\u{1B}[\(rows);1H"
    }
}
