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

    package var isUsable: Bool { columns > 0 && rows > 0 }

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

    package init(kind: ClientKind, size: TerminalSize? = nil, followsTheSize: Bool? = nil, version: UInt16 = WireProtocol.version) {
        self.version = version
        self.kind = kind
        self.size = size
        self.followsTheSize = followsTheSize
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

    package init(session: SessionInfo, clearsTheScreen: Bool? = nil, version: UInt16 = WireProtocol.version) {
        self.version = version
        self.session = session
        self.clearsTheScreen = clearsTheScreen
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
        if let signal {
            return 128 + signal
        }
        return 1
    }
}
