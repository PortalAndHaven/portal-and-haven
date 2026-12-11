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

    public init(client: ClientApp, name: String, device: DeviceKind? = nil, version: UInt16 = LinkProtocol.version) {
        self.version = version
        self.client = client
        self.name = name
        self.device = device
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

    public init(
        haven: HavenInfo,
        addresses: [HavenAddress] = [],
        port: UInt16? = nil,
        device: UUID? = nil,
        macKind: MacKind? = nil,
        version: UInt16 = LinkProtocol.version
    ) {
        self.version = version
        self.haven = haven
        self.addresses = addresses
        self.port = port
        self.device = device
        self.macKind = macKind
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

    public init(projects: [Project], sessions: [SessionSummary], devices: [Device] = [], networks: [HavenNetwork] = [], localPortal: LocalPortal? = nil) {
        self.projects = projects
        self.sessions = sessions
        self.devices = devices
        self.networks = networks
        self.localPortal = localPortal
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

// The answer to a request that worked. A new project, a new session or a new device gives its id.
public struct LinkDone: Codable, Equatable, Sendable {
    public var request: Int
    public var project: UUID?
    public var session: SessionID?
    public var device: UUID?

    public init(request: Int, project: UUID? = nil, session: SessionID? = nil, device: UUID? = nil) {
        self.request = request
        self.project = project
        self.session = session
        self.device = device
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

    public init(haven: HavenInfo, key: NoisePublicKey, addresses: [HavenAddress], port: UInt16, code: String) {
        self.haven = haven
        self.key = key
        self.addresses = addresses
        self.port = port
        self.code = code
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
public struct StartPairing: Codable, Equatable, Sendable {
    public var request: Int

    public init(request: Int) {
        self.request = request
    }
}

// The answer to `start pairing`. The code works until the given time and for one device.
public struct LinkPairing: Codable, Equatable, Sendable {
    public var request: Int
    public var invitation: PairingInvitation
    public var expiresAt: Date

    public init(request: Int, invitation: PairingInvitation, expiresAt: Date) {
        self.request = request
        self.invitation = invitation
        self.expiresAt = expiresAt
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

    public init(state: State, deviceName: String? = nil, deviceKind: DeviceKind? = nil) {
        self.state = state
        self.deviceName = deviceName
        self.deviceKind = deviceKind
    }
}

// The answer of the user to "<device> wants to pair with this Mac". With `accepted`, `done` gives
// the id of the new device. Without it, the device gets no access and the code stops.
public struct ConfirmPairing: Codable, Equatable, Sendable {
    public var request: Int
    public var accepted: Bool

    public init(request: Int, accepted: Bool) {
        self.request = request
        self.accepted = accepted
    }
}

// The user closed "Add a device". The code stops.
public struct CancelPairing: Codable, Equatable, Sendable {
    public var request: Int

    public init(request: Int) {
        self.request = request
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
