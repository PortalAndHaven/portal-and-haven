import Foundation
import HavenCore
import HavenLink

package enum WireProtocol {
    package static let version: UInt16 = 1
}

package enum ClientKind: String, Codable, Sendable {
    // Shows the session and types in it.
    case terminal
    // Asks a question or gives a command, for example for `haven list`. It gets no output.
    case control
    // Follows the session, as the daemon does. It gets the data of the session after each change
    // and no output.
    case watcher
    // Shows the session to a different person, who can only look. It gets the present screen and the
    // output after it. The session ignores everything that it sends, and does not count it as a
    // window. Only the daemon opens such a connection.
    case viewer
}

// Portal gives this size when it starts a session. So it is public.
public struct TerminalSize: Codable, Equatable, Sendable {
    public var columns: UInt16
    public var rows: UInt16
    // The size of one cell in pixels. Zero means that the client does not know it.
    public var cellWidth: UInt16
    public var cellHeight: UInt16

    public init(columns: UInt16, rows: UInt16, cellWidth: UInt16 = 0, cellHeight: UInt16 = 0) {
        self.columns = columns
        self.rows = rows
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
    }

    package static let fallback = TerminalSize(columns: 80, rows: 24)

    // More than the largest screen can show with the smallest text. A keeper keeps each cell in memory.
    private static let largest = TerminalSize(columns: 4000, rows: 2000)

    package var isUsable: Bool {
        (1...Self.largest.columns).contains(columns) && (1...Self.largest.rows).contains(rows)
    }

    package var widthInPixels: UInt16 { UInt16(clamping: UInt32(columns) * UInt32(cellWidth)) }

    package var heightInPixels: UInt16 { UInt16(clamping: UInt32(rows) * UInt32(cellHeight)) }
}

package struct Hello: Codable, Equatable, Sendable {
    package var version: UInt16
    package var kind: ClientKind
    package var size: TerminalSize?
    // True for a window that can show a session at a size that is not its own. The keeper then
    // sends it `session size`. Nil from a client of before that message, which does not know it.
    package var followsTheSize: Bool?
    // True for a viewer that also gets the lines above the screen. Only Haven says hello for a viewer, so
    // the choice of the user decides. Nil counts as no.
    package var includesEarlierOutput: Bool?

    package init(kind: ClientKind, size: TerminalSize? = nil, followsTheSize: Bool? = nil, includesEarlierOutput: Bool? = nil, version: UInt16 = WireProtocol.version) {
        self.version = version
        self.kind = kind
        self.size = size
        self.followsTheSize = followsTheSize
        self.includesEarlierOutput = includesEarlierOutput
    }
}

// The size of the session, for a window that follows it. A session has one size, the size of the
// window that the user uses. Each other window shows the screen at that size.
public struct SessionSizeNote: Codable, Equatable, Sendable {
    public var size: TerminalSize
    // True for the window whose size the session has.
    public var isOfThisWindow: Bool

    public init(size: TerminalSize, isOfThisWindow: Bool) {
        self.size = size
        self.isOfThisWindow = isOfThisWindow
    }
}

package struct SessionInfo: Codable, Equatable, Sendable {
    package var id: SessionID
    package var name: String?
    package var command: [String]
    package var workingDirectory: String
    package var keeperProcess: Int32
    package var programProcess: Int32
    package var startedAt: Date
    package var size: TerminalSize
    package var terminalClients: Int
    package var title: String?
    // What the terminal signals of the program say that it does now. Nil when the program sent
    // no such signal, and from a keeper of before the signals. Only a watcher gets it. The text
    // can be a question of the program. `haven list` must not print that.
    package var activity: SessionActivity?
    // The text of the notification of the program. Only with `needsInput`.
    package var activityText: String?
    // The session next to which the haven tool started this session. Haven gives the session
    // its place from it. Nil for each other session and from a keeper of before this field.
    package var nextTo: SessionID?

    package init(
        id: SessionID,
        name: String?,
        command: [String],
        workingDirectory: String,
        keeperProcess: Int32,
        programProcess: Int32,
        startedAt: Date,
        size: TerminalSize,
        terminalClients: Int,
        title: String?,
        activity: SessionActivity? = nil,
        activityText: String? = nil,
        nextTo: SessionID? = nil
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.workingDirectory = workingDirectory
        self.keeperProcess = keeperProcess
        self.programProcess = programProcess
        self.startedAt = startedAt
        self.size = size
        self.terminalClients = terminalClients
        self.title = title
        self.activity = activity
        self.activityText = activityText
        self.nextTo = nextTo
    }
}

package struct Welcome: Codable, Equatable, Sendable {
    package var version: UInt16
    package var session: SessionInfo
    // True from a keeper that knows `clear screen`. Nil from a keeper of before that message. A
    // window sends that message only when this is true.
    package var clearsTheScreen: Bool?
    // True from a keeper that knows `text request` and `typing`. Nil from a keeper of before the
    // two. The haven tool then reads and types as a window does.
    package var givesTextAndTypes: Bool?
    // True from a keeper that knows the kind `viewer`. Nil from a keeper of before it, which closes
    // the connection of a viewer. So Haven does not share such a session.
    package var takesViewers: Bool?

    package init(session: SessionInfo, clearsTheScreen: Bool? = nil, givesTextAndTypes: Bool? = nil, takesViewers: Bool? = nil, version: UInt16 = WireProtocol.version) {
        self.version = version
        self.session = session
        self.clearsTheScreen = clearsTheScreen
        self.givesTextAndTypes = givesTextAndTypes
        self.takesViewers = takesViewers
    }
}

package struct TextRequest: Codable, Equatable, Sendable {
    // The most lines of one answer. A program such as `cat` can fill the history of a session.
    package static let mostLines = 5000

    // The number of lines, counted from the end of the text.
    package var lines: Int

    package init(lines: Int) {
        self.lines = lines
    }
}

// The last lines of a session as plain text, without the empty lines at the end. A long line that
// the window wraps is one line here.
package struct SessionText: Codable, Equatable, Sendable {
    package var text: String
    // True when the session has more lines before these.
    package var hasEarlierLines: Bool
    // True for a program that draws the whole window itself, such as an editor. The session then
    // has no history, so the text is only what the window shows.
    package var isOnlyTheWindow: Bool
    // For a session that runs the shell of the user: true while a command has the keyboard, and
    // while the start text waits. Nil for a session that runs a different program.
    package var commandRuns: Bool?

    package init(text: String, hasEarlierLines: Bool, isOnlyTheWindow: Bool, commandRuns: Bool? = nil) {
        self.text = text
        self.hasEarlierLines = hasEarlierLines
        self.isOnlyTheWindow = isOnlyTheWindow
        self.commandRuns = commandRuns
    }
}

// What the haven tool types in a session: a text, and then these keys. The keeper types it after
// the start text of the session. So a message with no text and no key asks when the start text is
// done.
package struct Typing: Codable, Equatable, Sendable {
    package static let mostKeys = 100

    package var text: String?
    package var keys: [KeyPress]

    package init(text: String? = nil, keys: [KeyPress] = []) {
        self.text = text
        self.keys = keys
    }
}

package struct ProgramExit: Codable, Equatable, Sendable {
    package var code: Int32?
    package var signal: Int32?
    // True when the program ended after a request to end it, from Haven or from `haven end`. False
    // when the program ended by itself. A keeper of an older version does not send it.
    package var requested: Bool?
    // The time between the request and the end of the program, in seconds. The daemon learns
    // from it if an AI tool left the session before the request or because of it. Nil without a
    // request, and from a keeper of an older version.
    package var secondsSinceRequest: Double?

    package init(code: Int32?, signal: Int32?, requested: Bool? = nil, secondsSinceRequest: Double? = nil) {
        self.code = code
        self.signal = signal
        self.requested = requested
        self.secondsSinceRequest = secondsSinceRequest
    }

    // The exit code that a shell gives for the same end of a program.
    package var shellCode: Int32 {
        if let code {
            return code
        }
        // The other side chooses the number. macOS has the signals 1 to 31.
        if let signal, (1...127).contains(signal) {
            return 128 + signal
        }
        return 1
    }
}
