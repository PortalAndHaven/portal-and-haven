import Foundation
import HavenCore

// The models that a client and the daemon share. Portal and the Haven app use them too.

public struct HavenInfo: Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

// A project is a folder with a name. A new session of the project starts in that folder.
public struct Project: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var folder: String
    // The project that Haven makes by itself. A session that fits no other project goes here.
    public var isHomeFolder: Bool

    public init(id: UUID, name: String, folder: String, isHomeFolder: Bool = false) {
        self.id = id
        self.name = name
        self.folder = folder
        self.isHomeFolder = isHomeFolder
    }
}

public enum SessionProgram: String, Codable, Sendable {
    case terminal
    case claudeCode = "claude_code"
    // A program that the user gave to the haven tool.
    case other
}

// One session as a client sees it: what Haven stores and what the keeper reports now.
public struct SessionSummary: Codable, Equatable, Sendable, Identifiable {
    public var id: SessionID
    public var project: UUID
    public var program: SessionProgram
    // Empty for a terminal that runs the login shell of the user.
    public var command: [String]
    public var folder: String
    // The name that the user gave, or else the title that the program set.
    public var name: String?
    public var earlierNames: [String]
    // The switch "Allow the session to change its name".
    public var programCanChangeTheName: Bool
    public var startedAt: Date
    public var endedAt: Date?
    public var exitCode: Int32?
    // The number of windows that show the session. Nil for an ended session, and while Haven has
    // no connection to the session.
    public var windows: Int?

    public init(
        id: SessionID,
        project: UUID,
        program: SessionProgram,
        command: [String],
        folder: String,
        name: String?,
        earlierNames: [String],
        programCanChangeTheName: Bool,
        startedAt: Date,
        endedAt: Date?,
        exitCode: Int32?,
        windows: Int?
    ) {
        self.id = id
        self.project = project
        self.program = program
        self.command = command
        self.folder = folder
        self.name = name
        self.earlierNames = earlierNames
        self.programCanChangeTheName = programCanChangeTheName
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.exitCode = exitCode
        self.windows = windows
    }

    public var isEnded: Bool {
        endedAt != nil
    }
}

// The memory of one session in bytes: the keeper, the program and each process that the program started.
public struct SessionMemory: Codable, Equatable, Sendable {
    public var session: SessionID
    public var bytes: UInt64

    public init(session: SessionID, bytes: UInt64) {
        self.session = session
        self.bytes = bytes
    }
}

// How long an ended session stays in the list. After that time, a search still finds it, until
// Haven removes the session. The last option keeps the session in the list for all that time.
public enum EndedSessionTime: String, Codable, CaseIterable, Sendable {
    case oneHour = "one_hour"
    case sixHours = "six_hours"
    case twelveHours = "twelve_hours"
    case oneDay = "one_day"
    case threeDays = "three_days"
    case sevenDays = "seven_days"
    case asLongAsPossible = "as_long_as_possible"

    public var seconds: TimeInterval? {
        switch self {
        case .oneHour: 3600
        case .sixHours: 6 * 3600
        case .twelveHours: 12 * 3600
        case .oneDay: 24 * 3600
        case .threeDays: 3 * 24 * 3600
        case .sevenDays: 7 * 24 * 3600
        case .asLongAsPossible: nil
        }
    }
}
