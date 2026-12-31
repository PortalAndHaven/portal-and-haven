import Foundation
import HavenCore

// The models that a client and the daemon share. Portal and the Haven app use them too.

public struct HavenInfo: Codable, Equatable, Sendable {
    // The daemon cuts a longer name. The field for the name takes no more characters.
    public static let longestName = 64

    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

// The settings of one Haven. The daemon stores them and the Haven app shows them.
public struct HavenSettings: Codable, Equatable, Sendable {
    // When the Mac does not go to sleep by itself.
    public var awakeTime: AwakeTime
    // On: a MacBook also stays awake while its lid is closed.
    public var awakeWithLidClosed: Bool
    // On: the devices can reach Haven on the address of the home network.
    public var listensOnHomeNetwork: Bool
    // On: the devices can reach Haven on the address of a VPN app on the Mac.
    public var listensOnVPN: Bool
    // On: the devices of the user get a notification when a session needs the user or is done.
    public var sendsNotifications: Bool
    // On: the background program of Haven sends a report of its crash. The Haven app keeps the
    // switch "Send crash reports" and gives its value to the background program.
    public var sendsCrashReports: Bool
    // When Haven removes the files that Portal sent for a session, after the end of the session.
    public var removesFiles: FileRemoval
    // What the MCP server lets the AI tools on this Mac do.
    public var mcpAccess: MCPAccess

    private enum CodingKeys: String, CodingKey {
        // The switch of before the menu "Keep this Mac awake". An app or a daemon of an older
        // version still reads it.
        case keepsMacAwake
        case awakeTime
        case awakeWithLidClosed
        case listensOnHomeNetwork
        case listensOnVPN
        case sendsNotifications
        case sendsCrashReports
        case removesFiles
        case mcpAccess
    }

    public init(
        awakeTime: AwakeTime = .whileBusy,
        awakeWithLidClosed: Bool = false,
        listensOnHomeNetwork: Bool = false,
        listensOnVPN: Bool = false,
        sendsNotifications: Bool = true,
        sendsCrashReports: Bool = true,
        removesFiles: FileRemoval = .afterSevenDays,
        mcpAccess: MCPAccess = .lookAndChange
    ) {
        self.awakeTime = awakeTime
        self.awakeWithLidClosed = awakeWithLidClosed
        self.listensOnHomeNetwork = listensOnHomeNetwork
        self.listensOnVPN = listensOnVPN
        self.sendsNotifications = sendsNotifications
        self.sendsCrashReports = sendsCrashReports
        self.removesFiles = removesFiles
        self.mcpAccess = mcpAccess
    }

    // A state file of an older version has no settings for the addresses. Haven then listens on
    // no network until the user chooses one. A file of before a later setting has no value for
    // it. The setting then has the value of a new Haven.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let keepsMacAwake = try values.decode(Bool.self, forKey: .keepsMacAwake)
        awakeTime = try values.decodeIfPresent(AwakeTime.self, forKey: .awakeTime) ?? (keepsMacAwake ? .whileBusy : .never)
        awakeWithLidClosed = try values.decodeIfPresent(Bool.self, forKey: .awakeWithLidClosed) ?? false
        listensOnHomeNetwork = try values.decodeIfPresent(Bool.self, forKey: .listensOnHomeNetwork) ?? false
        listensOnVPN = try values.decodeIfPresent(Bool.self, forKey: .listensOnVPN) ?? false
        sendsNotifications = try values.decodeIfPresent(Bool.self, forKey: .sendsNotifications) ?? true
        sendsCrashReports = try values.decodeIfPresent(Bool.self, forKey: .sendsCrashReports) ?? true
        removesFiles = try values.decodeIfPresent(FileRemoval.self, forKey: .removesFiles) ?? .afterSevenDays
        mcpAccess = try values.decodeIfPresent(MCPAccess.self, forKey: .mcpAccess) ?? .lookAndChange
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(awakeTime != .never, forKey: .keepsMacAwake)
        try values.encode(awakeTime, forKey: .awakeTime)
        try values.encode(awakeWithLidClosed, forKey: .awakeWithLidClosed)
        try values.encode(listensOnHomeNetwork, forKey: .listensOnHomeNetwork)
        try values.encode(listensOnVPN, forKey: .listensOnVPN)
        try values.encode(sendsNotifications, forKey: .sendsNotifications)
        try values.encode(sendsCrashReports, forKey: .sendsCrashReports)
        try values.encode(removesFiles, forKey: .removesFiles)
        try values.encode(mcpAccess, forKey: .mcpAccess)
    }

    // These settings with each value that the request of a client has.
    public func changed(by sent: SentSettings) -> HavenSettings {
        HavenSettings(
            awakeTime: sent.awakeTime ?? awakeTime(afterTheSwitch: sent.keepsMacAwake),
            awakeWithLidClosed: sent.awakeWithLidClosed ?? awakeWithLidClosed,
            listensOnHomeNetwork: sent.listensOnHomeNetwork ?? listensOnHomeNetwork,
            listensOnVPN: sent.listensOnVPN ?? listensOnVPN,
            sendsNotifications: sent.sendsNotifications ?? sendsNotifications,
            sendsCrashReports: sent.sendsCrashReports ?? sendsCrashReports,
            removesFiles: sent.removesFiles ?? removesFiles,
            mcpAccess: sent.mcpAccess ?? mcpAccess
        )
    }

    // A client of before the menu has only a switch. "On" then keeps the choice "Always".
    private func awakeTime(afterTheSwitch isOn: Bool?) -> AwakeTime {
        switch isOn {
        case nil: awakeTime
        case true?: awakeTime == .never ? .whileBusy : awakeTime
        case false?: .never
        }
    }
}

// The setting "Remove files" of the Haven app, in the order of its menu. The time starts at the
// end of the session.
public enum FileRemoval: String, Codable, Sendable, CaseIterable {
    case rightAway = "right_away"
    case afterOneHour = "after_1_hour"
    case afterFourHours = "after_4_hours"
    case afterEightHours = "after_8_hours"
    case afterTwelveHours = "after_12_hours"
    case afterOneDay = "after_1_day"
    case afterThreeDays = "after_3_days"
    case afterSevenDays = "after_7_days"
    case afterFourteenDays = "after_14_days"
    case afterThirtyDays = "after_30_days"
    case never

    // A choice of a newer version is unknown here. The files then stay, so nothing is lost.
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = FileRemoval(rawValue: value) ?? .never
    }

    // Nil when the files stay.
    public var time: TimeInterval? {
        let hour: TimeInterval = 60 * 60
        let day = 24 * hour
        return switch self {
        case .rightAway: 0
        case .afterOneHour: hour
        case .afterFourHours: 4 * hour
        case .afterEightHours: 8 * hour
        case .afterTwelveHours: 12 * hour
        case .afterOneDay: day
        case .afterThreeDays: 3 * day
        case .afterSevenDays: 7 * day
        case .afterFourteenDays: 14 * day
        case .afterThirtyDays: 30 * day
        case .never: nil
        }
    }
}

// The settings in the request of a client to change them. A client of an older version does not
// know each setting. Its request has no value for a setting that it does not know. A standard
// value in that place would change a setting that the user did not touch.
public struct SentSettings: Codable, Equatable, Sendable {
    // The switch of before `awakeTime`. A request with `awakeTime` has it too, for a daemon of an
    // older version.
    public var keepsMacAwake: Bool?
    public var awakeTime: AwakeTime?
    public var awakeWithLidClosed: Bool?
    public var listensOnHomeNetwork: Bool?
    public var listensOnVPN: Bool?
    public var sendsNotifications: Bool?
    public var sendsCrashReports: Bool?
    public var removesFiles: FileRemoval?
    public var mcpAccess: MCPAccess?

    public init(
        keepsMacAwake: Bool? = nil,
        awakeTime: AwakeTime? = nil,
        awakeWithLidClosed: Bool? = nil,
        listensOnHomeNetwork: Bool? = nil,
        listensOnVPN: Bool? = nil,
        sendsNotifications: Bool? = nil,
        sendsCrashReports: Bool? = nil,
        removesFiles: FileRemoval? = nil,
        mcpAccess: MCPAccess? = nil
    ) {
        self.keepsMacAwake = keepsMacAwake ?? awakeTime.map { $0 != .never }
        self.awakeTime = awakeTime
        self.awakeWithLidClosed = awakeWithLidClosed
        self.listensOnHomeNetwork = listensOnHomeNetwork
        self.listensOnVPN = listensOnVPN
        self.sendsNotifications = sendsNotifications
        self.sendsCrashReports = sendsCrashReports
        self.removesFiles = removesFiles
        self.mcpAccess = mcpAccess
    }

    public init(_ settings: HavenSettings) {
        self.init(
            awakeTime: settings.awakeTime,
            awakeWithLidClosed: settings.awakeWithLidClosed,
            listensOnHomeNetwork: settings.listensOnHomeNetwork,
            listensOnVPN: settings.listensOnVPN,
            sendsNotifications: settings.sendsNotifications,
            sendsCrashReports: settings.sendsCrashReports,
            removesFiles: settings.removesFiles,
            mcpAccess: settings.mcpAccess
        )
    }
}

// The setting "Colors and font" of one Haven: the Ghostty config on its Mac, or a theme of Portal
// with the colors of the drawing "Terminal themes · Portal Dark and Portal Light".
public enum ColorsAndFont: String, Codable, Sendable, CaseIterable {
    case fromHaven = "from_haven"
    case portalDark = "portal_dark"
    case portalLight = "portal_light"

    // A choice of a newer version is unknown here. The Ghostty config is then the best guess.
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = ColorsAndFont(rawValue: value) ?? .fromHaven
    }
}

// The kind of a device with Portal. Each kind has its own icon in a list of devices.
public enum DeviceKind: String, Codable, Sendable {
    case iPhone = "iphone"
    case iPad = "ipad"
    case mac
}

// The kind of the Mac with a Haven. Portal shows an icon for each kind in its lists of Havens.
public enum MacKind: String, Codable, Sendable {
    case laptop
    case desktop
}

// A device that the user paired with a Haven. It can open the sessions of that Haven.
public struct Device: Codable, Equatable, Sendable, Identifiable {
    // The device itself gives the name. A longer name is cut.
    public static let longestName = 64

    public var id: UUID
    public var name: String
    public var kind: DeviceKind
    public var isConnected: Bool
    // The end of the last connection of the device. Nil when the device did not connect after the
    // pairing.
    public var lastSeen: Date?

    public init(id: UUID, name: String, kind: DeviceKind, isConnected: Bool, lastSeen: Date? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isConnected = isConnected
        self.lastSeen = lastSeen
    }
}

// A device that a different program added to the list of Haven. Haven removed it, and no device connects
// with it.
public struct BlockedDevice: Codable, Equatable, Sendable, Identifiable {
    // Haven makes the id at the moment that it removes the device. The id in the list came from the
    // other program.
    public var id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

// Portal on the Mac with Haven. It needs no pairing. So it is not in the list of devices.
public struct LocalPortal: Codable, Equatable, Sendable {
    public var isConnected: Bool
    // On: the user removed Portal on the Mac from the devices. Haven refuses it until the user
    // allows it again.
    public var isBlocked: Bool

    public init(isConnected: Bool = false, isBlocked: Bool = false) {
        self.isConnected = isConnected
        self.isBlocked = isBlocked
    }
}

public enum AddressKind: String, Codable, Sendable {
    // Wi-Fi or a cable.
    case homeNetwork = "home_network"
    case vpn
}

// One network connection of the Mac that the devices can use: Wi-Fi, a cable or a VPN. The Haven
// app shows each one with a switch.
public struct HavenNetwork: Codable, Equatable, Sendable {
    public var kind: AddressKind
    public var address: NetworkAddress
    // The name that macOS gives the connection, such as en0.
    public var interface: String
    public var isListening: Bool

    public init(kind: AddressKind, address: NetworkAddress, interface: String, isListening: Bool) {
        self.kind = kind
        self.address = address
        self.interface = interface
        self.isListening = isListening
    }
}

// One address on which Haven listens for the devices at this moment.
public struct HavenAddress: Codable, Equatable, Sendable {
    public var kind: AddressKind
    public var address: NetworkAddress

    public init(kind: AddressKind, address: NetworkAddress) {
        self.kind = kind
        self.address = address
    }
}

// A project is a folder with a name. A new session of the project starts in that folder.
public struct Project: Codable, Equatable, Sendable, Identifiable {
    // The daemon cuts a longer name. The name can be the one of the folder, so it has more room than
    // the name of a group.
    public static let longestName = 200

    public var id: UUID
    public var name: String
    public var folder: String
    // The project that Haven makes by itself. A session that fits no other project goes here.
    public var isHomeFolder: Bool
    // The groups of the project in the order in which the user made them. Nil from a Haven of
    // before the groups. Portal then shows no group and asks that Haven for nothing about them.
    public var groups: [ProjectGroup]?
    // The sessions of the project in the order of the lists. See `SessionOrder`.
    public var sessionOrder: [SessionID]?
    // The groups and the sessions of the project in one order, the order of the lists. See
    // `ProjectOrder`. Nil from a Haven of before the one order. Portal then shows the groups
    // first and asks that Haven for no move of a group.
    public var listOrder: [ProjectItem]?

    public init(
        id: UUID,
        name: String,
        folder: String,
        isHomeFolder: Bool = false,
        groups: [ProjectGroup]? = nil,
        sessionOrder: [SessionID]? = nil,
        listOrder: [ProjectItem]? = nil
    ) {
        self.id = id
        self.name = name
        self.folder = folder
        self.isHomeFolder = isHomeFolder
        self.groups = groups
        self.sessionOrder = sessionOrder
        self.listOrder = listOrder
    }

    public func group(_ id: UUID?) -> ProjectGroup? {
        id.flatMap { id in groups?.first { $0.id == id } }
    }
}

// A group sorts the sessions of one project. It has no folder: a session of a group starts in the
// folder of its project.
public struct ProjectGroup: Codable, Equatable, Sendable, Identifiable {
    public static let longestName = 64

    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

// A group or a session of a project, by its id. This choice gets no third kind: a program of an
// older version cannot read a kind that it does not know.
public enum ProjectItem: Codable, Hashable, Sendable {
    case group(UUID)
    case session(SessionID)

    private enum CodingKeys: String, CodingKey {
        case group
        case session
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let group = try values.decodeIfPresent(UUID.self, forKey: .group) {
            self = .group(group)
        } else {
            self = .session(try values.decode(SessionID.self, forKey: .session))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .group(let id): try values.encode(id, forKey: .group)
        case .session(let id): try values.encode(id, forKey: .session)
        }
    }

    public var group: UUID? {
        if case .group(let id) = self {
            return id
        }
        return nil
    }

    public var session: SessionID? {
        if case .session(let id) = self {
            return id
        }
        return nil
    }
}

// The one order of the groups and the sessions of a project in a list. An item in `listOrder`
// comes in that order. A group that is not in it comes before those items, in the order of
// `groups`. A session that is not in it comes after them: first in the order of `sessionOrder`
// and then in the order of its start. So a project from a Haven of before the one order shows
// its groups first and then its sessions. Haven and Portal use the same rule, so a move puts an
// item where the user saw the drop.
public struct ProjectOrder: Sendable {
    public struct Place: Comparable, Sendable {
        fileprivate var part: Int
        fileprivate var index: Int
        fileprivate var start: Date

        public static func < (first: Place, second: Place) -> Bool {
            (first.part, first.index, first.start) < (second.part, second.index, second.start)
        }
    }

    private var listed: [ProjectItem: Int] = [:]
    private var groups: [UUID: Int] = [:]
    private var sessions: [SessionID: Int] = [:]

    public init(_ project: Project?) {
        for (place, item) in (project?.listOrder ?? []).enumerated() where listed[item] == nil {
            listed[item] = place
        }
        for (place, group) in (project?.groups ?? []).enumerated() where groups[group.id] == nil {
            groups[group.id] = place
        }
        for (place, session) in (project?.sessionOrder ?? []).enumerated() where sessions[session] == nil {
            sessions[session] = place
        }
    }

    public func place(ofGroup id: UUID) -> Place {
        if let place = listed[.group(id)] {
            return Place(part: 1, index: place, start: .distantPast)
        }
        return Place(part: 0, index: groups[id] ?? Int.max, start: .distantPast)
    }

    public func place(ofSession id: SessionID, startedAt: Date) -> Place {
        if let place = listed[.session(id)] {
            return Place(part: 1, index: place, start: startedAt)
        }
        if let place = sessions[id] {
            return Place(part: 2, index: place, start: startedAt)
        }
        return Place(part: 3, index: 0, start: startedAt)
    }
}

// The order of the sessions in a list of a Portal of before the one order, which reads only
// `sessionOrder`. A session in the order of the project comes in that order. A session that is
// not in it comes after them, in the order of its start. Haven and Portal use `ProjectOrder` now.
// The tests use this rule to check what such a Portal shows.
public enum SessionOrder {
    public static func sorted<Item>(_ items: [Item], by order: [SessionID]?, id: (Item) -> SessionID, startedAt: (Item) -> Date) -> [Item] {
        var places: [SessionID: Int] = [:]
        for (place, session) in (order ?? []).enumerated() where places[session] == nil {
            places[session] = place
        }
        return items.sorted { first, second in
            switch (places[id(first)], places[id(second)]) {
            case let (.some(one), .some(other)): one < other
            case (.some, .none): true
            case (.none, .some): false
            case (.none, .none): startedAt(first) < startedAt(second)
            }
        }
    }
}

public enum SessionProgram: String, Codable, Sendable {
    case terminal
    case claudeCode = "claude_code"
    // A program that the user gave to the haven tool, or an AI tool of `TemplateList.tools`. An app
    // of an older version cannot read a new value here, so the id of the tool is a field of its own.
    case other
}

// What the AI tool in a session does now, as the tool itself reports it.
public enum SessionActivity: String, Codable, Sendable {
    case working
    // The tool waits for the user: it has a question, or it needs a permission for an action.
    case needsInput = "needs_input"
    // The tool ended its answer and waits for the next prompt.
    case done
}

// What a list shows for a session: one of the six states of the designs. A session that Haven
// lost has its own value, because its text is different. Its mark is the mark of an error.
public enum SessionState: Sendable {
    case working
    case needsInput
    case done
    // The session runs and nothing told what it does: a terminal, or an AI tool before its first
    // prompt.
    case terminal
    case ended
    case endedWithError
    case lost
}

// One session as a client sees it: what Haven stores and what the keeper reports now.
public struct SessionSummary: Codable, Equatable, Sendable, Identifiable {
    // The daemon cuts a longer name. The name can be the title that the program gave.
    public static let longestName = 200

    public var id: SessionID
    public var project: UUID
    // The group of the session in its project. Nil for a session directly in its project, and
    // from a Haven of before the groups. A group that the project no longer has counts as nil.
    public var group: UUID?
    public var program: SessionProgram
    // Empty for a terminal that runs the login shell of the user.
    public var command: [String]
    public var folder: String
    // The name that the user gave, or else the title that the program set.
    public var name: String?
    // The name that the user typed. Nil when the user gave no name, and from a Haven of before
    // this field.
    public var nameOfTheUser: String?
    public var earlierNames: [String]
    public var programCanChangeTheName: Bool
    public var startedAt: Date
    public var endedAt: Date?
    // The exit code of the program, or the signal that stopped it. Both are nil when Haven did not
    // see the end, for example after a restart of the Mac.
    public var exitCode: Int32?
    public var exitSignal: Int32?
    // True when the program ended because the user or Haven asked for it. Nil when the keeper or
    // the daemon is of an older version, which does not report it.
    public var endedOnRequest: Bool?
    // When the user closed a session that crashed or that Haven lost.
    public var closedAt: Date?
    // The number of windows that show the session. Nil for an ended session, and while Haven has
    // no connection to the session.
    public var windows: Int?
    // The id of the AI tool that reports in the session, such as claude-code. A tool that Haven
    // started for "Continue session" counts from the start. For an ended session it is the tool
    // that ran at the end. Nil when no tool reports, and from a Haven of before this field.
    public var tool: String?
    // The name of that tool, such as "Codex". Nil from a Haven of before this field, and for a tool
    // that the Haven does not know.
    public var toolName: String?
    // Nil when no tool reported what it does, for example before the first prompt.
    public var activity: SessionActivity?
    // What the tool waits for: its question, or the description of the action that it wants to
    // do. Only with `needsInput`.
    public var activityText: String?
    // True for an ended session whose AI tool can open its conversation again. Nil for each other
    // session, and from a Haven of before this field.
    public var canContinue: Bool?
    // The ended session whose conversation this session opened again. Haven removed that session.
    // A client that showed it shows this session in its place.
    public var continues: SessionID?
    // The folder on the Mac with Haven that has the files that Portal sent for the session. Nil
    // when it has no files, and from a Haven of before this field.
    public var filesFolder: String?
    // Where the conversation runs after Claude Code moved it to the background, by the id of its
    // job. A command of the haven tool in that conversation finds its session with it.
    public var background: String?

    public init(
        id: SessionID,
        project: UUID,
        program: SessionProgram,
        command: [String],
        folder: String,
        name: String?,
        nameOfTheUser: String? = nil,
        earlierNames: [String],
        programCanChangeTheName: Bool,
        startedAt: Date,
        endedAt: Date?,
        exitCode: Int32?,
        exitSignal: Int32? = nil,
        endedOnRequest: Bool? = nil,
        closedAt: Date? = nil,
        windows: Int?,
        tool: String? = nil,
        activity: SessionActivity? = nil,
        activityText: String? = nil,
        canContinue: Bool? = nil,
        continues: SessionID? = nil,
        group: UUID? = nil,
        filesFolder: String? = nil,
        toolName: String? = nil,
        background: String? = nil
    ) {
        self.id = id
        self.project = project
        self.group = group
        self.program = program
        self.command = command
        self.folder = folder
        self.name = name
        self.nameOfTheUser = nameOfTheUser
        self.earlierNames = earlierNames
        self.programCanChangeTheName = programCanChangeTheName
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.exitCode = exitCode
        self.exitSignal = exitSignal
        self.endedOnRequest = endedOnRequest
        self.closedAt = closedAt
        self.windows = windows
        self.tool = tool
        self.toolName = toolName
        self.activity = activity
        self.activityText = activityText
        self.canContinue = canContinue
        self.continues = continues
        self.filesFolder = filesFolder
        self.background = background
    }

    public var isEnded: Bool {
        endedAt != nil
    }

    // A session that Haven started as Claude Code, or a session in which an AI tool reports. Haven
    // keeps such a session after its end, because its conversation can continue.
    public var isOfAnAITool: Bool {
        program == .claudeCode || tool != nil
    }

    // The name of the session in a notification. A notification shows on a locked screen and
    // goes through iCloud. The program of a plain terminal can put a command of the user in its
    // title, with a password in it. So such a session has only the name that the user typed. A
    // session of an AI tool keeps the name that a list shows.
    public var nameInANotification: String? {
        isOfAnAITool ? name : nameOfTheUser
    }

    // The name of the program, as a list shows it for a session with no name. A notification for
    // such a session uses the same name.
    public var programName: String {
        switch program {
        case .terminal: "Terminal"
        case .claudeCode: "Claude Code"
        case .other: toolName ?? command.first.map { URL(filePath: $0).lastPathComponent } ?? "Terminal"
        }
    }

    // The AI tool that runs in the session, or else its program. A tool can also run in a terminal.
    public var kindName: String {
        toolName ?? (tool == "claude-code" ? "Claude Code" : programName)
    }

    // Haven and the haven tool end a program with one of these signals. Such an end is no error.
    private static let signalsOfAnEnd: Set<Int32> = [SIGHUP, SIGINT, SIGTERM, SIGKILL]

    // An end on request is no error, whatever code the program gives then. Without a request, each
    // signal and each exit code other than 0 is an error, for example when macOS stops a program.
    //
    // The exit code of the shell of a terminal is not an error. A shell exits with the code of its
    // last command, also when the user ends it with Ctrl+D. Ctrl+C is no error either: only the user
    // sends SIGINT from the keyboard.
    //
    // An older keeper does not report the request. Then a signal that Haven sends counts as a normal
    // end. A shell such as zsh catches a signal and exits with 128 plus the number of the signal.
    // That code means the same as the signal.
    public var endedWithError: Bool {
        guard isEnded, endedOnRequest != true else {
            return false
        }
        if let exitSignal {
            return isError(signal: exitSignal)
        }
        guard program != .terminal, let exitCode, exitCode != 0 else {
            return false
        }
        // The Haven chooses the number, so a normal minus could stop the app.
        return isError(signal: exitCode &- 128)
    }

    private func isError(signal: Int32) -> Bool {
        guard signal != SIGINT else {
            return false
        }
        return endedOnRequest == false || !Self.signalsOfAnEnd.contains(signal)
    }

    // Haven did not see the end of the program, for example after a restart of the Mac.
    public var wasLost: Bool {
        isEnded && exitCode == nil && exitSignal == nil
    }

    // A session that crashed, or a session of an AI tool that Haven lost. It stays in the sidebar
    // until the user closes it. A terminal that Haven lost has nothing to continue.
    public var needsClose: Bool {
        guard isEnded, closedAt == nil else {
            return false
        }
        return endedWithError || (wasLost && isOfAnAITool)
    }

    public var isInSidebar: Bool {
        !isEnded || needsClose
    }

    public var state: SessionState {
        guard isEnded else {
            switch activity {
            case .working: return .working
            case .needsInput: return .needsInput
            case .done: return .done
            case nil: return .terminal
            }
        }
        if wasLost {
            return .lost
        }
        return endedWithError ? .endedWithError : .ended
    }

    public var needsTheUser: Bool {
        state == .needsInput
    }

    // An end of this session can lose work. Each session of an AI tool that is open counts, and
    // each session whose terminal does something (decision of 2026-12-05). A terminal with only
    // its shell is idle.
    public var isActive: Bool {
        !isEnded && (isOfAnAITool || activity != nil)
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

    // The text for a list. Below 1000 MB it gives whole megabytes. From there it gives gigabytes
    // with one decimal. One megabyte is 1024 times 1024 bytes, as in Activity Monitor.
    public static func text(forBytes bytes: UInt64) -> String {
        let megabyte = 1024.0 * 1024.0
        let megabytes = (Double(bytes) / megabyte).rounded()
        guard megabytes >= 1000 else {
            return "\(Int(megabytes)) MB"
        }

        let tenthsOfAGigabyte = Int((Double(bytes) / (megabyte * 1024) * 10).rounded())
        return "\(tenthsOfAGigabyte / 10).\(tenthsOfAGigabyte % 10) GB"
    }
}
