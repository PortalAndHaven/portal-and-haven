import Foundation
import HavenCore
import HavenLink
import HavenNoise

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
    // A name for the log of the daemon. A new device gets this name in the list of devices.
    public var name: String
    // The kind of the device. A client on the Mac with Haven does not give it.
    public var device: DeviceKind?
    // True from a client that knows the message `templates changed`. A client of before the
    // templates closes its connection when it gets a message type that it does not know. So
    // Haven sends that message only to a client that says this.
    public var followsTemplates: Bool?
    // True from a Haven app that can write a note to iCloud. The background program of Haven
    // cannot do that itself, because macOS gives iCloud only to an app. So Haven sends the
    // message `note request` to a client that says this. Only the Haven app on the Mac with
    // Haven can say it.
    public var writesNotes: Bool?
    // True from a client that knows the message `colors and font changed`, for the same reason
    // as `followsTemplates`.
    public var followsColorsAndFont: Bool?
    // The same for the message `settings changed`.
    public var followsSettings: Bool?
    // True from a Haven app that opens "Add a device" for a pairing that the haven tool starts.
    public var showsPairings: Bool?
    // True from a client that knows the message `awake changed`.
    public var followsAwake: Bool?
    // The same for the message `project order changed`.
    public var followsProjectOrder: Bool?
    // True from a new device that shows the check number of its pairing.
    public var showsCheckNumber: Bool?
    // True from a client that knows the message `sharing changed`, for the same reason as
    // `followsTemplates`. Portal of a different person must say it too: an older Portal shows actions
    // that Haven refuses for a person.
    public var knowsSharing: Bool?
    // The commitment of a new device to its value for the check number, see `CheckNumberValue`. Only to a
    // Haven whose invitation says that it takes one.
    public var checkNumberCommitment: Data?

    public init(
        client: ClientApp,
        name: String,
        device: DeviceKind? = nil,
        followsTemplates: Bool? = nil,
        writesNotes: Bool? = nil,
        followsColorsAndFont: Bool? = nil,
        followsSettings: Bool? = nil,
        showsPairings: Bool? = nil,
        followsAwake: Bool? = nil,
        followsProjectOrder: Bool? = nil,
        showsCheckNumber: Bool? = nil,
        knowsSharing: Bool? = nil,
        checkNumberCommitment: Data? = nil,
        version: UInt16 = LinkProtocol.version
    ) {
        self.version = version
        self.client = client
        self.name = name
        self.device = device
        self.checkNumberCommitment = checkNumberCommitment
        self.followsTemplates = followsTemplates
        self.writesNotes = writesNotes
        self.followsColorsAndFont = followsColorsAndFont
        self.followsSettings = followsSettings
        self.showsPairings = showsPairings
        self.followsAwake = followsAwake
        self.followsProjectOrder = followsProjectOrder
        self.showsCheckNumber = showsCheckNumber
        self.knowsSharing = knowsSharing
    }
}

// A new device gets this message only after the user confirmed the device at the Mac.
public struct LinkWelcome: Codable, Equatable, Sendable {
    public var version: UInt16
    public var haven: HavenInfo
    // Where Haven listens for the devices now. Portal on a device keeps this for its next
    // connection. A client on the Mac with Haven gets an empty list.
    public var addresses: [HavenAddress]
    public var port: UInt16?
    // The id of this device in the list of devices of Haven. Portal keeps it. After a new pairing
    // with the same Haven, Portal removes the entry of the old pairing with it. Nil for a client
    // on the Mac with Haven.
    public var device: UUID?
    // Nil from a Haven of before this field.
    public var macKind: MacKind?
    // True from a Haven that makes notes for the devices of the user. Nil from a Haven of
    // before the notes. Such a Haven asks the Haven app for nothing.
    public var makesNotes: Bool?
    // The setting "Colors and font" of this Haven. Nil from a Haven of before the themes of
    // Portal. Portal then sends no `change colors and font`.
    public var colorsAndFont: ColorsAndFont?
    // The build of the background program of this Haven: see `ProgramBuild`. Only a client on
    // the Mac with Haven gets it. Nil from a Haven of before this field.
    public var build: String?
    // True from a Haven that knows the message `store file`. Nil from a Haven of before it, which
    // closes the connection at that message type.
    public var takesFiles: Bool?
    // True from a Haven that knows the message `read file`, for the same reason as `takesFiles`.
    public var givesFiles: Bool?
    // True from a Haven that knows the message `order projects`, for the same reason.
    public var ordersProjects: Bool?
    // The name of the Mac on the local network, such as "MacBook.local". Portal on a device finds
    // the Mac with it after `addresses` changed. Nil from a Haven of before this field, and while
    // Haven does not listen on the home network.
    public var localName: String?
    // True from a Haven that knows the messages about sharing, for a client of the user.
    public var sharesSessions: Bool?
    // True for a person with whom the user of the Haven shares a session. Portal can then only look at
    // the sessions of this connection.
    public var isForAPerson: Bool?
    // True from a Haven that knows the message `unwatched windows`, for a client of the user.
    public var knowsUnwatchedWindows: Bool?

    public init(
        haven: HavenInfo,
        addresses: [HavenAddress] = [],
        localName: String? = nil,
        port: UInt16? = nil,
        device: UUID? = nil,
        macKind: MacKind? = nil,
        makesNotes: Bool? = nil,
        colorsAndFont: ColorsAndFont? = nil,
        build: String? = nil,
        takesFiles: Bool? = nil,
        givesFiles: Bool? = nil,
        ordersProjects: Bool? = nil,
        sharesSessions: Bool? = nil,
        isForAPerson: Bool? = nil,
        knowsUnwatchedWindows: Bool? = nil,
        version: UInt16 = LinkProtocol.version
    ) {
        self.version = version
        self.haven = haven
        self.addresses = addresses
        self.localName = localName
        self.port = port
        self.device = device
        self.macKind = macKind
        self.makesNotes = makesNotes
        self.colorsAndFont = colorsAndFont
        self.build = build
        self.takesFiles = takesFiles
        self.givesFiles = givesFiles
        self.ordersProjects = ordersProjects
        self.sharesSessions = sharesSessions
        self.isForAPerson = isForAPerson
        self.knowsUnwatchedWindows = knowsUnwatchedWindows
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
    public var devices: [Device]
    // The network connections of the Mac. Only a client on the Mac with Haven gets them.
    public var networks: [HavenNetwork]
    // Portal on the Mac with Haven. Only the Haven app gets it.
    public var localPortal: LocalPortal?
    // The templates of the user. Nil from a Haven of before the templates. Portal sends a
    // request about a template only to a Haven that gives this.
    public var templates: TemplateList?
    // How the Mac stays awake. Nil from a Haven of before this value.
    public var awake: AwakeState?
    // Only the Haven app gets it.
    public var blockedDevices: [BlockedDevice]?
    // What the user shares. Only a client of the user gets it, from a Haven that shares sessions.
    public var sharing: Sharing?

    public init(
        projects: [Project],
        sessions: [SessionSummary],
        devices: [Device] = [],
        networks: [HavenNetwork] = [],
        localPortal: LocalPortal? = nil,
        templates: TemplateList? = nil,
        awake: AwakeState? = nil,
        blockedDevices: [BlockedDevice]? = nil,
        sharing: Sharing? = nil
    ) {
        self.projects = projects
        self.sessions = sessions
        self.devices = devices
        self.networks = networks
        self.localPortal = localPortal
        self.templates = templates
        self.awake = awake
        self.blockedDevices = blockedDevices
        self.sharing = sharing
    }
}

// Items that are gone, such as a terminal that ended. An ended session that Haven keeps is not
// gone: it comes as `session changed` with its end time.
public struct LinkRemoval: Codable, Equatable, Sendable {
    public var projects: [UUID]
    public var sessions: [SessionID]
    public var devices: [UUID]

    public init(projects: [UUID] = [], sessions: [SessionID] = [], devices: [UUID] = []) {
        self.projects = projects
        self.sessions = sessions
        self.devices = devices
    }
}

// The answer to a request that worked. A new project, group, session or device gives its id. The
// last piece of a file gives the path of the file on the Mac with Haven.
public struct LinkDone: Codable, Equatable, Sendable {
    public var request: Int
    public var project: UUID?
    public var session: SessionID?
    public var device: UUID?
    public var group: UUID?
    public var path: String?
    // The answer to `confirm pairing` of a code for a different person has this in place of `device`.
    public var person: UUID?

    public init(request: Int, project: UUID? = nil, session: SessionID? = nil, device: UUID? = nil, group: UUID? = nil, path: String? = nil, person: UUID? = nil) {
        self.request = request
        self.project = project
        self.session = session
        self.device = device
        self.group = group
        self.path = path
        self.person = person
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

// Puts the projects in this order. A project that is not in the list, for example a new one from a
// different device, comes after them. Only for a Haven whose `welcome` says that it orders projects.
public struct OrderProjects: Codable, Equatable, Sendable {
    public var request: Int
    public var projects: [UUID]

    public init(request: Int, projects: [UUID]) {
        self.request = request
        self.projects = projects
    }
}

// The sessions that a window of this client shows while nobody can see that window: the user locked
// the Mac or left it. Each message takes the place of the one before it. An empty list means that the
// user is back. It gets no answer. Only for a Haven whose `welcome` says that it knows this message.
public struct UnwatchedWindows: Codable, Equatable, Sendable {
    // A window of Portal shows one session. More than this is no list of a real client.
    public static let mostSessions = 16

    public var sessions: [SessionID]
    // The seconds since the last use of the Mac.
    public var unusedFor: Double

    public init(sessions: [SessionID], unusedFor: Double) {
        self.sessions = sessions
        self.unusedFor = unusedFor
    }
}

// The order of all projects of the Haven after a client changed it.
public struct ProjectOrderChange: Codable, Equatable, Sendable {
    public var projects: [UUID]

    public init(projects: [UUID]) {
        self.projects = projects
    }
}

public struct StartSession: Codable, Equatable, Sendable {
    public var request: Int
    public var project: UUID
    public var program: SessionProgram
    // The size of the terminal view of the client. The program gets it at once.
    public var size: TerminalSize
    // The text of a template with its values. An AI tool starts with it as its prompt. For a
    // terminal, Haven types it when the shell is ready for it, and then the Enter key. Nil for a
    // session that starts empty.
    public var text: String?
    // A group of the project. A Haven of before the groups starts the session directly in the
    // project.
    public var group: UUID?
    // The id of an AI tool of `TemplateList.tools`, with the program `other`. A Haven of before this
    // field gives no such tools, and it refuses that program.
    public var tool: String?

    public init(request: Int, project: UUID, program: SessionProgram, size: TerminalSize, text: String? = nil, group: UUID? = nil, tool: String? = nil) {
        self.request = request
        self.project = project
        self.program = program
        self.size = size
        self.text = text
        self.group = group
        self.tool = tool
    }
}

// The four requests about groups are only for a Haven whose projects have groups. A Haven of
// before the groups closes the connection at a message type that it does not know.
public struct AddGroup: Codable, Equatable, Sendable {
    public var request: Int
    public var project: UUID
    public var name: String
    // The group or the session with no group before which the new group goes. Without it, the
    // group goes after the last group of the project. A Haven of before the one order ignores it.
    public var before: ProjectItem?

    public init(request: Int, project: UUID, name: String, before: ProjectItem? = nil) {
        self.request = request
        self.project = project
        self.name = name
        self.before = before
    }
}

public struct RenameGroup: Codable, Equatable, Sendable {
    public var request: Int
    public var group: UUID
    public var name: String

    public init(request: Int, group: UUID, name: String) {
        self.request = request
        self.group = group
        self.name = name
    }
}

// Without `endsSessions`, the sessions of the group stay in its project. Portal asks the user
// before it ends them.
public struct RemoveGroup: Codable, Equatable, Sendable {
    public var request: Int
    public var group: UUID
    public var endsSessions: Bool

    public init(request: Int, group: UUID, endsSessions: Bool) {
        self.request = request
        self.group = group
        self.endsSessions = endsSessions
    }
}

// Puts a session in a project of the same Haven, in a group of that project or directly in it.
// It goes before the session `before` of that place, or at its end.
public struct MoveSession: Codable, Equatable, Sendable {
    public var request: Int
    public var session: SessionID
    public var project: UUID
    public var group: UUID?
    public var before: SessionID?
    // Only for a session that goes directly into the project: the group before which it goes. A
    // Haven of before the one order ignores it and puts the session at the end.
    public var beforeGroup: UUID?

    public init(request: Int, session: SessionID, project: UUID, group: UUID? = nil, before: SessionID? = nil, beforeGroup: UUID? = nil) {
        self.request = request
        self.session = session
        self.project = project
        self.group = group
        self.before = before
        self.beforeGroup = beforeGroup
    }
}

// Puts a group before a group or a session with no group of its project, or at the end of the
// project. The sessions of the group go with it. Only for a Haven whose projects have
// `listOrder`: a Haven of before the one order closes the connection at this message type.
public struct MoveGroup: Codable, Equatable, Sendable {
    public var request: Int
    public var group: UUID
    public var before: ProjectItem?

    public init(request: Int, group: UUID, before: ProjectItem? = nil) {
        self.request = request
        self.group = group
        self.before = before
    }
}

// Adds a template, or changes the template with the same id. Each client that follows the
// templates then gets `templates changed`. Portal sends the three requests about a template only
// to a Haven that gave its templates: a Haven of before them closes the connection.
public struct SaveTemplate: Codable, Equatable, Sendable {
    public var request: Int
    public var template: Template

    public init(request: Int, template: Template) {
        self.request = request
        self.template = template
    }
}

public struct RemoveTemplate: Codable, Equatable, Sendable {
    public var request: Int
    public var template: UUID

    public init(request: Int, template: UUID) {
        self.request = request
        self.template = template
    }
}

// How the lists show the templates of the user. With `templates`, those templates come first in
// the order that the user set by hand.
public struct OrderTemplates: Codable, Equatable, Sendable {
    public var request: Int
    public var order: TemplateOrder
    public var templates: [UUID]?

    public init(request: Int, order: TemplateOrder, templates: [UUID]? = nil) {
        self.request = request
        self.order = order
        self.templates = templates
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

// Starts a new session for the conversation of an ended session of an AI tool. The new session
// takes the place of the ended one. `done` gives its id.
public struct ContinueSession: Codable, Equatable, Sendable {
    public var request: Int
    public var session: SessionID
    // The size of the terminal view of the client. The program gets it at once.
    public var size: TerminalSize

    public init(request: Int, session: SessionID, size: TerminalSize) {
        self.request = request
        self.session = session
        self.size = size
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

// The new setting "Colors and font" of the Haven. Each client may change it. Each client that
// follows it then gets `colors and font changed`. Portal sends it only to a Haven that gave the
// setting in its `welcome`: a Haven of before the themes closes the connection.
public struct ChangeColorsAndFont: Codable, Equatable, Sendable {
    public var request: Int
    public var colorsAndFont: ColorsAndFont

    public init(request: Int, colorsAndFont: ColorsAndFont) {
        self.request = request
        self.colorsAndFont = colorsAndFont
    }
}

public struct ColorsAndFontChange: Codable, Equatable, Sendable {
    public var colorsAndFont: ColorsAndFont

    public init(colorsAndFont: ColorsAndFont) {
        self.colorsAndFont = colorsAndFont
    }
}

public struct ChangeSettings: Codable, Equatable, Sendable {
    public var request: Int
    public var settings: SentSettings

    public init(request: Int, settings: HavenSettings) {
        self.init(request: request, settings: SentSettings(settings))
    }

    public init(request: Int, settings: SentSettings) {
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

// One piece of a file that the user pastes or drops in a session, when the program in the session
// cannot open it by a path: a file of a different device, or an image of the clipboard. Haven
// writes the file to the folder of the session, and `done` of the last piece gives its path there.
//
// A client sends the next piece of a file after the `done` of the piece before it. So other
// requests go between the pieces, and a slow connection does not fill up. After `failed`, Haven
// has nothing of the file anymore, and the client sends no more pieces of it.
public struct StoreFile: Codable, Equatable, Sendable {
    // The largest number of bytes in one piece.
    public static let largestPiece = 256 * 1024
    // 50 MB as macOS counts it, for example in Finder.
    public static let largestFile = 50_000_000

    public var request: Int
    // The same for each piece of one file.
    public var file: UUID
    // The name of the file, such as "image.png". Haven makes a safe and new name from it.
    public var name: String
    public var bytes: Data
    public var isLast: Bool
    // True when the client stops before the last piece, for example because the user left the
    // session. Haven then removes what it has of the file.
    public var isStopped: Bool?
    // The session that gets the file. The file stays while that session runs. Nil from Portal
    // 0.0.9 and older. Haven reads it from the first piece of a file.
    public var session: SessionID?

    public init(request: Int, file: UUID, name: String, bytes: Data, isLast: Bool, isStopped: Bool? = nil, session: SessionID? = nil) {
        self.request = request
        self.file = file
        self.name = name
        self.bytes = bytes
        self.isLast = isLast
        self.isStopped = isStopped
        self.session = session
    }
}

// Asks for one piece of a file on the Mac with Haven. The user chose a path in the terminal of a
// session. The answer is `file piece`.
//
// A client asks for the next piece after the piece before it. So other requests go between the
// pieces. Haven keeps nothing of a file between two requests, so a client can stop at each moment.
public struct ReadFile: Codable, Equatable, Sendable {
    // The largest number of bytes in one piece.
    public static let largestPiece = 256 * 1024
    // 50 MB as macOS counts it, for example in Finder.
    public static let largestFile = 50_000_000

    public var request: Int
    // A path with no "/" at its start is of the folder that the program in this session uses.
    public var session: SessionID
    // The path as it is in the terminal: "/...", "~/..." or a path from the folder of the session.
    public var path: String
    // The number of bytes before the piece.
    public var offset: Int
    // The version that the first piece gave. Nil for the first piece. Haven refuses the rest of a
    // file that changed, so the pieces of one file are never of two versions.
    public var version: String?
    // True when the client only needs the place of the file: Portal on the Mac with Haven opens the
    // file itself. The answer then has no bytes. It also comes for a folder and for a file of each
    // size.
    public var onlyPath: Bool?

    public init(request: Int, session: SessionID, path: String, offset: Int = 0, version: String? = nil, onlyPath: Bool? = nil) {
        self.request = request
        self.session = session
        self.path = path
        self.offset = offset
        self.version = version
        self.onlyPath = onlyPath
    }
}

public struct LinkFilePiece: Codable, Equatable, Sendable {
    public var request: Int
    // The last part of the path, such as "User.php".
    public var name: String
    // The number of bytes of the complete file.
    public var size: Int
    // The client gives this text back with the next request and does not read it.
    public var version: String
    public var bytes: Data
    // An empty file has one empty piece.
    public var isLast: Bool
    // The complete path on the Mac with Haven. Only the first piece has it.
    public var path: String?

    public init(request: Int, name: String, size: Int, version: String, bytes: Data, isLast: Bool, path: String? = nil) {
        self.request = request
        self.name = name
        self.size = size
        self.version = version
        self.bytes = bytes
        self.isLast = isLast
        self.path = path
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

// MARK: - Portal for the Mac and the haven tool

// Only Portal has the keys of a Haven on a different Mac. So the haven tool asks Portal on this Mac
// for a connection to it. A connection to the socket of Portal has no greeting. Each request is a
// connection of its own.
public struct HavensRequest: Codable, Equatable, Sendable {
    public var request: Int

    public init(request: Int) {
        self.request = request
    }
}

public struct LinkHavens: Codable, Equatable, Sendable {
    public var request: Int
    // Without the Haven on this Mac.
    public var havens: [LinkedHaven]

    public init(request: Int, havens: [LinkedHaven]) {
        self.request = request
        self.havens = havens
    }
}

// Portal answers `haven opened` or `refused`. After `haven opened`, it passes each byte on to that
// Haven and back, as the daemon does for a session.
public struct OpenHaven: Codable, Equatable, Sendable {
    public var haven: UUID

    public init(haven: UUID) {
        self.haven = haven
    }
}

public struct PortalSettingsRequest: Codable, Equatable, Sendable {
    public var request: Int

    public init(request: Int) {
        self.request = request
    }
}

public struct LinkPortalSettings: Codable, Equatable, Sendable {
    public var request: Int
    public var settings: PortalSettings

    public init(request: Int, settings: PortalSettings) {
        self.request = request
        self.settings = settings
    }
}

// Portal answers `done` or `failed`. macOS checks the user before Portal changes its lock, as it
// does for the switch in the settings window.
public struct ChangePortalSettings: Codable, Equatable, Sendable {
    public var request: Int
    public var settings: SentPortalSettings

    public init(request: Int, settings: SentPortalSettings) {
        self.request = request
        self.settings = settings
    }
}

// MARK: - Reports of an AI tool

// What an AI tool tells Haven about itself in a session.
public enum ReportedState: String, Codable, Sendable, CaseIterable {
    // The tool started in the session, or it has a new conversation.
    case started
    case working
    // The tool waits for the user.
    case needsInput = "needs_input"
    // The tool ended its answer, or the user stopped it.
    case done
    // The tool left the session.
    case ended
}

// The command `haven report` sends this for an extension of an AI tool. Only a program on the Mac
// with Haven can send it. Haven ignores a report that is older than the last report of the session.
public struct SessionReport: Codable, Equatable, Sendable {
    // A card of Portal shows the text. Haven cuts a longer text.
    public static let longestText = 200
    // One character can have many marks. This is four bytes for each character of the text.
    private static let mostBytesOfText = 4 * longestText

    public var request: Int
    // Nil for a conversation in the background. Haven then finds the session with the next two
    // values. An older Haven refuses a report without a session.
    public var session: SessionID?
    // The id of the job of a conversation that runs in the background, outside the session.
    public var background: String?
    // The id that this conversation had in the session, before it moved to the background.
    public var movedFrom: String?
    public var state: ReportedState
    // The id of the tool, such as claude-code. Without it, the session keeps the tool that it has.
    public var tool: String?
    // The process id of the tool. With it, Haven sees that the tool is gone when the tool could
    // not report that. Haven also ignores a second tool that runs while the first tool runs,
    // for example a tool that the first tool started.
    public var process: Int32?
    // With `needsInput`: the question of the tool, or the description of the action that it wants
    // to do.
    public var text: String?
    // The id of the conversation of the tool, and the file that holds it. Haven keeps the two.
    // The conversation can then continue after the end of the session.
    public var conversation: String?
    public var conversationFile: String?
    // The time of the event in the tool.
    public var at: Date

    public init(
        request: Int,
        session: SessionID?,
        background: String? = nil,
        movedFrom: String? = nil,
        state: ReportedState,
        tool: String? = nil,
        process: Int32? = nil,
        text: String? = nil,
        conversation: String? = nil,
        conversationFile: String? = nil,
        at: Date
    ) {
        self.request = request
        self.session = session
        self.background = background
        self.movedFrom = movedFrom
        self.state = state
        self.tool = tool
        self.process = process
        self.text = text
        self.conversation = conversation
        self.conversationFile = conversationFile
        self.at = at
    }

    // The text as a card shows it: on one line and with the maximum length. Nil when nothing is
    // left. A control character can change the terminal of a person who reads a log. A character
    // that changes the direction of the text can show a different text than the tool sent.
    public static func cardText(_ text: String?) -> String? {
        guard let text else {
            return nil
        }

        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where scalar.properties.generalCategory != .control || scalar.properties.isWhitespace {
            if !PlainText.changesTheDirection(scalar) {
                scalars.append(scalar)
            }
        }
        var line = String(String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(longestText))
        while line.utf8.count > mostBytesOfText || line.last == " " {
            line.removeLast()
        }
        return line.isEmpty ? nil : line
    }
}

// MARK: - Devices

// What a new device needs to connect to a Haven for the first time. The QR code of "Add a device"
// holds it. Only a person who sees the screen of the Mac can know the code.
public struct PairingInvitation: Codable, Equatable, Sendable {
    public var haven: HavenInfo
    public var key: NoisePublicKey
    public var addresses: [HavenAddress]
    public var port: UInt16
    // 32 bytes as base64 text.
    public var code: String
    // True from a Haven that shows the check number of the pairing. Portal shows its own number only
    // then, because the user has nothing to compare it with on a Mac with an older Haven.
    public var showsCheckNumber: Bool?
    // True from a Haven that takes a commitment for the check number, see `CheckNumberValue`.
    public var takesCommitment: Bool?
    // True for a code of "Share a session". Only the texts of Portal use it. Haven itself decides what
    // the new pairing gives.
    public var isForAPerson: Bool?

    public init(
        haven: HavenInfo,
        key: NoisePublicKey,
        addresses: [HavenAddress],
        port: UInt16,
        code: String,
        showsCheckNumber: Bool? = nil,
        takesCommitment: Bool? = nil,
        isForAPerson: Bool? = nil
    ) {
        // Anybody can make a link, and Portal shows the name in its question.
        self.haven = HavenInfo(id: haven.id, name: PlainText.name(haven.name, longest: HavenInfo.longestName))
        self.key = key
        self.addresses = addresses
        self.port = port
        self.code = code
        self.showsCheckNumber = showsCheckNumber
        self.takesCommitment = takesCommitment
        self.isForAPerson = isForAPerson
    }

    // The code as bytes. Nil when the text does not hold a code.
    public var codeBytes: [UInt8]? {
        guard let data = Data(base64Encoded: code), data.count == SecureLink.codeLength else {
            return nil
        }
        return Array(data)
    }
}

// The user opened "Add a device" at the Mac. Only a client on the Mac with Haven can send this. A
// new request replaces the code of the request before it.
//
// The haven tool can send it too. The user must still confirm the device in the Haven app. So the
// pairing then belongs to the Haven app, which gets `pairing started` and opens its window.
public struct StartPairing: Codable, Equatable, Sendable {
    public var request: Int
    // True for an AI tool. While "Add a device" is open already, Haven then refuses the request, so the
    // code that the user looks at stays.
    public var keepsAnOpenPairing: Bool?
    // The session that the code is for. The new pairing then is a person and no device of the user.
    // Only the Haven app can send it.
    public var share: NewShare?

    public init(request: Int, keepsAnOpenPairing: Bool? = nil, share: NewShare? = nil) {
        self.request = request
        self.keepsAnOpenPairing = keepsAnOpenPairing
        self.share = share
    }
}

// The answer to `start pairing`. The code works until the given time and for one device.
public struct LinkPairing: Codable, Equatable, Sendable {
    public var request: Int
    public var invitation: PairingInvitation
    public var expiresAt: Date
    // The code of 6 numbers that a Mac types in place of the QR code. It works as long as the
    // QR code. Nil from a Haven of before this code.
    public var macCode: String?
    // The session that the code is for. Nil for a code of "Add a device".
    public var share: NewShare?

    public init(request: Int, invitation: PairingInvitation, expiresAt: Date, macCode: String? = nil, share: NewShare? = nil) {
        self.request = request
        self.invitation = invitation
        self.expiresAt = expiresAt
        self.macCode = macCode
        self.share = share
    }
}

// What happens in the pairing that this client started.
public struct PairingChange: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        // No device used the code yet, or the device that used it went away.
        case waitsForDevice = "waits_for_device"
        // A device used the code. Its name shows at the Mac. The user must confirm it there.
        case waitsForConfirmation = "waits_for_confirmation"
        // The code got too many wrong tries. The user must ask for a new code.
        case stopped
    }

    public var state: State
    public var deviceName: String?
    public var deviceKind: DeviceKind?
    // The number that the device shows too. Nil for a device with a Portal of before this number.
    public var checkNumber: CheckNumber?
    // Which device waits. A second device that uses the code after the first one gets a new number.
    public var candidate: Int?

    public init(state: State, deviceName: String? = nil, deviceKind: DeviceKind? = nil, checkNumber: CheckNumber? = nil, candidate: Int? = nil) {
        self.state = state
        self.deviceName = deviceName
        self.deviceKind = deviceKind
        self.checkNumber = checkNumber
        self.candidate = candidate
    }
}

// The answer of the user to "<device> wants to pair with this Mac". With `accepted`, `done` gives
// the id of the new device. Without it, the device gets no access and the code stops.
public struct ConfirmPairing: Codable, Equatable, Sendable {
    public var request: Int
    public var accepted: Bool
    // The device that the user saw, from `pairing changed`. A different device can wait at the moment
    // of the click. Haven then refuses the answer.
    public var candidate: Int?
    // The name that the user gives a person. The name that the person's own Portal sends can be "iPhone",
    // or the name of somebody else. A device of the user keeps its own name.
    public var name: String?

    public init(request: Int, accepted: Bool, candidate: Int? = nil, name: String? = nil) {
        self.request = request
        self.accepted = accepted
        self.candidate = candidate
        self.name = name
    }
}

// The user closed "Add a device". The code stops.
public struct CancelPairing: Codable, Equatable, Sendable {
    public var request: Int
    // True when only the code stops. The window "Share a session" still shows then.
    public var windowStaysOpen: Bool?

    public init(request: Int, windowStaysOpen: Bool? = nil) {
        self.request = request
        self.windowStaysOpen = windowStaysOpen
    }
}

// Asks Haven to look at the network connections of the Mac now. Haven does that each few seconds
// by itself. The Haven app asks after the user turned on a VPN. A change arrives as `networks
// changed` before `done`.
public struct CheckNetworks: Codable, Equatable, Sendable {
    public var request: Int

    public init(request: Int) {
        self.request = request
    }
}

// Haven closes each connection of the device at once. The device cannot connect again.
public struct RemoveDevice: Codable, Equatable, Sendable {
    public var request: Int
    public var device: UUID

    public init(request: Int, device: UUID) {
        self.request = request
        self.device = device
    }
}

// With `isBlocked`, Haven closes each connection of Portal on the Mac at once and refuses it
// after that. Without it, Haven accepts Portal on the Mac again. Only a client on the Mac with
// Haven can ask. A change arrives as `local portal changed` before `done`.
public struct ChangeLocalPortal: Codable, Equatable, Sendable {
    public var request: Int
    public var isBlocked: Bool

    public init(request: Int, isBlocked: Bool) {
        self.request = request
        self.isBlocked = isBlocked
    }
}

// What Haven asks the Haven app to do with the notes in iCloud. Haven chooses the number of the
// request. The answer of the app has the same number. Only a client whose `hello` said that it
// writes notes gets this message.
public struct NoteRequest: Codable, Equatable, Sendable {
    public enum Action: String, Codable, Sendable {
        // Save the note of the request.
        case write
        // Delete the note with the id of the request. A note that does not exist is no failure.
        case delete
        // Delete each note of this Haven in iCloud that is not in the list of the request. Haven
        // asks this when the app connects. So a note that a stop of Haven left behind goes away.
        case keepOnly = "keep_only"
    }

    public var request: Int
    public var action: Action
    // Only with `write`, and then this or `warning`.
    public var note: SessionNote?
    public var warning: SleepWarning?
    // Only with `delete`.
    public var id: UUID?
    // Only with `keepOnly`.
    public var kept: [UUID]?

    public static func write(request: Int, _ note: SessionNote) -> NoteRequest {
        NoteRequest(request: request, action: .write, note: note)
    }

    public static func write(request: Int, _ warning: SleepWarning) -> NoteRequest {
        NoteRequest(request: request, action: .write, warning: warning)
    }

    public static func delete(request: Int, _ id: UUID) -> NoteRequest {
        NoteRequest(request: request, action: .delete, id: id)
    }

    public static func keepOnly(request: Int, _ kept: [UUID]) -> NoteRequest {
        NoteRequest(request: request, action: .keepOnly, kept: kept)
    }

    public init(request: Int, action: Action, note: SessionNote? = nil, warning: SleepWarning? = nil, id: UUID? = nil, kept: [UUID]? = nil) {
        self.request = request
        self.action = action
        self.note = note
        self.warning = warning
        self.id = id
        self.kept = kept
    }
}

// The answer of the Haven app to a `note request`.
public struct NoteAnswer: Codable, Equatable, Sendable {
    public enum Result: String, Codable, Sendable {
        case written
        // The answer to `delete` and to `keepOnly` when they worked.
        case deleted
        // iCloud did not do the request. Haven asks again later.
        case failed
        // The Mac is not signed in to iCloud.
        case noAccount = "no_account"
    }

    public var request: Int
    public var result: Result
    // The reason of a failure, for the log of Haven.
    public var reason: String?

    public init(request: Int, result: Result, reason: String? = nil) {
        self.request = request
        self.result = result
        self.reason = reason
    }
}
