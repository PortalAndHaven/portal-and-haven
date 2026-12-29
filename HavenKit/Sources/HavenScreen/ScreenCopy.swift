import Foundation
import GhosttyVt
import HavenCore

package enum ScreenCopyError: Error, Equatable {
    case cannotCreate(Int32)
}

package struct ScreenPosition: Equatable, Sendable {
    package var column: Int
    package var row: Int
}

// A message of the program for its terminal that is no text for the screen. It tells what the
// program does without a read of the screen.
package enum TerminalSignal: Equatable, Sendable {
    // The program shows or removes a progress mark (OSC 9;4).
    case progress(isShown: Bool)
    // The program asks its terminal for a notification with this text (OSC 9 and OSC 777).
    case notification(String)
    case bell
    // The program tells what it does (OSC 7501).
    case programStatus(ProgramStatus)
    // A shell that marks its prompt starts a new one (OSC 133). The program before it is gone.
    case prompt
}

// What a program tells with OSC 7501. A program can keep more than one record, each with its own
// id. The main record has an empty id. A "/" in an id makes a record a part of another record.
package struct ProgramStatus: Equatable, Sendable {
    package enum State: Equatable, Sendable {
        case idle
        case working
        case done
        case blocked(Need?)
        case error
        // The record and each part of it go away. With an empty id, all records go away.
        case clear
    }

    package enum Need: Equatable, Sendable {
        case permission
        case question
        case login
    }

    package var id: String
    package var state: State
    // A name for the record, such as the title of the conversation. Empty when the program sent none.
    package var title: String
    // A text for the user. Empty when the program sent none.
    package var message: String

    package init(id: String = "", state: State, title: String = "", message: String = "") {
        self.id = id
        self.state = state
        self.title = title
        self.message = message
    }
}

// What the clear key of a terminal app does to a session, as bytes. The bytes of `output` are for
// each terminal that shows the session, the copy included. The bytes of `keys` are for the program.
package struct ScreenClear: Equatable, Sendable {
    package var output: [UInt8]
    package var keys: [UInt8]

    package init(output: [UInt8], keys: [UInt8]) {
        self.output = output
        self.keys = keys
    }
}

// The copy of the screen of one session. It reads the same bytes as the clients, so it can write
// the screen again for a client that connects.
package final class ScreenCopy {
    // The same default as the scrollback limit of Ghostty.
    package static let defaultScrollbackBytes = 10_000_000

    private static let continuationBytes = 4096
    // A program can send signals without an end. So the signals that nobody took yet have a limit.
    // A program can have 256 records of its status, and it can send them all at one moment.
    private static let mostPendingSignals = 256

    private let terminal: GhosttyTerminal
    private static let startOfAReplyAboutTheStatus = Array("\u{1B}]7501;".utf8)
    private var pendingReplies: [UInt8] = []
    private var pendingRepliesAboutTheStatus: [UInt8] = []
    private var pendingSignals: [TerminalSignal] = []

    package private(set) var columns: UInt16
    package private(set) var rows: UInt16
    package private(set) var cellWidth: UInt16 = 0
    package private(set) var cellHeight: UInt16 = 0

    // What the copy answers to "which terminal are you?" (XTVERSION). Nil gives the answer of the library.
    package var terminalVersion: String?

    package init(columns: UInt16, rows: UInt16, scrollbackBytes: Int = ScreenCopy.defaultScrollbackBytes) throws {
        var created: GhosttyTerminal?
        let result = ghostty_terminal_new(nil, &created, columns, rows)
        guard result == GHOSTTY_SUCCESS, let created else {
            throw ScreenCopyError.cannotCreate(result.rawValue)
        }

        terminal = created
        self.columns = columns
        self.rows = rows

        var scrollback = scrollbackBytes
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &scrollback)

        var continuation = Self.continuationBytes
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_CONTINUATION_MAX_BYTES, &continuation)

        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_USERDATA, Unmanaged.passUnretained(self).toOpaque())
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_WRITE_PTY, unsafeBitCast(Self.collectReply, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_XTVERSION, unsafeBitCast(Self.reportVersion, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_DEVICE_ATTRIBUTES, unsafeBitCast(Self.reportDeviceAttributes, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SIZE, unsafeBitCast(Self.reportSize, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_BELL, unsafeBitCast(Self.collectBell, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_DESKTOP_NOTIFICATION, unsafeBitCast(Self.collectNotification, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_PROGRESS_REPORT, unsafeBitCast(Self.collectProgress, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_PROGRAM_STATUS, unsafeBitCast(Self.collectProgramStatus, to: UnsafeRawPointer.self))
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SEMANTIC_PROMPT, unsafeBitCast(Self.collectPrompt, to: UnsafeRawPointer.self))

        markDefaultCursorShape()
    }

    deinit {
        ghostty_terminal_free(terminal)
    }

    // MARK: - Output of the program

    package func write(_ bytes: UnsafeRawBufferPointer) {
        guard let base = bytes.bindMemory(to: UInt8.self).baseAddress else {
            return
        }
        ghostty_terminal_vt_write(terminal, base, bytes.count)
    }

    package func write(_ bytes: [UInt8]) {
        bytes.withUnsafeBytes { write($0) }
    }

    // The answers of the copy to questions of the program, since the last call. The terminal of a
    // window answers the same questions.
    package func takeReplies() -> [UInt8] {
        defer { pendingReplies.removeAll(keepingCapacity: true) }
        return pendingReplies
    }

    // The answers to "do you know the program status?" (OSC 7501), since the last call. Only the
    // keeper gives this answer, because the keeper reads the status. The terminal of Portal does not
    // answer this question, and a program such as Grok Build then tells no status.
    package func takeRepliesAboutTheStatus() -> [UInt8] {
        defer { pendingRepliesAboutTheStatus.removeAll(keepingCapacity: true) }
        return pendingRepliesAboutTheStatus
    }

    package static func isAReplyAboutTheStatus(_ bytes: some Sequence<UInt8>) -> Bool {
        bytes.starts(with: startOfAReplyAboutTheStatus)
    }

    // The signals of the program since the last call, in the order of their arrival.
    package func takeSignals() -> [TerminalSignal] {
        defer { pendingSignals.removeAll(keepingCapacity: true) }
        return pendingSignals
    }

    // The newest signals stay, because the last one tells what the program does now.
    private func collect(_ signal: TerminalSignal) {
        // The same signal again says nothing new. Without this, many bells push out the progress
        // signal that tells if they count.
        if signal == pendingSignals.last {
            return
        }
        if pendingSignals.count >= Self.mostPendingSignals {
            pendingSignals.removeFirst()
        }
        pendingSignals.append(signal)
    }

    package func resize(columns: UInt16, rows: UInt16, cellWidth: UInt16, cellHeight: UInt16) {
        guard columns > 0, rows > 0 else {
            return
        }
        ghostty_terminal_resize(terminal, columns, rows, UInt32(cellWidth), UInt32(cellHeight))
        self.columns = columns
        self.rows = rows
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
    }

    // MARK: - State

    // True when the output is between two sequences. Only then can other bytes go into the stream.
    package var isAtGround: Bool {
        var ground = true
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_VT_GROUND, &ground)
        return ground
    }

    // The bytes of a sequence that the program did not finish yet. Nil when the library cannot give them.
    package func unfinishedSequence() -> [UInt8]? {
        var pointer: UnsafeMutablePointer<UInt8>?
        var length = 0
        guard ghostty_terminal_continuation_alloc(terminal, nil, &pointer, &length) == GHOSTTY_SUCCESS else {
            return nil
        }
        defer { ghostty_free(nil, pointer, length) }
        guard let pointer else {
            return []
        }
        return Array(UnsafeBufferPointer(start: pointer, count: length))
    }

    package func isModeSet(_ mode: TerminalMode) -> Bool {
        var config = GhosttyTerminalModeConfig(mode: mode.packed, value: false)
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_MODE, &config)
        return config.value
    }

    package var isAlternateScreen: Bool {
        var screen = GHOSTTY_TERMINAL_SCREEN_PRIMARY
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &screen)
        return screen == GHOSTTY_TERMINAL_SCREEN_ALTERNATE
    }

    package var cursor: ScreenPosition {
        var column: UInt16 = 0
        var row: UInt16 = 0
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_X, &column)
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &row)
        return ScreenPosition(column: Int(column), row: Int(row))
    }

    package var scrollbackRows: Int {
        var count = 0
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_SCROLLBACK_ROWS, &count)
        return count
    }

    // True at the prompt of a shell that marks its prompt (OSC 133). False for a shell without
    // such marks, and while a command writes its output.
    package var cursorIsAtPrompt: Bool {
        var atPrompt = false
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_AT_PROMPT, &atPrompt)
        return atPrompt
    }

    package var kittyKeyboardFlags: UInt8 {
        var flags: UInt8 = 0
        ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_KITTY_KEYBOARD_FLAGS, &flags)
        return flags
    }

    package var title: String? {
        string(GHOSTTY_TERMINAL_DATA_TITLE)
    }

    package var workingDirectory: String? {
        string(GHOSTTY_TERMINAL_DATA_PWD)
    }

    // MARK: - Redraw

    // The sequences that draw the current screen again in the terminal of a client. The client
    // must have an empty window with the cursor in the top left corner.
    package func redraw(includeScrollback: Bool = true, includeTitle: Bool = true) -> [UInt8] {
        withoutSynchronizedOutput {
            var output: [UInt8] = []

            if includeScrollback, !isAlternateScreen, scrollbackRows > 0 {
                output += scrollbackPart()
            }
            output += visiblePart()
            if includeTitle {
                output += titlePart()
            }
            output += cursorShapePart()

            return output
        }
    }

    // The sequences that put the terminal of a client back in its normal state, for a client that
    // leaves. Only the alternate screen depends on the session. A terminal ignores the rest when
    // the mode is already off.
    package func leaveSequence() -> [UInt8] {
        var sequence = ""
        if isAlternateScreen {
            sequence += TerminalReset.leaveAlternateScreen
        }
        sequence += TerminalReset.modes
        return Array(sequence.utf8)
    }

    // For a client that missed output: back to the normal state, an empty window and the screen again.
    // The client can be on another screen than the session by now, so it always leaves the alternate
    // screen first. The scrollback is not sent again, because the client already has the older part of it.
    //
    // A client that missed a clear of the output has output in its history that the session does
    // not have anymore. So that client erases its history too.
    package func resynchronize(erasesTheHistory: Bool = false, includeTitle: Bool = true) -> [UInt8] {
        let history = erasesTheHistory ? Self.eraseHistory : ""
        return Array((TerminalReset.fromAnyScreen + TerminalReset.emptyWindow + history).utf8) + redraw(includeScrollback: false, includeTitle: includeTitle)
    }

    private static let eraseHistory = "\u{1B}[3J"
    // The key Ctrl+L.
    private static let formFeed: UInt8 = 0x0C

    // MARK: - Clear

    // The clear of the output of the session, with the rules of the clear key of the Ghostty app.
    // The caller writes `output` to this copy and to each terminal that shows the session. They
    // all read the same bytes, so they all show the same after it.
    //
    // Nil on the alternate screen. A program draws that screen itself, and a clear by the
    // terminal would break what the program knows about its screen.
    package func clearSequences() -> ScreenClear? {
        guard !isAlternateScreen else {
            return nil
        }
        // A shell that marks its prompt draws the prompt again after a form feed, as it does for
        // Ctrl+L. At a marked prompt the library moves the window into the history when the
        // window is erased. So the erase of the history comes last. A window that opened later
        // does not know the marks: its terminal erases the window in place. The cursor goes to
        // the first row before the erase, so the two kinds of terminal end in the same state.
        if cursorIsAtPrompt {
            return ScreenClear(output: Array(("\u{1B}[H\u{1B}[2J" + Self.eraseHistory).utf8), keys: [Self.formFeed])
        }
        // Without such marks nobody knows if a shell waits, so the row of the cursor and the
        // rows below it stay. The rows above the cursor move out of the window, and then the
        // history goes.
        let rowsAboveTheCursor = cursor.row
        let moveUp = rowsAboveTheCursor > 0 ? "\u{1B}[\(rowsAboveTheCursor)S\u{1B}[\(rowsAboveTheCursor)A" : ""
        return ScreenClear(output: Array((moveUp + Self.eraseHistory).utf8), keys: [])
    }

    // The text of the scrollback and the window.
    package func plainText() -> String {
        String(decoding: format(.plain, extras: FormatterExtras.none, selection: nil, unwrap: false), as: UTF8.self)
    }

    // The window as terminal sequences: the text with its colors, its styles and its links.
    // Two terminals that show the same window give the same value.
    package func styledText() -> String {
        String(decoding: format(.vt, extras: FormatterExtras.none, selection: visibleSelection(), unwrap: false), as: UTF8.self)
    }

    func giveTheModes(to encoder: GhosttyKeyEncoder) {
        ghostty_key_encoder_set_from_terminal(encoder, terminal)
    }

    // The last lines of the text, without the empty lines at the end. A line that the window wraps
    // is one line. `hasEarlierLines` is true when the text has more lines before these.
    package func lastLines(_ count: Int) -> (text: String, hasEarlierLines: Bool) {
        // A wait for a command asks for no lines, some times each second. The history can be large.
        guard count > 0 else {
            return ("", false)
        }
        let bytes = format(.plain, extras: FormatterExtras.none, selection: nil, unwrap: true)
        let newLine = UInt8(ascii: "\n")
        let blanks: Set<UInt8> = [newLine, UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\r")]
        guard let lastCharacter = bytes.lastIndex(where: { !blanks.contains($0) }) else {
            return ("", false)
        }

        var start = 0
        var linesLeft = count
        for index in stride(from: lastCharacter, through: 0, by: -1) where bytes[index] == newLine {
            linesLeft -= 1
            if linesLeft == 0 {
                start = index + 1
                break
            }
        }
        return (String(decoding: bytes[start...lastCharacter], as: UTF8.self), start > 0)
    }

    package func visibleText() -> String {
        guard let selection = visibleSelection() else {
            return plainText()
        }
        return String(decoding: format(.plain, extras: FormatterExtras.none, selection: selection, unwrap: false), as: UTF8.self)
    }

    // The scrollback as text with styles. The empty lines after it push the last rows out of the
    // window of the client and into its own scrollback. Then the visible part starts on an empty window.
    //
    // A long line can start in the scrollback and end in the window. The client must get such a
    // line in one piece. If it gets two pieces, they stay apart when the client gets another width.
    private func scrollbackPart() -> [UInt8] {
        let allRows = scrollbackRows
        let rowsOfTheLineThatReachesTheWindow = wrappedRows(before: allRows, limit: allRows)
        let rowsOfCompleteLines = allRows - rowsOfTheLineThatReachesTheWindow

        var output: [UInt8] = []
        if rowsOfCompleteLines > 0 {
            output += completeLinesPart(rows: rowsOfCompleteLines)
        }
        if rowsOfTheLineThatReachesTheWindow > 0 {
            output += lineThatReachesTheWindowPart(firstRow: rowsOfCompleteLines, scrollbackRows: rowsOfTheLineThatReachesTheWindow)
        }
        return output
    }

    private func completeLinesPart(rows count: Int) -> [UInt8] {
        guard
            let start = gridReference(tag: GHOSTTY_POINT_TAG_SCREEN, column: 0, row: 0),
            let end = gridReference(tag: GHOSTTY_POINT_TAG_HISTORY, column: columns - 1, row: UInt32(count - 1))
        else {
            return []
        }

        var output = format(.vt, extras: FormatterExtras.none, selection: GhosttySelection(start: start, end: end, rectangle: false), unwrap: true)
        output += Array(repeating: Array("\r\n".utf8), count: Int(rows)).joined()
        output += Array("\u{1B}[2J\u{1B}[H\u{1B}[0m".utf8)
        return output
    }

    // Writes the whole line in the empty window of the client, so the terminal of the client wraps
    // it by itself. Then the rows that belong to the scrollback move out of the window. The rows
    // of the line that stay are the first rows of the visible part, which draws them again.
    private func lineThatReachesTheWindowPart(firstRow: Int, scrollbackRows count: Int) -> [UInt8] {
        let windowRows = Int(rows)
        let rowsInTheWindow = min(windowRows, 1 + wrappedRows(from: 0, limit: windowRows))

        guard
            let start = gridReference(tag: GHOSTTY_POINT_TAG_HISTORY, column: 0, row: UInt32(firstRow)),
            let end = gridReference(tag: GHOSTTY_POINT_TAG_ACTIVE, column: columns - 1, row: UInt32(rowsInTheWindow - 1))
        else {
            return []
        }

        let rowsThatLeftTheWindow = max(0, count + rowsInTheWindow - windowRows)
        var output = format(.vt, extras: FormatterExtras.none, selection: GhosttySelection(start: start, end: end, rectangle: false), unwrap: true)
        output += Array("\u{1B}[\(windowRows);1H".utf8)
        output += Array(repeating: UInt8(ascii: "\n"), count: count - rowsThatLeftTheWindow)
        output += Array("\u{1B}[H\u{1B}[0m".utf8)
        return output
    }

    // How many rows of the scrollback, directly before the given row, continue on their next row.
    private func wrappedRows(before row: Int, limit: Int) -> Int {
        var count = 0
        while count < limit, continuesOnTheNextRow(tag: GHOSTTY_POINT_TAG_HISTORY, row: row - 1 - count) {
            count += 1
        }
        return count
    }

    // How many rows of the window, from the given row, continue on their next row.
    private func wrappedRows(from row: Int, limit: Int) -> Int {
        var count = 0
        while count < limit, continuesOnTheNextRow(tag: GHOSTTY_POINT_TAG_ACTIVE, row: row + count) {
            count += 1
        }
        return count
    }

    private func continuesOnTheNextRow(tag: GhosttyPointTag, row: Int) -> Bool {
        guard row >= 0, var reference = gridReference(tag: tag, column: 0, row: UInt32(row)) else {
            return false
        }
        var gridRow: GhosttyRow = 0
        guard ghostty_grid_ref_row(&reference, &gridRow) == GHOSTTY_SUCCESS else {
            return false
        }
        var wraps = false
        ghostty_row_get(gridRow, GHOSTTY_ROW_DATA_WRAP, &wraps)
        return wraps
    }

    private func visiblePart() -> [UInt8] {
        format(.vt, extras: FormatterExtras.forVisiblePart, selection: visibleSelection(), unwrap: true)
    }

    private func visibleSelection() -> GhosttySelection? {
        guard
            let start = gridReference(tag: GHOSTTY_POINT_TAG_ACTIVE, column: 0, row: 0),
            let end = gridReference(tag: GHOSTTY_POINT_TAG_ACTIVE, column: columns - 1, row: UInt32(rows - 1))
        else {
            return nil
        }
        return GhosttySelection(start: start, end: end, rectangle: false)
    }

    private func titlePart() -> [UInt8] {
        guard let title, !title.isEmpty else {
            return []
        }
        return Array("\u{1B}]2;\(title)\u{07}".utf8)
    }

    // The library does not tell if a program chose the shape of the cursor. So the default shape
    // of the copy is the hollow block, a shape that no program can choose. While the copy has
    // that shape, the client keeps the cursor of its own settings.
    private func markDefaultCursorShape() {
        var hollow = GHOSTTY_CURSOR_STYLE_BLOCK_HOLLOW
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_DEFAULT_CURSOR_STYLE, &hollow)
        write(Array(Self.defaultCursorShape.utf8))
    }

    // The formatter of the library leaves out the shape of the cursor.
    private func cursorShapePart() -> [UInt8] {
        var created: GhosttyRenderState?
        guard ghostty_render_state_new(nil, &created) == GHOSTTY_SUCCESS, let state = created else {
            return []
        }
        defer { ghostty_render_state_free(state) }

        var shape = GHOSTTY_CURSOR_STYLE_BLOCK_HOLLOW
        guard
            ghostty_render_state_update(state, terminal) == GHOSTTY_SUCCESS,
            ghostty_render_state_get(state, GHOSTTY_RENDER_STATE_DATA_CURSOR_VISUAL_STYLE, &shape) == GHOSTTY_SUCCESS
        else {
            return []
        }

        let blinks = isModeSet(.cursorBlinking)
        let number: Int
        switch shape {
        case GHOSTTY_CURSOR_STYLE_BLOCK: number = blinks ? 1 : 2
        case GHOSTTY_CURSOR_STYLE_UNDERLINE: number = blinks ? 3 : 4
        case GHOSTTY_CURSOR_STYLE_BAR: number = blinks ? 5 : 6
        default: return Array(Self.defaultCursorShape.utf8)
        }
        return Array("\u{1B}[\(number) q".utf8)
    }

    private static let defaultCursorShape = "\u{1B}[0 q"

    // A client that gets "synchronized output on" in a redraw can stop its updates until a timeout.
    // The program sends the mode again with its next frame, so the redraw leaves it out.
    private func withoutSynchronizedOutput<Result>(_ body: () -> Result) -> Result {
        let wasSet = isModeSet(.synchronizedOutput)
        if wasSet {
            setMode(.synchronizedOutput, false)
        }
        defer {
            if wasSet {
                setMode(.synchronizedOutput, true)
            }
        }
        return body()
    }

    private func setMode(_ mode: TerminalMode, _ value: Bool) {
        var config = GhosttyTerminalModeConfig(mode: mode.packed, value: value)
        ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_MODE, &config)
    }

    private func format(_ format: OutputFormat, extras: UInt32, selection: GhosttySelection?, unwrap: Bool) -> [UInt8] {
        var created: GhosttyFormatter?
        guard ghostty_formatter_terminal_new(nil, &created, terminal) == GHOSTTY_SUCCESS, let formatter = created else {
            return []
        }
        defer { ghostty_formatter_free(formatter) }

        var emit = format.value
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EMIT, &emit)
        var unwrapLines = unwrap
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_UNWRAP, &unwrapLines)
        var trim = format == .plain
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_TRIM, &trim)
        var extraState = extras
        ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EXTRAS, &extraState)
        if var selection {
            ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_SELECTION, &selection)
        }

        var pointer: UnsafeMutablePointer<UInt8>?
        var length = 0
        guard ghostty_formatter_format_alloc(formatter, nil, &pointer, &length) == GHOSTTY_SUCCESS else {
            return []
        }
        defer { ghostty_free(nil, pointer, length) }
        guard let pointer else {
            return []
        }
        return Array(UnsafeBufferPointer(start: pointer, count: length))
    }

    private func gridReference(tag: GhosttyPointTag, column: UInt16, row: UInt32) -> GhosttyGridRef? {
        var point = GhosttyPoint()
        point.tag = tag
        point.value.coordinate = GhosttyPointCoordinate(x: column, y: row)

        var reference = GhosttyGridRef()
        guard ghostty_terminal_grid_ref(terminal, point, &reference) == GHOSTTY_SUCCESS else {
            return nil
        }
        return reference
    }

    private func string(_ data: GhosttyTerminalData) -> String? {
        var value = GhosttyString()
        guard ghostty_terminal_get(terminal, data, &value) == GHOSTTY_SUCCESS, let pointer = value.ptr, value.len > 0 else {
            return nil
        }
        return String(decoding: UnsafeBufferPointer(start: pointer, count: value.len), as: UTF8.self)
    }

    // MARK: - Callbacks of the library

    private static let collectReply: @convention(c) (GhosttyTerminal?, UnsafeMutableRawPointer?, UnsafePointer<UInt8>?, Int) -> Void = { _, userdata, data, length in
        guard let userdata, let data, length > 0 else {
            return
        }
        let screen = Unmanaged<ScreenCopy>.fromOpaque(userdata).takeUnretainedValue()
        let reply = UnsafeBufferPointer(start: data, count: length)
        guard !isAReplyAboutTheStatus(reply) else {
            screen.pendingRepliesAboutTheStatus.append(contentsOf: reply)
            return
        }
        screen.pendingReplies.append(contentsOf: reply)
    }

    private static let collectBell: @convention(c) (GhosttyTerminal?, UnsafeMutableRawPointer?) -> Void = { _, userdata in
        guard let userdata else {
            return
        }
        Unmanaged<ScreenCopy>.fromOpaque(userdata).takeUnretainedValue().collect(.bell)
    }

    // The text is the body of the notification. A notification without a body has only a title.
    private static let collectNotification: @convention(c) (GhosttyTerminal?, UnsafeMutableRawPointer?, UnsafePointer<GhosttyTerminalDesktopNotification>?) -> Void = { _, userdata, notification in
        guard let userdata, let notification else {
            return
        }
        let body = text(notification.pointee.body)
        let screen = Unmanaged<ScreenCopy>.fromOpaque(userdata).takeUnretainedValue()
        screen.collect(.notification(body.isEmpty ? text(notification.pointee.title) : body))
    }

    // A program shows its progress in more than one way: with a number, without one, as an error
    // or as paused. Each one means that the program has work that is not done.
    private static let collectProgress: @convention(c) (GhosttyTerminal?, UnsafeMutableRawPointer?, UnsafePointer<GhosttyTerminalProgressReport>?) -> Void = { _, userdata, report in
        guard let userdata, let report else {
            return
        }
        let screen = Unmanaged<ScreenCopy>.fromOpaque(userdata).takeUnretainedValue()
        screen.collect(.progress(isShown: report.pointee.state != GHOSTTY_TERMINAL_PROGRESS_STATE_REMOVE))
    }

    // A later version of the library can have a state or a need that Haven does not know yet.
    private static let collectProgramStatus: @convention(c) (GhosttyTerminal?, UnsafeMutableRawPointer?, UnsafePointer<GhosttyTerminalProgramStatus>?) -> Void = { _, userdata, report in
        guard let userdata, let report = report?.pointee else {
            return
        }
        let need: ProgramStatus.Need? = switch report.kind {
        case GHOSTTY_PROGRAM_STATUS_KIND_PERMISSION: .permission
        case GHOSTTY_PROGRAM_STATUS_KIND_QUESTION: .question
        case GHOSTTY_PROGRAM_STATUS_KIND_AUTH: .login
        default: nil
        }
        let state: ProgramStatus.State? = switch report.state {
        case GHOSTTY_PROGRAM_STATUS_STATE_IDLE: .idle
        case GHOSTTY_PROGRAM_STATUS_STATE_WORKING: .working
        case GHOSTTY_PROGRAM_STATUS_STATE_DONE: .done
        case GHOSTTY_PROGRAM_STATUS_STATE_BLOCKED: .blocked(need)
        case GHOSTTY_PROGRAM_STATUS_STATE_ERROR: .error
        case GHOSTTY_PROGRAM_STATUS_STATE_CLEAR: .clear
        default: nil
        }
        guard let state else {
            return
        }
        let screen = Unmanaged<ScreenCopy>.fromOpaque(userdata).takeUnretainedValue()
        screen.collect(.programStatus(ProgramStatus(id: text(report.id), state: state, title: text(report.title), message: text(report.message))))
    }

    // A shell also marks the prompt at the right side of the line and the one of an extra line.
    private static let collectPrompt: @convention(c) (GhosttyTerminal?, UnsafeMutableRawPointer?, UnsafePointer<GhosttyTerminalSemanticPrompt>?) -> Void = { _, userdata, event in
        guard
            let userdata,
            let event = event?.pointee,
            event.kind == GHOSTTY_SEMANTIC_PROMPT_PROMPT_START,
            event.prompt_kind == GHOSTTY_SEMANTIC_PROMPT_PROMPT_PRIMARY
        else {
            return
        }
        Unmanaged<ScreenCopy>.fromOpaque(userdata).takeUnretainedValue().collect(.prompt)
    }

    // The library owns the bytes only during the callback. It gives no notification of more than
    // about 2000 bytes. So the text needs no limit here.
    private static func text(_ string: GhosttyString) -> String {
        guard let pointer = string.ptr, string.len > 0 else {
            return ""
        }
        return String(decoding: UnsafeBufferPointer(start: pointer, count: string.len), as: UTF8.self)
    }

    // The library reads the string before the next call, so the bytes must stay alive until then.
    private var versionBytes: [UInt8] = []

    private static let reportVersion: @convention(c) (GhosttyTerminal?, UnsafeMutableRawPointer?) -> GhosttyString = { _, userdata in
        guard let userdata else {
            return GhosttyString(ptr: nil, len: 0)
        }
        let screen = Unmanaged<ScreenCopy>.fromOpaque(userdata).takeUnretainedValue()
        screen.versionBytes = Array((screen.terminalVersion ?? "libghostty").utf8)
        return screen.versionBytes.withUnsafeBufferPointer { GhosttyString(ptr: $0.baseAddress, len: $0.count) }
    }

    // The same answers as the Ghostty app: a VT220 with color, and 1;10;0 for the second question.
    private static let reportDeviceAttributes: @convention(c) (GhosttyTerminal?, UnsafeMutableRawPointer?, UnsafeMutablePointer<GhosttyDeviceAttributes>?) -> Bool = { _, _, attributes in
        guard let attributes else {
            return false
        }
        attributes.pointee.primary.conformance_level = 62
        attributes.pointee.primary.features.0 = 22
        attributes.pointee.primary.num_features = 1
        attributes.pointee.secondary.device_type = 1
        attributes.pointee.secondary.firmware_version = 10
        attributes.pointee.secondary.rom_cartridge = 0
        attributes.pointee.tertiary.unit_id = 0
        return true
    }

    private static let reportSize: @convention(c) (GhosttyTerminal?, UnsafeMutableRawPointer?, UnsafeMutablePointer<GhosttySizeReportSize>?) -> Bool = { _, userdata, size in
        guard let userdata, let size else {
            return false
        }
        let screen = Unmanaged<ScreenCopy>.fromOpaque(userdata).takeUnretainedValue()
        size.pointee.rows = screen.rows
        size.pointee.columns = screen.columns
        size.pointee.cell_width = UInt32(screen.cellWidth)
        size.pointee.cell_height = UInt32(screen.cellHeight)
        return true
    }
}

package enum TerminalMode: Sendable {
    case focusEvents
    case synchronizedOutput
    case bracketedPaste
    case alternateScreen
    case cursorBlinking

    var packed: GhosttyMode {
        switch self {
        case .cursorBlinking: ghostty_mode_new(12, false)
        case .focusEvents: ghostty_mode_new(1004, false)
        case .synchronizedOutput: ghostty_mode_new(2026, false)
        case .bracketedPaste: ghostty_mode_new(2004, false)
        case .alternateScreen: ghostty_mode_new(1049, false)
        }
    }
}

private enum OutputFormat {
    case plain
    case vt

    var value: GhosttyFormatterFormat {
        switch self {
        case .plain: GHOSTTY_FORMATTER_FORMAT_PLAIN
        case .vt: GHOSTTY_FORMATTER_FORMAT_VT
        }
    }
}

// The bits of GhosttyFormatterExtras. Swift does not import the C macros for them.
private enum FormatterExtras {
    static let none: UInt32 = 0
    static let modes: UInt32 = 1 << 1
    static let scrollingRegion: UInt32 = 1 << 2
    static let keyboard: UInt32 = 1 << 5
    static let cursor: UInt32 = 1 << 6
    static let style: UInt32 = 1 << 7
    static let hyperlink: UInt32 = 1 << 8
    static let protection: UInt32 = 1 << 9
    static let kittyKeyboard: UInt32 = 1 << 10
    static let charsets: UInt32 = 1 << 11

    // Not the palette: the colors belong to the terminal of the client. Not the tab stops: zmx found
    // that their restore moves the cursor after it got its position.
    static let forVisiblePart = modes | scrollingRegion | keyboard | cursor | style | hyperlink | protection | kittyKeyboard | charsets
}
