import Foundation
import HavenCore
import HavenLink

// The content of each message between a client and the daemon.
//
// Each request of a client has a number that the client chooses. The answer of the daemon has the
// same number. So a client knows which request the answer is for. Changes can arrive between a
// request and its answer.

public enum ClientApp: String, Codable, Sendable {
    case portal
    case havenApp = "haven_app"
    case tool
}

public struct LinkHello: Codable, Equatable, Sendable {
    public var version: UInt16
    public var client: ClientApp
    // A name for the log of the daemon and, from phase 2, for the list of devices.
    public var name: String

    public init(client: ClientApp, name: String, version: UInt16 = LinkProtocol.version) {
        self.version = version
        self.client = client
        self.name = name
    }
}

public struct LinkWelcome: Codable, Equatable, Sendable {
    public var version: UInt16
    public var haven: HavenInfo

    public init(haven: HavenInfo, version: UInt16 = LinkProtocol.version) {
        self.version = version
        self.haven = haven
    }
}

public struct LinkRefusal: Codable, Equatable, Sendable {
    public var reason: String

    public init(reason: String) {
        self.reason = reason
    }
}

// The answer to `watch`. The sessions are the sessions that run and the ended sessions that Haven
// still keeps. The sidebar shows an ended session only while it needs a close.
public struct LinkState: Codable, Equatable, Sendable {
    public var projects: [Project]
    public var sessions: [SessionSummary]

    public init(projects: [Project], sessions: [SessionSummary]) {
        self.projects = projects
        self.sessions = sessions
    }
}

// Items that are gone, such as a terminal that ended. An ended session that Haven keeps is not
// gone: it comes as `session changed` with its end time.
public struct LinkRemoval: Codable, Equatable, Sendable {
    public var projects: [UUID]
    public var sessions: [SessionID]

    public init(projects: [UUID] = [], sessions: [SessionID] = []) {
        self.projects = projects
        self.sessions = sessions
    }
}

// The answer to a request that worked. A new project or a new session gives its id.
public struct LinkDone: Codable, Equatable, Sendable {
    public var request: Int
    public var project: UUID?
    public var session: SessionID?

    public init(request: Int, project: UUID? = nil, session: SessionID? = nil) {
        self.request = request
        self.project = project
        self.session = session
    }
}

public struct LinkFailure: Codable, Equatable, Sendable {
    public var request: Int
    public var reason: String

    public init(request: Int, reason: String) {
        self.request = request
        self.reason = reason
    }
}

public struct LinkMemory: Codable, Equatable, Sendable {
    public var request: Int
    // Only the sessions that run and that Haven can measure now.
    public var sessions: [SessionMemory]

    public init(request: Int, sessions: [SessionMemory]) {
        self.request = request
        self.sessions = sessions
    }
}

// MARK: - Requests

public struct AddProject: Codable, Equatable, Sendable {
    public var request: Int
    public var name: String
    public var folder: String

    public init(request: Int, name: String, folder: String) {
        self.request = request
        self.name = name
        self.folder = folder
    }
}

public struct RenameProject: Codable, Equatable, Sendable {
    public var request: Int
    public var project: UUID
    public var name: String

    public init(request: Int, project: UUID, name: String) {
        self.request = request
        self.project = project
        self.name = name
    }
}

// Ends each session of the project. Portal asks the user first.
public struct RemoveProject: Codable, Equatable, Sendable {
    public var request: Int
    public var project: UUID

    public init(request: Int, project: UUID) {
        self.request = request
        self.project = project
    }
}

public struct StartSession: Codable, Equatable, Sendable {
    public var request: Int
    public var project: UUID
    public var program: SessionProgram
    // The size of the terminal view of the client. The program gets it at once.
    public var size: TerminalSize

    public init(request: Int, project: UUID, program: SessionProgram, size: TerminalSize) {
        self.request = request
        self.project = project
        self.program = program
        self.size = size
    }
}

// `done` means that the keeper got the request. The end arrives as `session changed`.
public struct EndSession: Codable, Equatable, Sendable {
    public var request: Int
    public var session: SessionID

    public init(request: Int, session: SessionID) {
        self.request = request
        self.session = session
    }
}

// A name from the user turns off the switch "Allow the session to change its name".
public struct RenameSession: Codable, Equatable, Sendable {
    public var request: Int
    public var session: SessionID
    public var name: String

    public init(request: Int, session: SessionID, name: String) {
        self.request = request
        self.session = session
        self.name = name
    }
}

// The switch "Allow the session to change its name". On, the session gets the title of the program again.
public struct AllowNameChange: Codable, Equatable, Sendable {
    public var request: Int
    public var session: SessionID
    public var allowed: Bool

    public init(request: Int, session: SessionID, allowed: Bool) {
        self.request = request
        self.session = session
        self.allowed = allowed
    }
}

public struct MemoryRequest: Codable, Equatable, Sendable {
    public var request: Int

    public init(request: Int) {
        self.request = request
    }
}

public struct AppearanceRequest: Codable, Equatable, Sendable {
    public var request: Int

    public init(request: Int) {
        self.request = request
    }
}

// The lines of the Ghostty config of the user for the engine of Portal: the font, the colors, the
// cursor and the settings for the keyboard and the mouse. The lines of the theme come first.
public struct LinkAppearance: Codable, Equatable, Sendable {
    public var request: Int
    public var lines: [String]

    public init(request: Int, lines: [String]) {
        self.request = request
        self.lines = lines
    }
}

// The folders inside one folder on the Mac with Haven, for "Add project". Without a path, the
// folder is the home folder of the user.
public struct FolderRequest: Codable, Equatable, Sendable {
    public var request: Int
    public var path: String?

    public init(request: Int, path: String? = nil) {
        self.request = request
        self.path = path
    }
}

public struct LinkFolders: Codable, Equatable, Sendable {
    public var request: Int
    // The folder in its clean form, without a link and without a slash at the end.
    public var path: String
    public var home: String
    // The names of the folders inside it, without the hidden folders.
    public var folders: [String]

    public init(request: Int, path: String, home: String, folders: [String]) {
        self.request = request
        self.path = path
        self.home = home
        self.folders = folders
    }
}

// The user closes a session that crashed or that Haven lost. A terminal goes away. A session of
// Claude Code leaves the sidebar, and a search still finds it.
public struct CloseSession: Codable, Equatable, Sendable {
    public var request: Int
    public var session: SessionID

    public init(request: Int, session: SessionID) {
        self.request = request
        self.session = session
    }
}

// Asks if a program other than the shell runs in the foreground of a terminal. Portal asks before
// it ends a terminal without a question.
public struct ProgramCheck: Codable, Equatable, Sendable {
    public var request: Int
    public var session: SessionID

    public init(request: Int, session: SessionID) {
        self.request = request
        self.session = session
    }
}

public struct LinkProgramCheck: Codable, Equatable, Sendable {
    public var request: Int
    public var programRuns: Bool

    public init(request: Int, programRuns: Bool) {
        self.request = request
        self.programRuns = programRuns
    }
}

// The user gives the Haven a different name. Each client then gets `haven changed`.
public struct RenameHaven: Codable, Equatable, Sendable {
    public var request: Int
    public var name: String

    public init(request: Int, name: String) {
        self.request = request
        self.name = name
    }
}

public struct SettingsRequest: Codable, Equatable, Sendable {
    public var request: Int

    public init(request: Int) {
        self.request = request
    }
}

public struct LinkSettings: Codable, Equatable, Sendable {
    public var request: Int
    public var settings: HavenSettings

    public init(request: Int, settings: HavenSettings) {
        self.request = request
        self.settings = settings
    }
}

public struct ChangeSettings: Codable, Equatable, Sendable {
    public var request: Int
    public var settings: HavenSettings

    public init(request: Int, settings: HavenSettings) {
        self.request = request
        self.settings = settings
    }
}

// Asks if a session of this Haven can open each file on the Mac. macOS calls this Full Disk Access.
public struct AccessRequest: Codable, Equatable, Sendable {
    public var request: Int

    public init(request: Int) {
        self.request = request
    }
}

public struct LinkAccess: Codable, Equatable, Sendable {
    public var request: Int
    public var canOpenAllFiles: Bool

    public init(request: Int, canOpenAllFiles: Bool) {
        self.request = request
        self.canOpenAllFiles = canOpenAllFiles
    }
}

// The first and only message of a client on a session connection.
public struct OpenSession: Codable, Equatable, Sendable {
    public var version: UInt16
    public var session: SessionID

    public init(session: SessionID, version: UInt16 = LinkProtocol.version) {
        self.version = version
        self.session = session
    }
}
