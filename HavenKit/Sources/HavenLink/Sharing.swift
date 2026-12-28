import Foundation
import HavenCore

// A different person who can look at the sessions that the user shares. A person is no device of the
// user: Haven gives them only the shared sessions, and they can change nothing.
public struct Person: Codable, Equatable, Sendable, Identifiable {
    public static let longestName = Device.longestName

    public var id: UUID
    // The name that the user gave. At the start that is the name of their Portal, such as "iPhone".
    public var name: String
    public var kind: DeviceKind
    public var isConnected: Bool
    public var lastSeen: Date?

    public init(id: UUID, name: String, kind: DeviceKind, isConnected: Bool, lastSeen: Date? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isConnected = isConnected
        self.lastSeen = lastSeen
    }
}

// How long a person can look at a session. Each share also ends with its session and with a new start
// of Haven.
public enum ShareTime: String, Codable, Sendable, CaseIterable {
    case oneHour = "one_hour"
    case fourHours = "four_hours"
    case untilStopped = "until_stopped"

    // A choice of a newer version is unknown here. The shortest time is then the safe guess.
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = ShareTime(rawValue: value) ?? .oneHour
    }

    // Nil for a share without a time.
    public var duration: Duration? {
        switch self {
        case .oneHour: .seconds(60 * 60)
        case .fourHours: .seconds(4 * 60 * 60)
        case .untilStopped: nil
        }
    }
}

// One session that one person can look at.
public struct SessionShare: Codable, Equatable, Sendable, Identifiable {
    public struct ID: Hashable, Sendable {
        let session: SessionID
        let person: UUID
    }

    public var session: SessionID
    public var person: UUID
    // Nil for a share that goes on until the user stops it.
    public var until: Date?
    // True while the person has the session open.
    public var isLooking: Bool

    public var id: ID {
        ID(session: session, person: person)
    }

    public init(session: SessionID, person: UUID, until: Date?, isLooking: Bool = false) {
        self.session = session
        self.person = person
        self.until = until
        self.isLooking = isLooking
    }
}

// Everything that the user shares now, and the people whom the user can share with.
public struct Sharing: Codable, Equatable, Sendable {
    public var people: [Person]
    public var shares: [SessionShare]

    public init(people: [Person] = [], shares: [SessionShare] = []) {
        self.people = people
        self.shares = shares
    }

    public func shares(of session: SessionID) -> [SessionShare] {
        shares.filter { $0.session == session }
    }

    public func shares(with person: UUID) -> [SessionShare] {
        shares.filter { $0.person == person }
    }

    public func person(_ id: UUID) -> Person? {
        people.first { $0.id == id }
    }
}

public extension Project {
    fileprivate static let idOfSharedSessions = UUID(uuidString: "5A5E0000-0000-4000-8000-000000000001")!

    // The one project that a person sees. The real name of the project stays on the Mac with Haven.
    static func sharedSessions(by haven: String) -> Project {
        Project(id: idOfSharedSessions, name: "Shared by \(haven)", folder: "")
    }

    var hasSharedSessions: Bool {
        id == Self.idOfSharedSessions
    }
}

public extension SessionSummary {
    // True for a session that a different person shares with this user.
    var isSharedByAnotherPerson: Bool {
        project == Project.idOfSharedSessions
    }

    // What a person gets of a shared session. The folder, the command, the state and the texts of an AI
    // tool stay on the Mac with Haven. The title of a terminal can hold a command of the user, so a
    // person gets only a name that the user gave.
    //
    // Portal of a person does this too. So a changed Haven cannot show more than this either.
    var forAPerson: SessionSummary {
        let name = nameOfTheUser.map { PlainText.name($0, longest: Self.longestName) }
        return SessionSummary(
            id: id,
            project: Project.idOfSharedSessions,
            program: program == .other ? .terminal : program,
            command: [],
            folder: "",
            name: name,
            nameOfTheUser: name,
            earlierNames: [],
            programCanChangeTheName: false,
            startedAt: startedAt,
            endedAt: endedAt,
            exitCode: endedAt == nil ? nil : 0,
            endedOnRequest: endedAt == nil ? nil : true,
            windows: nil
        )
    }
}
